#if canImport(Speech)
import AVFoundation
import Observation
import Speech

/// Microphone + on-device speech recognition + voice-activity detection.
///
/// Two recognisers listen at once: a dictation one that reports each word as it's said, and a
/// transcription one that is slower but sturdier in a noisy room. `transcripts` holds what each
/// has heard of the current line, and a word counts if either caught it. Both are primed per line
/// with the scripted words (`contextualStrings`) so character names and unusual vocabulary are
/// recognised more reliably. Voice activity uses an adaptive noise floor, so a noisy classroom
/// doesn't count as "still talking".
///
/// (Apple Watch has no speech recognition: there, `VoiceListener.swift` stands in for this.)
@Observable
final class SpeechListener {
    enum Access: Equatable { case unknown, granted, denied(String) }

    /// The current line as each recogniser has heard it so far.
    private(set) var transcripts: [String] = []
    private(set) var level: Double = 0
    private(set) var isListening = false
    /// Voice energy was detected at this time.
    private(set) var lastActivity = Date.distantPast
    private(set) var heardSpeech = false
    /// Seconds of voice heard this line: all there is to go on when words aren't being recognised.
    private(set) var voiced = 0.0
    private(set) var access: Access = .unknown
    /// Words are being recognised (a recogniser for the language is on this device).
    /// Without it, lines end on silence and ✓, and the status line says so.
    private(set) var recognitionAvailable = true
    /// Off, nothing is taken from the microphone: the audio comes through `feed` instead (tests).
    @ObservationIgnored var usesMicrophone = true

    @ObservationIgnored private let engine = AVAudioEngine()
    /// The microphone's tap is installed and its engine started.
    @ObservationIgnored private var micOpen = false
    /// Where the microphone's audio goes: the current line's recognisers, or nowhere.
    @ObservationIgnored private let sink = TapSink()
    @ObservationIgnored private var audio: AsyncStream<Recognition.Chunk>.Continuation?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var reader: Task<Void, Never>?
    /// Everything each recogniser has made of the audio since the microphone opened.
    @ObservationIgnored private var heard: [Heard] = []
    @ObservationIgnored private var session = 0

    /// One recogniser's text: the part it has settled on, the part it may still revise, and how
    /// many of its words belong to lines before the current one.
    private struct Heard {
        var settled = ""
        var volatile = ""
        var lineStart = 0

        var words: [Substring] { (settled + " " + volatile).split(whereSeparator: \.isWhitespace) }
        var line: String { words.dropFirst(lineStart).joined(separator: " ") }
    }

    var silenceDuration: TimeInterval { Date().timeIntervalSince(lastActivity) }

    // MARK: Permissions

    func requestAccess() async -> Bool {
        if access == .granted || !usesMicrophone { return true }
        guard await Microphone.requestAccess() else {
            recognitionAvailable = false
            access = .denied("Greenroom needs the microphone to hear your lines. Turn it on in Settings → Privacy & Security → Microphone.")
            return false
        }
        access = .granted
        return true
    }

    /// Gets the recognisers for a language ready ahead of the first line: any model that isn't on
    /// this device yet starts downloading.
    static func prepare(localeIdentifier: String) {
        Task.detached(priority: .utility) { _ = await Recognition.sources(for: Locale(identifier: localeIdentifier)) }
    }

    // MARK: Listening

    func start(localeIdentifier: String, contextualStrings: [String]) throws {
        stop()
        session += 1
        heard = []
        transcripts = []
        heardSpeech = false
        voiced = 0
        lastActivity = Date()
        activityHeldUntil = .distantPast

        // Audio queues up while the recognisers load, so the first word isn't lost.
        let (chunks, audio) = AsyncStream<Recognition.Chunk>.makeStream()
        let (events, report) = AsyncStream<Recognition.Event>.makeStream()
        let locale = Locale(identifier: localeIdentifier)
        Task.detached(priority: .userInitiated) {
            await Recognition.run(chunks, locale: locale, vocabulary: contextualStrings, report: report)
        }
        let currentSession = session
        reader = Task { [weak self] in
            for await event in events { self?.handle(event, session: currentSession) }
        }

        if usesMicrophone {
            do {
                try openMicrophone()
            } catch {
                audio.finish()
                reader?.cancel()
                throw error
            }
            sink.audio = audio
        }
        self.audio = audio
        isListening = true
    }

    /// Whether the microphone is on (if only between lines, its audio going nowhere).
    var isMicrophoneOpen: Bool { usesMicrophone && micOpen && engine.isRunning }

