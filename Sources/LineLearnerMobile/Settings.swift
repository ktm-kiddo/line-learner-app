import Foundation
import Observation
import LineLearnerCore

/// Rehearsal preferences, the same few the Mac has (minus voices and AI), kept in UserDefaults.
/// Timings aren't set one by one: they follow from the `Pacing` preset.
@Observable
final class Settings {
    @ObservationIgnored private let defaults: UserDefaults

    // MARK: Playback
    var playbackRate: Double { didSet { save(playbackRate, "playbackRate") } }
    var pacing: Pacing { didSet { save(pacing.rawValue, "pacing") } }
    var readStageDirections: Bool { didSet { save(readStageDirections, "readStageDirections") } }
    var readSceneHeadings: Bool { didSet { save(readSceneHeadings, "readSceneHeadings") } }

    // MARK: Perform
    var memoryLevel: MemoryLevel { didSet { save(memoryLevel.rawValue, "memoryLevel") } }
    var mistakeHelp: MistakeHelp { didSet { save(mistakeHelp.rawValue, "mistakeHelp") } }
    /// Show the next few words when you've been stuck a while (saying “Line!” always does).
    var promptWhenStuck: Bool { didSet { save(promptWhenStuck, "promptWhenStuck") } }
    var playChime: Bool { didSet { save(playChime, "playChime") } }
    var recognitionLocale: String { didSet { save(recognitionLocale, "recognitionLocale") } }

    // MARK: Appearance
    var textScale: Double { didSet { save(textScale, "textScale") } }
    /// The theme chosen.
    var theme: AppTheme { didSet { save(theme.rawValue, "theme") } }
    /// Light, dark or the phone's own, whatever the theme.
    var appearance: AppTheme.Appearance { didSet { save(appearance.rawValue, "appearance") } }

    // MARK: First launch
    /// The sample scene and the tutorial have been offered.
    var hasWelcomed: Bool { didSet { save(hasWelcomed, "hasWelcomed") } }

    // MARK: Timings, from the pacing
    var lineGap: Double { pacing.lineGap }
    var pauseScale: Double { pacing.pauseScale }
    var silenceTimeout: Double { pacing.silenceTimeout }
    /// Seconds of being stuck before a prompt; 0 for never.
    var autoHintDelay: Double { promptWhenStuck ? RehearsalDefaults.promptDelay : 0 }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func value<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
        playbackRate = value("playbackRate", 1.0)
        // Earlier versions had a slider for the gap between lines: keep its nearest preset.
        pacing = Pacing(rawValue: value("pacing", "")) ?? value("lineGap", Double?.none).map(Pacing.nearest) ?? .normal
        readStageDirections = value("readStageDirections", true)
        readSceneHeadings = value("readSceneHeadings", false)

        memoryLevel = MemoryLevel(rawValue: value("memoryLevel", MemoryLevel.firstLetters.rawValue)) ?? .firstLetters
        // Earlier versions had two switches for this, and a delay for the prompt.
        mistakeHelp = MistakeHelp(rawValue: value("mistakeHelp", ""))
            ?? MistakeHelp(replays: value("teachAfterMistake", true), saysAgain: value("sayAgainAfterReplay", true))
        promptWhenStuck = value("promptWhenStuck", value("autoHintDelay", RehearsalDefaults.promptDelay) > 0)
        playChime = value("playChime", true)
        recognitionLocale = value("recognitionLocale", Locale.current.identifier).replacingOccurrences(of: "_", with: "-")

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

    // MARK: Where you left off

    /// The line each script was last at, so it reopens there.
    func lastLine(in scriptID: UUID) -> UUID? {
        (defaults.dictionary(forKey: "lastLine")?[scriptID.uuidString] as? String).flatMap(UUID.init)
    }

    func setLastLine(_ blockID: UUID, in scriptID: UUID) {
        var all = defaults.dictionary(forKey: "lastLine") ?? [:]
        all[scriptID.uuidString] = blockID.uuidString
        defaults.set(all, forKey: "lastLine")
    }

    /// How long you've rehearsed each script here (see `PracticeTracker`).
    var practiceLog: PracticeLog {
        get { defaults.data(forKey: "practiceLog").flatMap { try? JSONDecoder().decode(PracticeLog.self, from: $0) } ?? PracticeLog() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "practiceLog") }
    }
}
