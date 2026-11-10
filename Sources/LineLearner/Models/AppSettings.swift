import Foundation
import Observation
import LineLearnerCore

/// Which engine structures pasted/imported text.
enum AnalysisEngine: String, CaseIterable, Identifiable, Codable {
    case rulesOnly, onDevice, openRouter
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rulesOnly: "Built-in rules only"
        case .onDevice: "Apple Intelligence (on-device)"
        case .openRouter: "OpenRouter model"
        }
    }
}

/// All user preferences. Non-secret values live in UserDefaults; API keys in `APIKeys`.
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    // MARK: Playback
    var playbackRate: Double { didSet { save(playbackRate, "playbackRate") } }
    var lineGap: Double { didSet { save(lineGap, "lineGap") } }
    var readStageDirections: Bool { didSet { save(readStageDirections, "readStageDirections") } }
    var levelVoices: Bool { didSet { save(levelVoices, "levelVoices") } }
    /// Scripted "Pause." / "Beat." / "Silence." length, as a share of a natural stage pause.
    var pauseScale: Double { didSet { save(pauseScale, "pauseScale") } }
    /// Cut the dead air voices pad around each line.
    var trimSilence: Bool { didSet { save(trimSilence, "trimSilence") } }
    var showStandardAppleVoices: Bool { didSet { save(showStandardAppleVoices, "showStandardAppleVoices") } }
    var readSceneHeadings: Bool { didSet { save(readSceneHeadings, "readSceneHeadings") } }
    var autoScroll: Bool { didSet { save(autoScroll, "autoScroll") } }

    // MARK: Perform
    var silenceTimeout: Double { didSet { save(silenceTimeout, "silenceTimeout") } }
    var completionThreshold: Double { didSet { save(completionThreshold, "completionThreshold") } }
    var autoHintDelay: Double { didSet { save(autoHintDelay, "autoHintDelay") } }
    var playChime: Bool { didSet { save(playChime, "playChime") } }
    var strictMode: Bool { didSet { save(strictMode, "strictMode") } }
    var strictThreshold: Double { didSet { save(strictThreshold, "strictThreshold") } }
    var teachAfterMistake: Bool { didSet { save(teachAfterMistake, "teachAfterMistake") } }
    /// After that replay, you say the line again (up to three goes in all).
    var sayAgainAfterReplay: Bool { didSet { save(sayAgainAfterReplay, "sayAgainAfterReplay") } }
    var cueWords: Int { didSet { save(cueWords, "cueWords") } }
    var recognitionLocale: String { didSet { save(recognitionLocale, "recognitionLocale") } }
    var memoryLevel: MemoryLevel { didSet { save(memoryLevel.rawValue, "memoryLevel") } }

    // MARK: Voices
    var defaultProviderID: String { didSet { save(defaultProviderID, "defaultProviderID") } }
    var openRouterTTSModel: String { didSet { save(openRouterTTSModel, "openRouterTTSModel") } }
    var openAITTSModel: String { didSet { save(openAITTSModel, "openAITTSModel") } }
    var elevenLabsModel: String { didSet { save(elevenLabsModel, "elevenLabsModel") } }
    var sendActingDirections: Bool { didSet { save(sendActingDirections, "sendActingDirections") } }

    // MARK: AI analysis
    var analysisEngine: AnalysisEngine { didSet { save(analysisEngine.rawValue, "analysisEngine") } }
    var openRouterChatModel: String { didSet { save(openRouterChatModel, "openRouterChatModel") } }
    /// Fast and inexpensive, and labels scripts reliably.
    static let defaultChatModel = "openai/gpt-6-luna"

    // MARK: Appearance
    var textScale: Double { didSet { save(textScale, "textScale") } }
    var showConfidenceMarks: Bool { didSet { save(showConfidenceMarks, "showConfidenceMarks") } }

    init() {
        let d = UserDefaults.standard
        func value<T>(_ key: String, _ fallback: T) -> T { d.object(forKey: key) as? T ?? fallback }
        playbackRate = value("playbackRate", 1.0)
        lineGap = value("lineGap", 0.25)
        readStageDirections = value("readStageDirections", true)
        levelVoices = value("levelVoices", true)
        pauseScale = value("pauseScale", 0.7)
        trimSilence = value("trimSilence", true)
        showStandardAppleVoices = value("showStandardAppleVoices", false)
        readSceneHeadings = value("readSceneHeadings", false)
        autoScroll = value("autoScroll", true)

        silenceTimeout = value("silenceTimeout", PerformDefault.silenceTimeout)
        completionThreshold = value("completionThreshold", PerformDefault.completionThreshold)
        autoHintDelay = value("autoHintDelay", PerformDefault.autoHintDelay)
        playChime = value("playChime", PerformDefault.playChime)
        strictMode = value("strictMode", PerformDefault.strictMode)
        strictThreshold = value("strictThreshold", PerformDefault.strictThreshold)
        teachAfterMistake = value("teachAfterMistake", PerformDefault.teachAfterMistake)
        sayAgainAfterReplay = value("sayAgainAfterReplay", PerformDefault.sayAgainAfterReplay)
        cueWords = value("cueWords", PerformDefault.cueWords)
        // Stored as "en-US" (BCP 47), matching the language picker; older builds saved "en_US".
        recognitionLocale = value("recognitionLocale", Locale.current.identifier).replacingOccurrences(of: "_", with: "-")
        memoryLevel = MemoryLevel(rawValue: value("memoryLevel", MemoryLevel.firstLetters.rawValue)) ?? .firstLetters

        // The retired local-server option ran Kokoro: now the built-in Kokoro.
        let provider = value("defaultProviderID", AppleSpeechProvider.providerID)
        defaultProviderID = provider == KokoroProvider.legacyProviderID ? KokoroProvider.providerID : provider
        let savedTTS = value("openRouterTTSModel", OpenRouterSpeechCatalog.defaultModel)
        // Move people off models OpenRouter has retired.
        openRouterTTSModel = OpenRouterSpeechCatalog.retiredModels.contains(savedTTS) ? OpenRouterSpeechCatalog.defaultModel : savedTTS
        openAITTSModel = value("openAITTSModel", "gpt-4o-mini-tts")
        elevenLabsModel = value("elevenLabsModel", "eleven_flash_v2_5")
        sendActingDirections = value("sendActingDirections", true)

        analysisEngine = AnalysisEngine(rawValue: value("analysisEngine", AnalysisEngine.onDevice.rawValue)) ?? .onDevice
        openRouterChatModel = value("openRouterChatModel", Self.defaultChatModel)

        textScale = value("textScale", 1.0)
        showConfidenceMarks = value("showConfidenceMarks", true)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    /// Perform-mode settings as they start out, and as "Restore Perform Defaults" puts them back.
    private enum PerformDefault {
        static let silenceTimeout = 1.3
        static let completionThreshold = 0.85
        static let autoHintDelay = 5.0
        static let playChime = true
        static let strictMode = false
        static let strictThreshold = 0.8
        static let teachAfterMistake = true
        static let sayAgainAfterReplay = true
        static let cueWords = 6
    }

    func resetPerformDefaults() {
        silenceTimeout = PerformDefault.silenceTimeout
        completionThreshold = PerformDefault.completionThreshold
        autoHintDelay = PerformDefault.autoHintDelay
        playChime = PerformDefault.playChime
        strictMode = PerformDefault.strictMode
        strictThreshold = PerformDefault.strictThreshold
        teachAfterMistake = PerformDefault.teachAfterMistake
        sayAgainAfterReplay = PerformDefault.sayAgainAfterReplay
        cueWords = PerformDefault.cueWords
    }
}

