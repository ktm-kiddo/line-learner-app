import Foundation
import Observation
import LineLearnerCore

/// Rehearsal preferences, the same ones the Mac has (minus voices and AI), kept in UserDefaults.
@Observable
final class Settings {
    @ObservationIgnored private let defaults: UserDefaults

    // MARK: Playback
    var playbackRate: Double { didSet { save(playbackRate, "playbackRate") } }
    var lineGap: Double { didSet { save(lineGap, "lineGap") } }
    /// Scripted "Pause." / "Beat." / "Silence." length, as a share of a natural stage pause.
    var pauseScale: Double { didSet { save(pauseScale, "pauseScale") } }
    var readStageDirections: Bool { didSet { save(readStageDirections, "readStageDirections") } }
    var readSceneHeadings: Bool { didSet { save(readSceneHeadings, "readSceneHeadings") } }
    var levelVoices: Bool { didSet { save(levelVoices, "levelVoices") } }
    var trimSilence: Bool { didSet { save(trimSilence, "trimSilence") } }
    var autoScroll: Bool { didSet { save(autoScroll, "autoScroll") } }

    // MARK: Perform
    var memoryLevel: MemoryLevel { didSet { save(memoryLevel.rawValue, "memoryLevel") } }
    var silenceTimeout: Double { didSet { save(silenceTimeout, "silenceTimeout") } }
    var autoHintDelay: Double { didSet { save(autoHintDelay, "autoHintDelay") } }
    var playChime: Bool { didSet { save(playChime, "playChime") } }
    var strictMode: Bool { didSet { save(strictMode, "strictMode") } }
    var strictThreshold: Double { didSet { save(strictThreshold, "strictThreshold") } }
    var teachAfterMistake: Bool { didSet { save(teachAfterMistake, "teachAfterMistake") } }
    /// After that replay, you say the line again (up to three goes in all).
    var sayAgainAfterReplay: Bool { didSet { save(sayAgainAfterReplay, "sayAgainAfterReplay") } }
    var cueWords: Int { didSet { save(cueWords, "cueWords") } }
    var recognitionLocale: String { didSet { save(recognitionLocale, "recognitionLocale") } }

    // MARK: Appearance
    var textScale: Double { didSet { save(textScale, "textScale") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func value<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
        playbackRate = value("playbackRate", 1.0)
        lineGap = value("lineGap", Pacing.normal.lineGap)
        pauseScale = value("pauseScale", Pacing.normal.pauseScale)
        readStageDirections = value("readStageDirections", true)
        readSceneHeadings = value("readSceneHeadings", false)
        levelVoices = value("levelVoices", true)
        trimSilence = value("trimSilence", true)
        autoScroll = value("autoScroll", true)

        memoryLevel = MemoryLevel(rawValue: value("memoryLevel", MemoryLevel.firstLetters.rawValue)) ?? .firstLetters
        silenceTimeout = value("silenceTimeout", 1.3)
        autoHintDelay = value("autoHintDelay", 5.0)
        playChime = value("playChime", true)
        strictMode = value("strictMode", false)
        strictThreshold = value("strictThreshold", 0.8)
        teachAfterMistake = value("teachAfterMistake", true)
        sayAgainAfterReplay = value("sayAgainAfterReplay", true)
        cueWords = value("cueWords", 6)
        recognitionLocale = value("recognitionLocale", Locale.current.identifier).replacingOccurrences(of: "_", with: "-")

        textScale = value("textScale", 1.0)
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
}

/// Quick presets for the time between lines and the length of scripted pauses.
enum Pacing: String, CaseIterable, Identifiable {
    case relaxed, normal, snappy
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var lineGap: Double { switch self { case .relaxed: 0.5; case .normal: 0.25; case .snappy: 0.08 } }
    var pauseScale: Double { switch self { case .relaxed: 1.0; case .normal: 0.7; case .snappy: 0.4 } }

    static func current(_ s: Settings) -> Pacing? {
        allCases.first { abs($0.lineGap - s.lineGap) < 0.01 && abs($0.pauseScale - s.pauseScale) < 0.01 }
    }

    func apply(to s: Settings) {
        s.lineGap = lineGap
        s.pauseScale = pauseScale
        s.trimSilence = true
    }
}
