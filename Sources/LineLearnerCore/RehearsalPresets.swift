import Foundation

/// How brisk a rehearsal is. One choice sets every timing, in place of a slider for each.
public enum Pacing: String, CaseIterable, Identifiable, Sendable {
    case relaxed, normal, snappy

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// What choosing it does, in a line.
    public var summary: String {
        switch self {
        case .relaxed: "Unhurried, with room to breathe between lines and longer to say yours."
        case .normal: "A brisk stage pace: each cue follows quickly on the last."
        case .snappy: "Cues follow straight on, and pauses are short."
        }
    }

    /// Seconds between one line and the next.
    public var lineGap: Double {
        switch self { case .relaxed: 0.25; case .normal: 0.08; case .snappy: 0.03 }
    }

    /// Scripted "Pause." / "Beat." / "Silence." length, as a share of a natural stage pause.
    public var pauseScale: Double {
        switch self { case .relaxed: 0.7; case .normal: 0.4; case .snappy: 0.28 }
    }

    /// In Perform mode, how long you can go quiet before the scene moves on.
    public var silenceTimeout: Double {
        switch self { case .relaxed: 1.3; case .normal: 1.0; case .snappy: 0.85 }
    }

    /// The preset closest to a gap between lines chosen by hand, in versions that had a slider.
    /// Measured against the gaps the presets had then (each is quicker now), so the slider's
    /// default still becomes Normal.
    public static func nearest(lineGap: Double) -> Pacing {
        allCases.min { abs($0.sliderEraGap - lineGap) < abs($1.sliderEraGap - lineGap) } ?? .normal
    }

    private var sliderEraGap: Double {
        switch self { case .relaxed: 0.5; case .normal: 0.25; case .snappy: 0.08 }
    }
}

/// What Perform mode does when you get a line wrong.
public enum MistakeHelp: String, CaseIterable, Identifiable, Sendable {
    /// Marks the words you missed and moves on.
    case carryOn
    /// Plays the line as it's written, then moves on.
    case hearIt
    /// Plays the line, then you say it again (up to three goes in all).
    case tryAgain

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .carryOn: "Carry On"
        case .hearIt: "Play It to Me"
        case .tryAgain: "Play It, Then I Try Again"
        }
    }

    /// What earlier versions' two switches (replay the line; then say it again) amount to.
    public init(replays: Bool, saysAgain: Bool) {
        self = !replays ? .carryOn : saysAgain ? .tryAgain : .hearIt
    }
}

/// The parts of a rehearsal that were once settings and are now simply how the app works.
public enum RehearsalDefaults {
    /// In Perform mode, seconds of being stuck before the next few words are shown.
    public static let promptDelay = 5.0
    /// How many words of the line before yours a cue drill plays.
    public static let cueWords = 6
}
