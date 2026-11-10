import CryptoKit
import Foundation
import Observation
import LineLearnerCore

/// Resolves who-says-what into cached audio files.
///
/// - Content-addressed cache: `sha256(provider, model, voice, rate, pitch, direction, persona, text)`.
///   Editing one line re-renders only that line; switching back to an old voice is instant.
/// - In-flight de-duplication: prefetch and playback asking for the same clip share one render.
@Observable
final class VoiceService {
    private let settings: AppSettings
    private(set) var voiceCatalog: [String: [VoiceInfo]] = [:]
    private(set) var catalogErrors: [String: String] = [:]
    private(set) var cacheBytes: Int64 = 0
    /// Bumped when a recording is saved or removed, so lines showing a recording redraw.
    var recordingsVersion = 0

    @ObservationIgnored private var inflight: [String: Task<URL, Error>] = [:]
    @ObservationIgnored let cacheDirectory: URL

    init(settings: AppSettings) {
        self.settings = settings
        cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner/Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        refreshCacheSize()
    }

    // MARK: Providers

    /// Built fresh from settings + Keychain each time, so key changes apply immediately.
    func provider(_ id: String) -> any SpeechProvider {
        switch id {
        case OpenAICompatibleSpeechProvider.openRouterID:
            OpenAICompatibleSpeechProvider(
                flavor: .openRouter, apiKey: APIKeys.get(.openRouter), model: settings.openRouterTTSModel,
                sendInstructions: settings.sendActingDirections && settings.openRouterTTSModel.contains("gpt-4o-mini-tts"))
        case OpenAICompatibleSpeechProvider.openAIID:
            OpenAICompatibleSpeechProvider(
                flavor: .openAI, apiKey: APIKeys.get(.openAI), model: settings.openAITTSModel, sendInstructions: settings.sendActingDirections)
        case ElevenLabsProvider.providerID:
            ElevenLabsProvider(apiKey: APIKeys.get(.elevenLabs), model: settings.elevenLabsModel)
        case RecordingProvider.providerID:
            RecordingProvider()
        case BreezeProvider.providerID:
            BreezeProvider()
        case KokoroProvider.providerID, KokoroProvider.legacyProviderID:
            KokoroProvider()
        default:
            AppleSpeechProvider(includeStandardVoices: settings.showStandardAppleVoices)
        }
    }

    static let providerIDs = [AppleSpeechProvider.providerID, BreezeProvider.providerID, KokoroProvider.providerID,
                              OpenAICompatibleSpeechProvider.openRouterID, OpenAICompatibleSpeechProvider.openAIID, ElevenLabsProvider.providerID]

    var providers: [any SpeechProvider] { Self.providerIDs.map(provider) }

    func model(for providerID: String) -> String? {
        switch providerID {
        case OpenAICompatibleSpeechProvider.openRouterID: settings.openRouterTTSModel
        case OpenAICompatibleSpeechProvider.openAIID: settings.openAITTSModel
        case ElevenLabsProvider.providerID: settings.elevenLabsModel
        default: nil
        }
    }

    @discardableResult
    func loadVoices(_ providerID: String, force: Bool = false) async -> [VoiceInfo] {
        if !force, let cached = voiceCatalog[providerID], !cached.isEmpty { return cached }
        let p = provider(providerID)
        do {
            let voices = try await p.voices()
            voiceCatalog[providerID] = voices
            catalogErrors[providerID] = nil
            return voices
        } catch {
            catalogErrors[providerID] = error.localizedDescription
            return []
        }
    }

    // MARK: Casting

    func autoCast(_ script: inout Script, providerID: String, onlyUncast: Bool = false) async {
        let voices = await loadVoices(providerID)
        let p = provider(providerID)
        let result = VoiceCasting.cast(script: script, voices: voices, providerID: providerID, model: model(for: providerID),
                                       supportsPitch: p.supportsPitch, onlyUncast: onlyUncast)
        for i in script.characters.indices {
            if let v = result.voices[script.characters[i].id] { script.characters[i].voice = v }
        }
        if !onlyUncast || script.narrator == nil { script.narrator = result.narrator }
    }