    /// Turns the microphone on for a whole Perform run. iOS won't turn it on while the app is in
    /// the background (the phone locked, or in a pocket), but keeps it on if it already is, so it
    /// stays on between your lines rather than going off after each. Does nothing if it's on.
    func openMicrophone() throws {
        guard usesMicrophone, !isMicrophoneOpen else { return }
        try AudioSession.activate()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw ListenerError.noMicrophone }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTap(sink: sink) { [weak self] db in
            Task { @MainActor in self?.handleLevel(db) }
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

    /// Audio in place of the microphone's, when `usesMicrophone` is off.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard isListening, !usesMicrophone else { return }
        audio?.yield(Recognition.Chunk(buffer: buffer))
        handleLevel(Recognition.level(of: buffer), session: session)
    }

    /// Moves on to the next line without closing the microphone (the same actor carrying on after
    /// a pause). `consumed`: how many words of each recogniser's transcript the finished line used;
    /// the rest were said after it and start the next. Without it, everything heard so far belongs
    /// to the line before.
    func startNextLine(after consumed: [Int]? = nil) {
        for source in heard.indices {
            let count = heard[source].words.count
            heard[source].lineStart = min(count, consumed.map { heard[source].lineStart + ($0.indices.contains(source) ? $0[source] : count) } ?? count)
        }
        transcripts = heard.map(\.line)
        heardSpeech = transcripts.contains { !$0.isEmpty }
        voiced = 0
        lastActivity = Date()
    }

    /// Asks the recognisers for the words they're still holding back. Worth doing at a pause: the
    /// slower one otherwise takes a second to deliver the end of a sentence.
    func flush() {
        guard isListening, let analyzer else { return }
        Task { try? await analyzer.finalize(through: nil) }
    }

    /// Waits (briefly) for the recognisers' last words, before a line is judged.
    func settle() async {
        guard isListening, let analyzer else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await analyzer.finalize(through: nil) }
            group.addTask { try? await Task.sleep(for: .seconds(1)) }
            await group.next()
            group.cancelAll()
        }
        try? await Task.sleep(for: .milliseconds(80)) // let the results arrive
    }

    /// Ends the line. The microphone stays on (see `openMicrophone`), its audio going nowhere.
    func stop() {
        guard isListening else { return }
        sink.audio = nil
        audio?.finish() // the recognisers shut down once they've drained it
        audio = nil
        analyzer = nil
        reader?.cancel()
        reader = nil
        isListening = false
        level = 0
    }

    private func handle(_ event: Recognition.Event, session: Int) {
        guard session == self.session, isListening else { return }
        switch event {
        case .started(let analyzer, let sources):
            self.analyzer = analyzer
            heard = Array(repeating: Heard(), count: sources)
            transcripts = Array(repeating: "", count: sources)
            // e.g. no recogniser for the chosen language: fall back to silence detection honestly.
            recognitionAvailable = sources > 0
        case .text(let source, let text, let isFinal):
            guard heard.indices.contains(source) else { return }
            if isFinal {
                heard[source].settled += " " + text
                heard[source].volatile = ""
            } else {
                heard[source].volatile = text
            }
            let line = heard[source].line
            if line != transcripts[source] {
                transcripts[source] = line
                heardSpeech = true
            }
        case .failed:
            recognitionAvailable = false
        }
    }

    @ObservationIgnored private var noiseFloor: Float = -50

    private func handleLevel(_ db: Float, session: Int) {
        guard session == self.session else { return }
        handleLevel(db)
    }

    /// Until then, sound isn't taken for your voice: the cast's line is still playing, or the chime.
    /// Words recognised still count.
    @ObservationIgnored private var activityHeldUntil = Date.distantPast

    func holdActivity(until date: Date) {
        activityHeldUntil = max(activityHeldUntil, date)
    }

    private func handleLevel(_ db: Float) {
        guard isListening else { return }
        guard Date() >= activityHeldUntil else {
            level = Double(max(0, min(1, (db + 55) / 45)))
            return
        }
        // Adaptive floor: drops instantly to quieter levels, creeps up slowly (~1 dB/s).
        noiseFloor = db < noiseFloor ? db : noiseFloor + 0.025
        let speaking = db > max(-52, noiseFloor + 12)
        if speaking {
            // Levels arrive every 20 ms or so; a longer gap is a pause, not a voice.
            voiced += min(0.05, Date().timeIntervalSince(lastActivity))
            lastActivity = Date()
            heardSpeech = true
        }
        level = Double(max(0, min(1, (db + 55) / 45)))
    }

    // MARK: Nonisolated callback factory (runs on the audio thread)

    nonisolated private static func makeTap(sink: TapSink, onLevel: @Sendable @escaping (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            // Between lines, nobody's listening: the audio goes nowhere.
            guard let audio = sink.audio else { return }
            // The engine reuses its buffer, so the recognisers get a copy.
            if let copy = Recognition.copy(of: buffer) { audio.yield(Recognition.Chunk(buffer: copy)) }
            onLevel(Recognition.level(of: buffer))
        }
    }

    enum ListenerError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone is available." }
    }
}

