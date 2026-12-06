import Foundation
import Observation
import LineLearnerCore

/// All user preferences. They live in UserDefaults; the cloud sign-in is kept apart, in `OpenRouterKey`.
/// Timings aren't set one by one: they follow from the `Pacing` preset.
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    // MARK: Playback
    var playbackRate: Double { didSet { save(playbackRate, "playbackRate") } }
    var pacing: Pacing { didSet { save(pacing.rawValue, "pacing") } }
    var readStageDirections: Bool { didSet { save(readStageDirections, "readStageDirections") } }
    var readSceneHeadings: Bool { didSet { save(readSceneHeadings, "readSceneHeadings") } }

    // MARK: Perform
    var mistakeHelp: MistakeHelp { didSet { save(mistakeHelp.rawValue, "mistakeHelp") } }
    /// Show the next few words when you've been stuck a while (saying “Line!” always does).
    var promptWhenStuck: Bool { didSet { save(promptWhenStuck, "promptWhenStuck") } }
    var playChime: Bool { didSet { save(playChime, "playChime") } }
    var recognitionLocale: String { didSet { save(recognitionLocale, "recognitionLocale") } }
    var memoryLevel: MemoryLevel { didSet { save(memoryLevel.rawValue, "memoryLevel") } }

    // MARK: Voices
    var defaultProviderID: String { didSet { save(defaultProviderID, "defaultProviderID") } }
    /// Offers the other kinds of voices (Breeze, Apple's, the cloud's) as well as Kokoro. Off
    /// unless you already use one: most people only ever need the one kind.
    var advancedVoices: Bool { didSet { save(advancedVoices, "advancedVoices") } }
    var openRouterTTSModel: String { didSet { save(openRouterTTSModel, "openRouterTTSModel") } }

    // MARK: Appearance
    var textScale: Double { didSet { save(textScale, "textScale") } }
    /// The theme chosen.
    var theme: AppTheme { didSet { save(theme.rawValue, "theme") } }
    /// Light, dark or the Mac's own, whatever the theme.
    var appearance: AppTheme.Appearance { didSet { save(appearance.rawValue, "appearance") } }

    // MARK: First launch
    /// The sample scene and the tutorial have been offered.
    var hasWelcomed: Bool { didSet { save(hasWelcomed, "hasWelcomed") } }

    // MARK: Timings, from the pacing
    /// Diagnostics run scenes faster than any preset.
    @ObservationIgnored var timingOverride: (lineGap: Double, pauseScale: Double)?
    var lineGap: Double { timingOverride?.lineGap ?? pacing.lineGap }
    var pauseScale: Double { timingOverride?.pauseScale ?? pacing.pauseScale }
    var silenceTimeout: Double { pacing.silenceTimeout }
    /// Seconds of being stuck before a prompt; 0 for never.
    var autoHintDelay: Double { promptWhenStuck ? RehearsalDefaults.promptDelay : 0 }

    init() {
        let d = UserDefaults.standard
        func value<T>(_ key: String, _ fallback: T) -> T { d.object(forKey: key) as? T ?? fallback }
        playbackRate = value("playbackRate", 1.0)
        // Earlier versions had a slider for the gap between lines: keep its nearest preset.
        pacing = Pacing(rawValue: value("pacing", "")) ?? Pacing.nearest(lineGap: value("lineGap", Pacing.normal.lineGap))
        readStageDirections = value("readStageDirections", true)
        readSceneHeadings = value("readSceneHeadings", false)

        // Earlier versions had two switches for this, and a delay for the prompt.
        mistakeHelp = MistakeHelp(rawValue: value("mistakeHelp", ""))
            ?? MistakeHelp(replays: value("teachAfterMistake", true), saysAgain: value("sayAgainAfterReplay", true))
        promptWhenStuck = value("promptWhenStuck", value("autoHintDelay", RehearsalDefaults.promptDelay) > 0)
        playChime = value("playChime", true)
        // Stored as "en-US" (BCP 47), matching the language picker; older builds saved "en_US".
        recognitionLocale = value("recognitionLocale", Locale.current.identifier).replacingOccurrences(of: "_", with: "-")
        memoryLevel = MemoryLevel(rawValue: value("memoryLevel", MemoryLevel.firstLetters.rawValue)) ?? .firstLetters

        // The retired local-server option ran Kokoro: now the built-in Kokoro. Services once
        // reached with an API key of their own are gone.
        let provider = value("defaultProviderID", KokoroProvider.providerID)
        let chosen = provider == KokoroProvider.legacyProviderID ? KokoroProvider.providerID
            : RetiredProvider.names[provider] != nil ? AppleSpeechProvider.providerID : provider
        defaultProviderID = chosen
        #if APP_STORE
        advancedVoices = false
        #else
        advancedVoices = value("advancedVoices", ![KokoroProvider.providerID, AppleSpeechProvider.providerID].contains(chosen)
                               || LocalModelCatalog.isInstalled(LocalModelCatalog.breeze) || OpenRouterKey.get() != nil)
        #endif
        let savedTTS = value("openRouterTTSModel", OpenRouterSpeechCatalog.defaultModel)
        // Move people off models OpenRouter has retired, or that have a better successor.
        openRouterTTSModel = OpenRouterSpeechCatalog.retiredModels.contains(savedTTS) ? OpenRouterSpeechCatalog.defaultModel
            : OpenRouterSpeechCatalog.current(savedTTS)

        textScale = value("textScale", 1.0)
        let savedTheme = value("theme", "")
        let theme = AppTheme(saved: savedTheme) ?? .standard
        self.theme = theme
        appearance = AppTheme.Appearance(rawValue: value("appearance", "")) ?? AppTheme.formerAppearance(saved: savedTheme)
        hasWelcomed = value("hasWelcomed", false)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }
}