    /// Fallback when nothing is cast yet: the best Apple voice.
    private var fallbackVoice: VoiceSelection {
        let v = voiceCatalog[AppleSpeechProvider.providerID]?.first
        return VoiceSelection(providerID: AppleSpeechProvider.providerID, voiceID: v?.id ?? "com.apple.voice.compact.en-US.Samantha",
                              displayName: v?.name ?? "Samantha")
    }

    // MARK: Requests

    /// What to render for one spoken step. Group lines ("ALL", "KID & PARENT") return several
    /// voices which play together, so ensemble lines actually sound like an ensemble.
    func requests(for speaker: Speaker, text: String, direction: String?, in script: Script) -> [SpeechRequest] {
        // A take recorded for this line plays instead of any voice.
        let recorded = recordingRequest(for: speaker, text: text)
        let text = SpeechText.forVoice(text)
        // Nothing left to say (a line that was only marks, like "//"): no clip, no error.
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
        if cachedURL(for: recorded) != nil { return [recorded] }
        switch speaker {
        case .narrator:
            return [SpeechRequest(text: text, voice: BreezeProvider.personal(script.narrator ?? fallbackVoice, owner: "narrator"), direction: nil,
                                  persona: VoiceCasting.narratorPersona(for: script))]
        case .character(let id):
            guard let role = script.character(id) else { return [] }
            if !role.isIndividual {
                let members = role.isChorus
                    ? script.characters.filter { $0.isIndividual && !script.myCharacterIDs.contains($0.id) }
                        .sorted { script.lineCount(for: $0.id) > script.lineCount(for: $1.id) }
                    : role.groupMemberIDs.compactMap { script.character($0) }.filter { !script.myCharacterIDs.contains($0.id) }
                let voices = members.prefix(3).map { voice(for: $0, text: text, direction: direction) }
                if !voices.isEmpty { return voices }
            }
            return [voice(for: role, text: text, direction: direction)]
        }
    }

    /// One character's line in their voice (a Breeze voice made personal to them).
    func voice(for role: Role, text: String, direction: String?) -> SpeechRequest {
        let voice = role.voice ?? fallbackVoice
        return SpeechRequest(text: text, voice: BreezeProvider.personal(voice, owner: role.id.uuidString), direction: direction,
                             persona: VoiceCasting.persona(for: role, voice: voice))
    }

    // MARK: Rendering & cache

    func cachedURL(for request: SpeechRequest) -> URL? {
        let url = fileURL(for: request)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        if request.voice.providerID == RecordingProvider.providerID {
            // Takes arriving in a shared package are unpacked with the other audio: file them.
            let unpacked = cacheDirectory.appendingPathComponent(url.lastPathComponent)
            guard FileManager.default.fileExists(atPath: unpacked.path), (try? FileManager.default.moveItem(at: unpacked, to: url)) != nil else { return nil }
            return url
        }
        // Clips saved before the key left out unused persona/direction: adopt them rather than
        // re-render (and, for cloud voices, pay again).
        let legacy = fileURL(for: request, legacy: true)
        if legacy != url, FileManager.default.fileExists(atPath: legacy.path), (try? FileManager.default.moveItem(at: legacy, to: url)) != nil {
            return url
        }
        return nil
    }