/// The current line's audio stream, set on the main actor and read by the microphone's tap on
/// the audio thread.
private nonisolated final class TapSink: @unchecked Sendable {
    private let lock = NSLock()
    private var _audio: AsyncStream<Recognition.Chunk>.Continuation?

    var audio: AsyncStream<Recognition.Chunk>.Continuation? {
        get { lock.withLock { _audio } }
        set { lock.withLock { _audio = newValue } }
    }
}

/// The recognisers behind an open microphone. Runs off the main actor: audio in, words out.
private nonisolated enum Recognition {
    struct Chunk: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
    }

    enum Event: Sendable {
        /// The recognisers are running (`sources` of them; none if the language has no model here).
        case started(SpeechAnalyzer?, sources: Int)
        /// A recogniser's latest text: settled for good (`isFinal`), or its current guess at
        /// what follows the settled part.
        case text(source: Int, String, isFinal: Bool)
        case failed
    }

    struct Source: Sendable {
        let module: any SpeechModule
        /// Reports the module's results until it finishes.
        let results: @Sendable (_ report: @Sendable (String, Bool) -> Void) async -> Void
    }

    /// The recognisers for a language whose models are on this device, quickest first. A model
    /// that's missing starts downloading, to be used once it's here.
    static func sources(for locale: Locale) async -> [Source] {
        var sources: [Source] = []
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let module = DictationTranscriber(locale: supported, contentHints: [], transcriptionOptions: [], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
            if await ModelInstaller.shared.isInstalled(module, named: "dictation " + supported.identifier) {
                sources.append(Source(module: module) { report in
                    do { for try await result in module.results { report(String(result.text.characters), result.isFinal) } } catch {}
                })
            }
        }
        if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let module = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            if await ModelInstaller.shared.isInstalled(module, named: "speech " + supported.identifier) {
                sources.append(Source(module: module) { report in
                    do { for try await result in module.results { report(String(result.text.characters), result.isFinal) } } catch {}
                })
            }
        }
        return sources
    }

    /// Recognises `audio` until it ends.
    static func run(_ audio: AsyncStream<Chunk>, locale: Locale, vocabulary: [String], report: AsyncStream<Event>.Continuation) async {
        defer { report.finish() }
        let sources = await sources(for: locale)
        let modules = sources.map(\.module)
        guard !sources.isEmpty, let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            report.yield(.started(nil, sources: 0))
            for await _ in audio {}
            return
        }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let listeners = sources.enumerated().map { index, source in
            Task { await source.results { text, isFinal in report.yield(.text(source: index, text, isFinal: isFinal)) } }
        }
        defer { listeners.forEach { $0.cancel() } }
        do {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try await analyzer.setContext(context)
            try await analyzer.prepareToAnalyze(in: format)
            try await analyzer.start(inputSequence: input)
        } catch {
            report.yield(.failed)
            report.yield(.started(nil, sources: 0))
            for await _ in audio {}
            return
        }
        report.yield(.started(analyzer, sources: sources.count))

        var converter: AVAudioConverter?
        for await chunk in audio {
            if converter?.inputFormat != chunk.buffer.format { converter = AVAudioConverter(from: chunk.buffer.format, to: format) }
            guard let converter, let converted = convert(chunk.buffer, with: converter) else { continue }
            feed.yield(AnalyzerInput(buffer: converted))
        }
        feed.finish()
        await analyzer.cancelAndFinishNow()
    }

    /// The buffer in the recognisers' format (a different sample rate, usually).
    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64) else { return nil }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            status.pointee = pending == nil ? .noDataNow : .haveData
            defer { pending = nil }
            return pending
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    static func copy(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength
        let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (source, destination) in zip(from, to) {
            guard let bytes = source.mData, let target = destination.mData else { continue }
            memcpy(target, bytes, Int(min(source.mDataByteSize, destination.mDataByteSize)))
        }
        return copy
    }

    /// Loudness in decibels (0 = full scale).
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return -100 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        return 20 * log10(max(rms, 0.000_01))
    }
}

/// Downloads recognition models that aren't on this device yet, once each.
private actor ModelInstaller {
    static let shared = ModelInstaller()
    private var downloading: Set<String> = []

    func isInstalled(_ module: any SpeechModule, named name: String) async -> Bool {
        guard let request = try? await AssetInventory.assetInstallationRequest(supporting: [module]) else {
            // Nothing to install (or no way to find out: let the recogniser itself say so).
            return true
        }
        if downloading.insert(name).inserted {
            Task {
                try? await request.downloadAndInstall()
                downloading.remove(name)
            }
        }
        return false
    }
}
#endif