// MARK: - Secrets

enum SecretKey: String, CaseIterable {
    case openRouter = "openrouter"
    case openAI = "openai"
    case elevenLabs = "elevenlabs"

    var label: String {
        switch self {
        case .openRouter: "OpenRouter"
        case .openAI: "OpenAI"
        case .elevenLabs: "ElevenLabs"
        }
    }

    /// The voice provider this key unlocks.
    var providerID: String {
        switch self {
        case .openRouter: OpenAICompatibleSpeechProvider.openRouterID
        case .openAI: OpenAICompatibleSpeechProvider.openAIID
        case .elevenLabs: ElevenLabsProvider.providerID
        }
    }
}

/// API keys, stored in a plain JSON file readable only by the current user:
/// `~/Library/Application Support/LineLearner/api-keys.json` (permissions 600).
///
/// Not the Keychain: this app is ad-hoc signed, so every rebuild looks like a new app to macOS
/// and the Keychain asked for the password on each launch. Keys still never go into scripts,
/// packages or UserDefaults.
enum APIKeys {
    private static let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LineLearner/api-keys.json")
    private static var cache: [String: String]?

    static func get(_ key: SecretKey) -> String? {
        let value = load()[key.rawValue]
        return (value?.isEmpty ?? true) ? nil : value
    }

    static func set(_ value: String?, for key: SecretKey) {
        var keys = load()
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        keys[key.rawValue] = trimmed.isEmpty ? nil : trimmed
        save(keys)
    }

    private static func load() -> [String: String] {
        if let cache { return cache }
        let fileExists = FileManager.default.fileExists(atPath: fileURL.path)
        var keys = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        // One-time move from the Keychain, without ever showing a password prompt. Only before the
        // keys file exists: afterwards a key missing from it was removed on purpose, and must stay gone.
        var migrated = false
        for key in SecretKey.allCases where !fileExists && keys[key.rawValue] == nil {
            if let old = LegacyKeychain.getWithoutPrompt(key) {
                keys[key.rawValue] = old
                migrated = true
            }
        }
        cache = keys
        if migrated { save(keys) }
        return keys
    }

    private static func save(_ keys: [String: String]) {
        cache = keys
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(keys) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// Reads keys saved by earlier versions. Fails silently instead of prompting for a password.
private enum LegacyKeychain {
    static func getWithoutPrompt(_ key: SecretKey) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.linelearner.api-keys",
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let value = String(decoding: data, as: UTF8.self)
        return value.isEmpty ? nil : value
    }
}

/// Quick presets for the time between lines and the length of scripted pauses.
enum Pacing: String, CaseIterable, Identifiable {
    case relaxed, normal, snappy
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var lineGap: Double { switch self { case .relaxed: 0.5; case .normal: 0.25; case .snappy: 0.08 } }
    var pauseScale: Double { switch self { case .relaxed: 1.0; case .normal: 0.7; case .snappy: 0.4 } }

    static func current(_ s: AppSettings) -> Pacing? {
        allCases.first { abs($0.lineGap - s.lineGap) < 0.01 && abs($0.pauseScale - s.pauseScale) < 0.01 }
    }

    func apply(to s: AppSettings) {
        s.lineGap = lineGap
        s.pauseScale = pauseScale
        s.trimSilence = true
    }
}