    func clip(for request: SpeechRequest) async throws -> URL {
        if let cached = cachedURL(for: request) { return cached }
        let url = fileURL(for: request)
        let key = url.lastPathComponent
        if let running = inflight[key] { return try await running.value }

        let provider = provider(request.voice.providerID)
        let task = Task<URL, Error> {
            let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
            do {
                try await provider.synthesize(request, to: temp)
            } catch {
                try? FileManager.default.removeItem(at: temp) // never leave a half-written clip behind
                throw error
            }
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: temp, to: url)
            return url
        }
        inflight[key] = task
        defer { inflight[key] = nil }
        let result = try await task.value
        cacheBytes += (try? FileManager.default.attributesOfItem(atPath: result.path)[.size] as? Int64) ?? 0
        return result
    }

    // MARK: Speed

    /// Sped-up (or slowed) copies of clips, made offline in top quality and kept apart from the
    /// rendered audio: they're derived, free to remake, and never packaged or shared.
    var speedDirectory: URL { cacheDirectory.deletingLastPathComponent().appendingPathComponent("Speed", isDirectory: true) }
    @ObservationIgnored private var stretching: [String: Task<URL, Error>] = [:]

    /// The file to play for a clip at a given speed: the clip itself at 1×, otherwise a
    /// high-quality stretched copy (made once, then reused).
    func playable(_ url: URL, rate: Double) async throws -> URL {
        guard abs(rate - 1) > 0.01 else { return url }
        let name = url.deletingPathExtension().lastPathComponent + String(format: "@%.2f.caf", rate)
        let target = speedDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        if let running = stretching[name] { return try await running.value }
        try? FileManager.default.createDirectory(at: speedDirectory, withIntermediateDirectories: true)
        let task = Task<URL, Error> {
            try await AudioEffects.stretch(url, to: target, rate: rate)
            return target
        }
        stretching[name] = task
        defer { stretching[name] = nil }
        return try await task.value
    }

    /// Warm the cache for upcoming lines without blocking.
    func prefetch(_ requests: [SpeechRequest], speed: Double = 1) {
        for request in requests {
            let rate = speed * request.playbackRate
            guard cachedURL(for: request) == nil || abs(rate - 1) > 0.01 else { continue }
            Task {
                guard let url = try? await clip(for: request) else { return }
                _ = try? await playable(url, rate: rate)
            }
        }
    }

    func fileURL(for request: SpeechRequest, legacy: Bool = false) -> URL {
        let provider = provider(request.voice.providerID)
        var keyed = request
        if !legacy, !provider.usesInstructions(for: request) {
            keyed.persona = nil
            keyed.direction = nil
        }
        let digest = SHA256.hash(data: Data(keyed.cacheKey.utf8)).hexString
        let directory = request.voice.providerID == RecordingProvider.providerID ? Self.recordingsDirectory : cacheDirectory
        return directory.appendingPathComponent(String(digest.prefix(40)) + "." + provider.fileExtension(for: request))
    }

    func refreshCacheSize() {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        cacheBytes = files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: speedDirectory)
        try? FileManager.default.removeItem(at: cacheDirectory)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        cacheBytes = 0
    }

    /// Pricing for OpenRouter speech models, filled in when the model list is fetched.
    private(set) var openRouterModels: [OpenRouterSpeechCatalog.Model] = []

    func loadOpenRouterModels() async {
        if let models = try? await OpenRouterSpeechCatalog.models() { openRouterModels = models }
    }

    /// Rough cost estimate for cloud voices (USD per million characters, conservative).
    func estimatedCost(characters: Int, providerID: String) -> Double? {
        let perMillion: Double? = switch providerID {
        case OpenAICompatibleSpeechProvider.openRouterID:
            openRouterModels.first { $0.id == settings.openRouterTTSModel }.map { $0.isFree ? 0 : ($0.dollarsPerMillionCharacters ?? 15) } ?? 15
        case OpenAICompatibleSpeechProvider.openAIID: 15
        case ElevenLabsProvider.providerID: 100
        default: nil
        }
        return perMillion.map { Double(characters) / 1_000_000 * $0 }
    }
}

extension Sequence where Element == UInt8 {
    /// Lowercase hex. Clip names are hashed for every line of a script at once (Prepare Audio, the
    /// Saved audio list), where `String(format: "%02x")` per byte was most of the time taken.
    nonisolated var hexString: String {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for byte in self {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}
