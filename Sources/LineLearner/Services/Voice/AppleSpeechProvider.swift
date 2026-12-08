import AppKit
import AVFoundation
import LineLearnerCore

/// Apple's built-in voices, rendered offline to CAF files. Free, private, instant — the default.
///
/// Two engines sit behind one provider:
/// - `AVSpeechSynthesizer` for the standard, Enhanced and Premium voices.
/// - Siri's speech service for **Siri voices** (`SiriAssistantVoices`), falling back to
///   `NSSpeechSynthesizer`, which sees just one. Pitch and speed are applied afterwards as audio effects.
nonisolated struct AppleSpeechProvider: SpeechProvider {
    static let providerID = "apple"

    var id: String { Self.providerID }
    var displayName: String { "Apple Voices" }
    var fileExtension: String { "caf" }
    var isReady: Bool { true }
    var supportsPitch: Bool { true }
    /// Also list the older standard voices, even when there are enough neural ones.
    var includeStandardVoices = false

    /// With at least this many neural voices there's plenty for a cast, and the standard ones are
    /// just clutter; below it (an older Mac, or few downloads) they're listed too.
    static let enoughNeuralVoices = 6

    /// Siri, Premium and Enhanced voices: Apple's neural voices.
    static func isNeural(_ voice: VoiceInfo) -> Bool { voice.quality >= 3 }

    func voices() async throws -> [VoiceInfo] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let standard = AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) && !Self.legacyVoices.contains($0.name) }
            .filter { $0.language.hasPrefix(language) || $0.language.hasPrefix("en") }
            .map { voice in
                VoiceInfo(
                    id: voice.identifier,
                    name: voice.name,
                    gender: Self.gender(of: voice),
                    age: ["Grandma", "Grandpa"].contains(voice.name) ? .elder : .unknown,
                    locale: voice.language,
                    quality: Self.quality(of: voice),
                    detail: [Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language,
                             voice.quality == .premium ? "Premium" : voice.quality == .enhanced ? "Enhanced" : voice.identifier.contains("eloquence") ? "Retro" : nil]
                        .compactMap { $0 }.joined(separator: " · ")
                )
            }
        // Siri's own voices when the Siri speech service is reachable; otherwise the one Siri voice
        // macOS exposes publicly (an older copy of Aaron).
        let assistant = await SiriAssistantVoices.voices()
        let siri = assistant.isEmpty ? Self.siriVoices(language: language) : assistant
        var all = siri + standard
        if !includeStandardVoices, all.filter(Self.isNeural).count >= Self.enoughNeuralVoices {
            all = all.filter(Self.isNeural)
        }
        return all
            .sorted { ($0.quality, $0.locale.hasPrefix(language) ? 1 : 0, $1.name) > ($1.quality, $1.locale.hasPrefix(language) ? 1 : 0, $0.name) }
    }

    // MARK: Siri voices

    /// Siri's neural voices ("Voice 1"…"Voice 5" in System Settings). They're only visible to
    /// `NSSpeechSynthesizer`, and only once downloaded in Spoken Content settings. It's deprecated,
    /// but still the only public way to them (and all the Mac App Store build has), so its warnings
    /// are silenced here rather than ignored everywhere.
    @diagnose(DeprecatedDeclaration, as: ignored)
    static func siriVoices(language: String) -> [VoiceInfo] {
        NSSpeechSynthesizer.availableVoices.compactMap { name -> VoiceInfo? in
            guard isSiriVoice(name.rawValue) else { return nil }
            let attributes = NSSpeechSynthesizer.attributes(forVoice: name)
            let locale = (attributes[.localeIdentifier] as? String ?? "en_US").replacingOccurrences(of: "_", with: "-")
            guard locale.hasPrefix(language) || locale.hasPrefix("en") else { return nil }
            let label = attributes[.name] as? String ?? "Siri"
            let gender = attributes[.gender] as? String
            // "…gryphon-neuralAX_Aaron_en-US_premium" → "Aaron"; fall back to "Voice 1".
            let person = name.rawValue.firstMatch(of: #/_([A-Z][a-z]+)_[a-z]{2}-[A-Z]{2}/#).map { String($0.1) }
            return VoiceInfo(
                id: name.rawValue,
                name: "Siri · \(person ?? label)",
                gender: gender == NSSpeechSynthesizer.VoiceGender.female.rawValue ? .female
                    : gender == NSSpeechSynthesizer.VoiceGender.male.rawValue ? .male : .unknown,
                locale: locale,
                quality: 5,
                detail: [Locale.current.localizedString(forIdentifier: locale) ?? locale, person.map { _ in label } ].compactMap { $0 }.joined(separator: " · ")
            )
        }
    }

    static func isSiriVoice(_ identifier: String) -> Bool {
        let id = identifier.lowercased()
        return id.contains("ttsbundle") || id.contains("siri") || id.contains("gryphon")
    }

    private static func gender(of voice: AVSpeechSynthesisVoice) -> Gender {
        switch voice.gender {
        case .female: .female
        case .male: .male
        default: .unknown
        }
    }

    /// 1990s-era voices that sound robotic and aren't flagged as novelty voices.
    static let legacyVoices: Set<String> = ["Albert", "Fred", "Junior", "Kathy", "Ralph", "Bruce", "Vicki", "Victoria", "Agnes", "Princess"]

    /// Premium 4 · Enhanced 3 · natural compact voices 2 · "Eloquence" voices (Eddy, Flo, Reed…) 0.
    private static func quality(of voice: AVSpeechSynthesisVoice) -> Int {
        switch voice.quality {
        case .premium: return 4
        case .enhanced: return 3
        default: return voice.identifier.contains("eloquence") ? 0 : 2
        }
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        if SiriAssistantVoices.isSiriAssistantVoice(request.voice.voiceID) {
            try await SiriAssistantVoices.render(request, to: url)
            return
        }
        if Self.isSiriVoice(request.voice.voiceID) {
            try await SiriRenderJob.render(request, to: url)
            return
        }
        let utterance = AVSpeechUtterance(string: request.text)
        // A voice that's been removed from this Mac must fail loudly: silently using another voice
        // would cache the wrong sound under this voice's name, for good (and into shared packages).
        guard let voice = AVSpeechSynthesisVoice(identifier: request.voice.voiceID) else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "The voice “\(request.voice.displayName)” isn't on this Mac any more. Press Cast, or pick another voice."])
        }
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.pitchMultiplier = Float(min(2, max(0.5, request.voice.pitch)))
        utterance.postUtteranceDelay = 0
        try await AppleRenderJob(utterance: utterance, url: url).run()
    }
}

