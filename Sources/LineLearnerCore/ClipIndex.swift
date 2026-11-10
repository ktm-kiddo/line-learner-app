import Foundation

/// Which audio file plays for each thing a rehearsal says aloud, keyed the way the rehearsal
/// planner asks for it: who speaks, the words, and the acting direction.
///
/// Written into shared packages, so a device that can't render the Mac's voices (the phone app)
/// plays exactly what the Mac would. Audio files are named by a hash of the voice and its
/// settings, which only the Mac that cast the script can work out; this index says it plainly.
public struct ClipIndex: Codable, Hashable, Sendable {
    public static let fileName = "clips.json"

    public struct Clip: Codable, Hashable, Sendable {
        /// The audio file's name in the package's `audio` folder.
        public var file: String
        /// Speed to play it at, for voices whose own speed isn't rendered into the file.
        public var rate: Double

        public init(file: String, rate: Double = 1) {
            self.file = file
            self.rate = rate
        }
    }

    public struct Entry: Codable, Hashable, Sendable {
        /// `narrator`, or the speaking character's ID.
        public var speaker: String
        public var text: String
        public var direction: String?
        /// Several for an ensemble line, which play together.
        public var clips: [Clip]

        public init(speaker: String, text: String, direction: String?, clips: [Clip]) {
            self.speaker = speaker
            self.text = text
            self.direction = direction
            self.clips = clips
        }
    }

    public var format = 1
    public var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public static func speakerKey(_ speaker: Speaker) -> String {
        switch speaker {
        case .narrator: "narrator"
        case .character(let id): id.uuidString
        }
    }

    /// Every file the index refers to.
    public var files: Set<String> { Set(entries.flatMap { $0.clips.map(\.file) }) }

    /// Finds entries quickly. Built once per script, since a play has thousands of them.
    public struct Lookup: Sendable {
        private var exact: [String: [Clip]] = [:]
        private var anyDirection: [String: [Clip]] = [:]

        public init(_ index: ClipIndex) {
            for entry in index.entries where !entry.clips.isEmpty {
                exact[Self.key(entry.speaker, entry.text, entry.direction)] = entry.clips
                let loose = Self.key(entry.speaker, entry.text, nil)
                if anyDirection[loose] == nil || entry.direction == nil { anyDirection[loose] = entry.clips }
            }
        }

        /// The clips for one spoken step: the exact match, else the same words with any direction
        /// (replaying your line after a mistake asks without one).
        public func clips(for speaker: Speaker, text: String, direction: String?) -> [Clip]? {
            let who = ClipIndex.speakerKey(speaker)
            return exact[Self.key(who, text, direction)] ?? anyDirection[Self.key(who, text, nil)]
        }

        public var isEmpty: Bool { exact.isEmpty }

        private static func key(_ speaker: String, _ text: String, _ direction: String?) -> String {
            [speaker, text, direction ?? ""].joined(separator: "\u{1F}")
        }
    }
}
