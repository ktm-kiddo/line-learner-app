import AVFoundation
import Observation

/// Plays rendered clips through one long-lived `AVAudioEngine`.
///
/// Why an engine rather than a fresh `AVAudioPlayer` per line: once output stops, many devices
/// (AirPods and other Bluetooth headphones especially) go idle, and the first fraction of a second
/// of the next sound is lost while they wake. After a scripted "Pause." that swallowed short lines
/// like "Talk?" almost entirely. A running engine keeps feeding the device silence between lines,
/// so it never idles during a rehearsal. It shuts down after a stretch of inactivity to save power.
///
/// Several clips can play at once (ensemble lines); `play` returns when the longest finishes.
/// Cancelling the calling task stops playback immediately.
@Observable
final class ClipPlayer {
    private(set) var isPlaying = false
    /// 0...1 output level, for the speaking animation.
    private(set) var level: Double = 0

    @ObservationIgnored private let engine = AVAudioEngine()
    /// Each playing clip, and what it passes through on its way out (speed, then loudness).
    @ObservationIgnored private var active: [(node: AVAudioPlayerNode, units: [AVAudioNode])] = []
    /// Per-clip leveling gain and speech bounds; clips never change once rendered, so keyed by path.
    @ObservationIgnored private var analysis: [String: (gain: Float, speech: Range<AVAudioFramePosition>)] = [:]
    /// Brings every voice to the same loudness.
    var levelVoices = true
    /// Skips the silence voices pad before and after each line.
    var trimSilence = true
    @ObservationIgnored private var continuation: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var remaining = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var tapInstalled = false

    /// Silences output (self-test only), without changing any timing.
    var muted = false { didSet { engine.mainMixerNode.outputVolume = muted ? 0 : 1 } }

    /// Seconds between audio leaving the app and being heard (large on Bluetooth).
    var outputLatency: TimeInterval { engine.outputNode.presentationLatency }

    /// How long the engine stays warm after the last clip.
    private let keepAlive: Duration = .seconds(20)

