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
    @ObservationIgnored private var activity = VoiceActivity(at: 0)
    @ObservationIgnored private var session = 0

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
        session += 1
        // The chime that says it's your turn is still fading: don't take it for you.
        activity = VoiceActivity(at: Self.now, ignoringFirst: 0.25)
        heardSpeech = false
        voiced = 0
        if usesMicrophone {
            try AudioSession.activate()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw ListenerError.noMicrophone }
            let currentSession = session
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTap { [weak self] db, seconds in
                Task { @MainActor in self?.handleLevel(db, lasting: seconds, session: currentSession) }
            })
            engine.prepare()
            try engine.start()
        }
        isListening = true
    }

    /// Moves on to your next line without closing the microphone.
    func startNextLine(after consumed: [Int]? = nil) {
        activity.startNextLine(at: Self.now)
        heardSpeech = false
        voiced = 0
    }

    func flush() {}
    func settle() async {}

    func stop() {
        guard isListening else { return }
        if usesMicrophone {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        isListening = false
        level = 0
    }

    private func handleLevel(_ db: Float, lasting seconds: Double, session: Int) {
        guard session == self.session, isListening else { return }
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
