import Foundation

/// A script's voices, as they go to the Apple Watch so it can rehearse with no phone nearby.
///
/// The phone works out every line a rehearsal could say aloud (`lines`), cuts the list into
/// bundles of a minute or two of speech each, and makes and sends them one at a time: a bundle
/// holds its lines' clips (small, speech-quality files) and says which line each is for. The watch
/// can use each as it lands, knows how many to expect, and after an interruption asks only for
/// the ones it hasn't got.
///
/// A `version` names everything that went into the audio (the words, who's cast as what voice):
/// when it changes, the watch starts over.
public enum WatchAudio {
    /// One thing a rehearsal says aloud.
    public struct Line: Hashable, Sendable {
        public var speaker: Speaker
        public var text: String
        public var direction: String?
    }

    /// Everything a rehearsal of the script could say, in script order, once each: every
    /// character's lines (yours too: Listen reads them), stage directions and scene headings.
    public static func lines(for script: Script) -> [Line] {
        var options = RehearsalOptions()
        options.mode = .listen
        options.readStageDirections = true
        options.readSceneHeadings = true
        var seen = Set<Line>()
        return RehearsalPlanner.steps(for: script, options: options).compactMap { step in
            guard case .speak(let speaker, let text, let direction) = step.action else { return nil }
            let line = Line(speaker: speaker, text: text, direction: direction)
            return seen.insert(line).inserted ? line : nil
        }
    }

    /// Cuts `lines` into runs of about `size` characters of speech (a minute and a half, or
    /// half a megabyte): small enough to resend one cheaply, few enough to send a whole play.
    public static func bundles(of lines: [Line], size: Int = 1500) -> [Range<Int>] {
        var bundles: [Range<Int>] = []
        var start = 0, length = 0
        for (i, line) in lines.enumerated() {
            length += line.text.count
            if length >= size {
                bundles.append(start..<i + 1)
                start = i + 1
                length = 0
            }
        }
        if start < lines.count { bundles.append(start..<lines.count) }
        return bundles
    }

    /// How the phone is getting on with a download the watch asked for.
    public struct Status: Codable, Hashable, Sendable {
        public var script: UUID
        public var version: String
        /// Bundles in all, and how many have been made and sent so far.
        public var count: Int
        public var sent: Int
        /// Why it can't be done.
        public var error: String?

        public init(script: UUID, version: String, count: Int, sent: Int, error: String? = nil) {
            self.script = script
            self.version = version
            self.count = count
            self.sent = sent
            self.error = error
        }
    }

    /// The name of the member of a bundle that says which line each clip is for (`[ClipIndex.Entry]`).
    public static let indexName = "clips.json"

    /// Named files as one blob, and back: each is its name's length (2 bytes), the name, the
    /// data's length (4 bytes), and the data.
    public enum Bundle {
        public static func pack(_ files: [(name: String, data: Data)]) -> Data {
            var packed = Data()
            for file in files {
                let name = Data(file.name.utf8)
                withUnsafeBytes(of: UInt16(name.count).littleEndian) { packed.append(contentsOf: $0) }
                packed.append(name)
                withUnsafeBytes(of: UInt32(file.data.count).littleEndian) { packed.append(contentsOf: $0) }
                packed.append(file.data)
            }
            return packed
        }

        /// nil if it's cut short or otherwise not a bundle.
        public static func unpack(_ packed: Data) -> [(name: String, data: Data)]? {
            var files: [(name: String, data: Data)] = []
            var at = packed.startIndex
            func take(_ count: Int) -> Data? {
                guard count >= 0, packed.endIndex - at >= count else { return nil }
                defer { at += count }
                return packed.subdata(in: at..<at + count)
            }
            while at < packed.endIndex {
                guard let nameLength = take(2), let name = take(Int(nameLength[0]) | Int(nameLength[1]) << 8).flatMap({ String(data: $0, encoding: .utf8) }),
                      let length = take(4), let data = take(length.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }) else { return nil }
                files.append((name, data))
            }
            return files
        }
    }
}
