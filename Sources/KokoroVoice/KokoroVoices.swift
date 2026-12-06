import Foundation

/// One of Kokoro v1.0's English voices.
public struct KokoroVoice: Sendable, Hashable, Identifiable {
    /// Kokoro's own name for it: "af_heart" is American (a), female (f), Heart.
    public var id: String
    /// Its number in sherpa-onnx's kokoro-multi-lang-v1_0.
    public var speakerID: Int32
    /// hexgrad's quality grade, "A" to "F+".
    public var grade: String
    /// How it comes across to the ear, for casting.
    public var style: String

    public var name: String { id.split(separator: "_").last.map { String($0).capitalized } ?? id }
    public var isBritish: Bool { id.hasPrefix("b") }
    public var isFemale: Bool { id.dropFirst().hasPrefix("f") }
    public var locale: String { isBritish ? "en-GB" : "en-US" }
    /// The grades folded into three steps (casting prefers the better ones, but the spread stays
    /// below the penalty for reusing a voice, so a cast gets distinct voices first).
    public var quality: Int { grade.hasPrefix("A") || grade.hasPrefix("B") ? 2 : grade == "C+" || grade == "C" ? 1 : 0 }
    /// "American · warm lively", for a voice menu.
    public var summary: String { "\(isBritish ? "British" : "American") · \(style)" }
}

public enum KokoroVoices {
    public static let providerID = "kokoro"

    public static let all: [KokoroVoice] = [
        .init(id: "af_alloy", speakerID: 0, grade: "C", style: "neutral"),
        .init(id: "af_aoede", speakerID: 1, grade: "C+", style: "breezy"),
        .init(id: "af_bella", speakerID: 2, grade: "A-", style: "warm lively"),
        .init(id: "af_heart", speakerID: 3, grade: "A", style: "warm"),
        .init(id: "af_jessica", speakerID: 4, grade: "D", style: "bright youthful"),
        .init(id: "af_kore", speakerID: 5, grade: "C+", style: "firm"),
        .init(id: "af_nicole", speakerID: 6, grade: "B-", style: "soft breathy"),
        .init(id: "af_nova", speakerID: 7, grade: "C", style: "energetic youthful"),
        .init(id: "af_river", speakerID: 8, grade: "D", style: "calm"),
        .init(id: "af_sarah", speakerID: 9, grade: "C+", style: "gentle"),
        .init(id: "af_sky", speakerID: 10, grade: "C-", style: "light youthful"),
        .init(id: "am_adam", speakerID: 11, grade: "F+", style: "deep"),
        .init(id: "am_echo", speakerID: 12, grade: "D", style: "calm resonant"),
        .init(id: "am_eric", speakerID: 13, grade: "D", style: "confident"),
        .init(id: "am_fenrir", speakerID: 14, grade: "C+", style: "excitable"),
        .init(id: "am_liam", speakerID: 15, grade: "D", style: "youthful"),
        .init(id: "am_michael", speakerID: 16, grade: "C+", style: "warm"),
        .init(id: "am_onyx", speakerID: 17, grade: "D", style: "deep authoritative"),
        .init(id: "am_puck", speakerID: 18, grade: "C+", style: "upbeat mischievous"),
        .init(id: "am_santa", speakerID: 19, grade: "D-", style: "santa jolly"),
        .init(id: "bf_alice", speakerID: 20, grade: "D", style: "bright"),
        .init(id: "bf_emma", speakerID: 21, grade: "B-", style: "clear"),
        .init(id: "bf_isabella", speakerID: 22, grade: "C", style: "smooth"),
        .init(id: "bf_lily", speakerID: 23, grade: "D", style: "light youthful"),
        .init(id: "bm_daniel", speakerID: 24, grade: "D", style: "clear"),
        .init(id: "bm_fable", speakerID: 25, grade: "C", style: "storyteller"),
        .init(id: "bm_george", speakerID: 26, grade: "C", style: "mature"),
        .init(id: "bm_lewis", speakerID: 27, grade: "D+", style: "deep mature"),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func voice(_ id: String) -> KokoroVoice? { byID[id] }
}
