#if !canImport(Speech)
import AVFoundation
import Observation
import LineLearnerCore

/// The microphone where there's no speech recognition (Apple Watch): it can tell that you're
/// speaking and when you've stopped, not what you said. Stands in for the iPhone's
/// `SpeechListener`, so the rehearsal runs the same: your line ends when you've spoken for about
/// as long as it takes and then gone quiet (see `LineEnding`), or when you tap ✓.
@Observable
final class SpeechListener {
    enum Access: Equatable { case unknown, granted, denied(String) }

    /// Never anything: no words are recognised here.
    let transcripts: [String] = []
    let recognitionAvailable = false
    private(set) var level: Double = 0
    private(set) var isListening = false
    private(set) var heardSpeech = false
    /// Seconds of voice heard this line.
    private(set) var voiced = 0.0
    private(set) var access: Access = .unknown
    /// Off, nothing is taken from the microphone (the Simulator, where it's the Mac's).
    @ObservationIgnored var usesMicrophone = true

    @ObservationIgnored private let engine = AVAudioEngine()
    /// The microphone's tap is installed and its engine started.
    @ObservationIgnored private var micOpen = false
    @ObservationIgnored private var activity = VoiceActivity(at: 0)

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    var silenceDuration: TimeInterval { activity.silence(at: Self.now) }

    func requestAccess() async -> Bool {
        if access == .granted || !usesMicrophone { return true }
        guard await Microphone.requestAccess() else {
            access = .denied("Greenroom needs the microphone to hear when you've said your line. Turn it on in Settings → Privacy & Security → Microphone on this watch.")
            return false
        }
        access = .granted
        return true
    }

    static func prepare(localeIdentifier: String) {}

    func start(localeIdentifier: String, contextualStrings: [String]) throws {
        stop()
        // The chime that says it's your turn is still fading: don't take it for you.
        activity = VoiceActivity(at: Self.now, ignoringFirst: 0.25)
        activityHeldUntil = 0
        heardSpeech = false
        voiced = 0
        try openMicrophone()
        isListening = true
    }

    /// Whether the microphone is on (if only between lines, its levels ignored).
    var isMicrophoneOpen: Bool { usesMicrophone && micOpen && engine.isRunning }

    /// Turns the microphone on for a whole Perform run, and leaves it on between your lines: with
    /// your wrist down the app is in the background, where it can keep the microphone on but not
    /// turn it on. Does nothing if it's on.
    func openMicrophone() throws {
        guard usesMicrophone, !isMicrophoneOpen else { return }
        try AudioSession.activate()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw ListenerError.noMicrophone }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTap { [weak self] db, seconds in
            Task { @MainActor in self?.handleLevel(db, lasting: seconds) }
        })
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        micOpen = true
    }

    /// Turns the microphone off: the run is paused or over.
    func closeMicrophone() {
        stop()
        guard usesMicrophone, micOpen else { return }
        micOpen = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// Moves on to your next line without closing the microphone.
    func startNextLine(after consumed: [Int]? = nil) {
        activity.startNextLine(at: Self.now)
        heardSpeech = false
        voiced = 0
    }

    func flush() {}
    func settle() async {}

    /// Ends the line. The microphone stays on (see `openMicrophone`).
    func stop() {
        guard isListening else { return }
        isListening = false
        level = 0
    }

    /// Until then (in uptime), sound isn't taken for your voice: the cast's line is still playing, or the chime.
    @ObservationIgnored private var activityHeldUntil = 0.0

    func holdActivity(until date: Date) {
        activityHeldUntil = max(activityHeldUntil, Self.now + date.timeIntervalSinceNow)
    }

    private func handleLevel(_ db: Float, lasting seconds: Double) {
        guard isListening else { return }
        guard Self.now >= activityHeldUntil else {
            level = VoiceActivity.meter(db)
            return
        }
        activity.hear(level: db, at: Self.now - seconds, lasting: seconds)
        if heardSpeech != activity.heardSpeech { heardSpeech = activity.heardSpeech }
        voiced = activity.voiced
        level = VoiceActivity.meter(db)
    }

    // MARK: Nonisolated callback factory (runs on the audio thread)

    nonisolated private static func makeTap(onLevel: @Sendable @escaping (Float, Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
            let db = 20 * log10(max(sqrt(sum / Float(buffer.frameLength)), 0.000_01))
            onLevel(db, Double(buffer.frameLength) / buffer.format.sampleRate)
        }
    }

    enum ListenerError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone is available." }
    }
}
#endif