/// Holds the synthesizer alive for the duration of one render and bridges its callback to async.
private nonisolated final class AppleRenderJob: @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private let utterance: AVSpeechUtterance
    private let url: URL
    private var file: AVAudioFile?
    private var finished = false
    private let lock = NSLock()

    init(utterance: AVSpeechUtterance, url: URL) {
        self.utterance = utterance
        self.url = url
    }

    func run() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            synthesizer.write(utterance) { [self] (buffer: AVAudioBuffer) in
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                do {
                    if pcm.frameLength == 0 {
                        // End of utterance.
                        finished = true
                        file = nil
                        if !FileManager.default.fileExists(atPath: url.path) { throw CocoaError(.fileWriteUnknown) }
                        continuation.resume()
                        return
                    }
                    if file == nil {
                        file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                               commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try file?.write(from: pcm)
                } catch {
                    finished = true
                    continuation.resume(throwing: error)
                }
            }
        }
        withExtendedLifetime(synthesizer) {}
    }
}

// MARK: - Siri voices via NSSpeechSynthesizer

/// Renders with `NSSpeechSynthesizer` (the only API that can reach Siri voices), then converts
/// the AIFF it produces into the same CAF format as other Apple voices, applying pitch if asked.
/// (Deprecated API on purpose: see `AppleSpeechProvider.siriVoices`.)
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
private final class SiriRenderJob: NSObject, NSSpeechSynthesizerDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var synthesizer: NSSpeechSynthesizer?

    static func render(_ request: SpeechRequest, to url: URL) async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aiff")
        defer { try? FileManager.default.removeItem(at: temp) }
        try await SiriRenderJob().speak(request, to: temp)
        try await AudioEffects.convert(temp, to: url, pitch: request.voice.pitch)
    }

    private func speak(_ request: SpeechRequest, to url: URL) async throws {
        guard let synth = NSSpeechSynthesizer(voice: NSSpeechSynthesizer.VoiceName(rawValue: request.voice.voiceID)) else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "That Siri voice isn't downloaded. Add it in System Settings → Accessibility → Spoken Content."])
        }
        synth.delegate = self
        synthesizer = synth
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            if !synth.startSpeaking(request.text, to: url) {
                continuation = nil
                c.resume(throwing: CocoaError(.fileWriteUnknown))
            }
        }
    }

    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        Task { @MainActor in
            // Interrupted: don't let a partial line be cached as the real thing.
            if finishedSpeaking { continuation?.resume() } else { continuation?.resume(throwing: CocoaError(.userCancelled)) }
            continuation = nil
            synthesizer = nil
        }
    }
}