    /// `rate` applies to every clip; `clipRates` (one per URL) multiply it, for voices whose own
    /// speed is applied at playback rather than rendered in.
    func play(_ urls: [URL], rate: Double = 1, clipRates: [Double] = []) async throws {
        stop()
        let files = try urls.map { try AVAudioFile(forReading: $0) }
        guard !files.isEmpty else { return }
        let requested = generation
        try await startEngineIfNeeded()
        try Task.checkCancellation()
        // Another play() or stop() came in while the engine warmed up: that one wins.
        guard requested == generation else { return }

        generation += 1
        let token = generation
        remaining = files.count
        isPlaying = true
        idleTask?.cancel()

        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                continuation = c
                let start = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.02))
                for (i, file) in files.enumerated() {
                    let node = AVAudioPlayerNode()
                    // Decoded here and played from memory, so its ends can be eased (see `AudioEffects.eased`).
                    let clip = AudioEffects.read(urls[i])
                    let info = clip.flatMap { analyse(urls[i], clip: $0) }
                    var units: [AVAudioNode] = []
                    // Ensemble voices slightly quieter each so the sum isn't harsh.
                    node.volume = files.count > 1 ? 0.75 : 1
                    #if os(watchOS)
                    // Apple Watch has neither unit: clips are made for it at the speed and loudness
                    // they play at, and a loud one can still be turned down.
                    if levelVoices, let info { node.volume *= min(1, info.gain) }
                    #else
                    let level = AVAudioUnitEQ(numberOfBands: 0)
                    if levelVoices, let info { level.globalGain = 20 * log10(info.gain) }
                    units.append(level)
                    let pitch = AVAudioUnitTimePitch()
                    let clipRate = i < clipRates.count ? clipRates[i] : 1
                    pitch.rate = Float(min(4, max(0.25, rate * clipRate)))
                    // At 1× the stretcher is switched off entirely, so audio passes through untouched.
                    pitch.bypass = abs(rate * clipRate - 1) < 0.01
                    units.insert(pitch, at: 0)
                    #endif
                    engine.attach(node)
                    var last: AVAudioNode = node
                    for unit in units + [engine.mainMixerNode] {
                        if unit !== engine.mainMixerNode { engine.attach(unit) }
                        engine.connect(last, to: unit, format: file.processingFormat)
                        last = unit
                    }
                    let completion = Self.makeCompletion { [weak self] in self?.clipFinished(token) }
                    if let clip, let part = AudioEffects.eased(clip, range: trimSilence ? info?.speech : nil) {
                        node.scheduleBuffer(part, at: nil, options: [], completionCallbackType: .dataPlayedBack, completionHandler: completion)
                    } else {
                        node.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack, completionHandler: completion)
                    }
                    active.append((node, units))
                    // A tiny stagger makes a group line feel human rather than robotic unison.
                    let offset = AVAudioTime.hostTime(forSeconds: Double(i) * 0.06)
                    node.play(at: AVAudioTime(hostTime: start.hostTime + offset))
                }
            }
        } onCancel: {
            Task { @MainActor in self.stop() }
        }
        try Task.checkCancellation()
    }

    func stop() {
        generation += 1
        for (node, _) in active { node.stop() }
        detachAll()
        finish()
    }

    private func detachAll() {
        for (node, units) in active {
            engine.detach(node)
            units.forEach(engine.detach)
        }
        active.removeAll()
    }

    /// Keyed by path *and* the file's size and date, so a re-recorded take at the same path is
    /// measured afresh instead of being trimmed with the old take's timings.
    private func analyse(_ url: URL, clip: AVAudioPCMBuffer) -> (gain: Float, speech: Range<AVAudioFramePosition>) {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = "\(url.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        if let known = analysis[key] { return known }
        let info = (AudioEffects.levelingGain(for: clip), AudioEffects.speechBounds(for: clip))
        analysis[key] = info
        return info
    }

    // MARK: Engine lifecycle

    private func startEngineIfNeeded() async throws {
        observeDeviceChanges()
        try AudioSession.activate()
        guard !engine.isRunning else { return }
        if !tapInstalled {
            let format = engine.mainMixerNode.outputFormat(forBus: 0)
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeMeter { [weak self] value in
                Task { @MainActor in if self?.isPlaying == true { self?.level = value } }
            })
            tapInstalled = true
        }
        engine.prepare()
        try engine.start()
        // Give the output device a moment to wake before the first line.
        try await Task.sleep(for: .milliseconds(180))
    }

    @ObservationIgnored private var configurationObserver: NSObjectProtocol?

    /// Headphones connecting or disconnecting (or AirPods switching profile when the mic opens)
    /// stop the engine, and a playing clip would never report finishing. End the clip instead,
    /// so the rehearsal carries on, and restart cleanly on the next one.
    private func observeDeviceChanges() {
        guard configurationObserver == nil else { return }
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stop()
                if self.tapInstalled { self.engine.mainMixerNode.removeTap(onBus: 0); self.tapInstalled = false }
            }
        }
    }

    private func clipFinished(_ token: Int) {
        guard token == generation else { return }
        remaining -= 1
        if remaining <= 0 {
            detachAll()
            finish()
        }
    }

    private func finish() {
        isPlaying = false
        level = 0
        continuation?.resume()
        continuation = nil
        scheduleIdleShutdown()
    }

    /// Stops the engine now rather than after the keep-alive, before the audio session is released.
    func shutDown() {
        stop()
        idleTask?.cancel()
        engine.stop()
    }

    private func scheduleIdleShutdown() {
        idleTask?.cancel()
        let keepAlive = keepAlive
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: keepAlive)
            guard !Task.isCancelled, let self, !self.isPlaying else { return }
            self.engine.stop()
        }
    }

    // MARK: Nonisolated callback factories (called on audio threads)

    nonisolated private static func makeCompletion(_ done: @MainActor @Sendable @escaping () -> Void) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        { _ in Task { @MainActor in done() } }
    }

    nonisolated private static func makeMeter(_ report: @Sendable @escaping (Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
            let db = 20 * log10(max(sqrt(sum / Float(buffer.frameLength)), 0.000_01))
            report(Double(max(0, min(1, (db + 45) / 45))))
        }
    }

    /// Duration of a clip, for export and gap sizing.
    nonisolated static func duration(of url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(file.length) / file.fileFormat.sampleRate
    }
}

