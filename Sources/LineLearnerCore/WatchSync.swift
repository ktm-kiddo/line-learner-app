import Foundation

/// What the iPhone and the Apple Watch say to each other. Both apps use these types, so what one
/// sends is what the other reads.
///
/// Scripts go one way, phone to watch, at first without their audio (the watch reads them in its
/// own voice until the voices are downloaded: see `WatchAudio`):
///
/// 1. The phone publishes a `Manifest`: every script it has, a digest of each, and who you play.
/// 2. The watch publishes what it `have`s: each script's digest.
/// 3. The phone sends the scripts whose digests differ. The watch deletes those not in the manifest.
///
/// Both lists are "latest value wins" messages the system delivers whenever it next can, so the
/// two converge without either app having to be open at the same time.
///
/// Scripts go as files, which the system carries in the background. When the watch app is open
/// and still waiting, it also asks outright (`want`), and the phone answers at once with the
/// script in `Parts`: live messages are small, so it's compressed and cut into pieces.
public enum WatchSync {
    /// Keys of the dictionaries WatchConnectivity carries.
    public enum Key {
        /// Phone → watch application context (and with the `state` a newly opened watch app asks
        /// for): an encoded `Manifest`.
        public static let manifest = "manifest"
        /// Watch → phone application context: `[script ID: digest]`.
        public static let have = "have"
        /// File metadata: the script's ID and digest.
        public static let script = "script"
        public static let digest = "digest"
        /// Live messages: an encoded `RemoteState` (phone → watch) or `RemoteCommand` (watch → phone).
        public static let state = "state"
        public static let command = "command"
        /// Watch → phone live message: `[script ID]` to send now.
        public static let want = "want"
        /// Phone → watch live message: one piece of a script (with `script` and `digest`), which
        /// piece it is, and of how many.
        public static let part = "part"
        public static let index = "index"
        public static let count = "count"
        /// Phone → watch live message: an encoded `WatchAudio.Status`.
        public static let audio = "audio"
        /// File metadata (or, live, with `part`): a bundle of a script's audio — which version
        /// of it, which bundle (`bundle`), and of how many (`bundles`).
        public static let version = "version"
        public static let bundle = "bundle"
        public static let bundles = "bundles"
        /// Phone → watch application context and live state: whether Greenroom Supporter, which
        /// unlocks the watch app, has been bought (a Bool). Until it has, the phone sends no scripts.
        /// Also watch → phone application context (with `have`): whether the watch's own App Store
        /// says it's been bought, so a purchase made on the watch unlocks it straight away, before
        /// the phone's App Store has heard.
        public static let supporter = "supporter"
    }

    public struct Manifest: Codable, Hashable, Sendable {
        public struct Entry: Codable, Hashable, Sendable {
            public var id: UUID
            public var digest: String
            /// Who you're playing. Kept out of the digest, so choosing a part doesn't resend the play.
            public var mine: [UUID]

            public init(id: UUID, digest: String, mine: [UUID]) {
                self.id = id
                self.digest = digest
                self.mine = mine
            }
        }

        /// In the phone's library order.
        public var scripts: [Entry]

        public init(scripts: [Entry] = []) {
            self.scripts = scripts
        }

        /// The scripts the watch still needs, given the digests it has.
        public func missing(from have: [String: String]) -> [UUID] {
            scripts.filter { have[$0.id.uuidString] != $0.digest }.map(\.id)
        }
    }

    /// A script as the watch gets it: without the source text it was parsed from (often the
    /// biggest part, and only the Mac re-analyses), and without who you play (see `Manifest`).
    public static func payload(for script: Script) -> Data {
        var script = script
        script.sourceText = ""
        script.myCharacterIDs = []
        return (try? encoder.encode(script)) ?? Data()
    }

    public static func script(from payload: Data) throws -> Script {
        try decoder.decode(Script.self, from: payload)
    }

    /// A short fingerprint of a payload (FNV-1a): enough to tell "changed" from "the same".
    public static func digest(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    /// A payload as pieces small enough to send as live messages, and back again.
    public enum Parts {
        public static func split(_ payload: Data, size: Int = 40_000) -> [Data] {
            let packed = (try? (payload as NSData).compressed(using: .zlib) as Data) ?? Data()
            return stride(from: 0, to: packed.count, by: max(1, size)).map { packed.subdata(in: $0..<min($0 + size, packed.count)) }
        }

        /// nil if a piece is missing or they don't fit together.
        public static func join(_ parts: [Data]) -> Data? {
            guard !parts.isEmpty else { return nil }
            return try? (parts.reduce(into: Data()) { $0.append($1) } as NSData).decompressed(using: .zlib) as Data
        }
    }

    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? encoder.encode(value)) ?? Data()
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        data.flatMap { try? decoder.decode(type, from: $0) }
    }

    /// Sorted keys, so the same script always encodes to the same bytes (and digest).
    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// The phone's rehearsal as the watch shows it. Lines are named by ID: the watch has the script.
public struct RemoteState: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case idle, preparing, speaking, gap, pause, listening, reviewing, finished

        public init(from decoder: Decoder) throws {
            self = Phase(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .idle
        }
    }

    /// The script open on the phone, if any.
    public var scriptID: UUID?
    public var blockID: UUID?
    public var phase: Phase = .idle
    public var mode: RehearsalMode = .listen
    /// Playing, rather than paused.
    public var isActive = false
    public var done = 0
    public var total = 0
    /// Who's speaking: `narrator` or a character's ID (as `ClipIndex.speakerKey`).
    public var speaker: String?
    /// Your line, while you're saying it: how many of its words have been heard…
    public var reached: Int?
    /// …which are shown as a prompt…
    public var hintRange: Range<Int>?
    /// …and how the rest are hidden.
    public var memory: MemoryLevel = .full
    /// The phone is following your words; otherwise you tap ✓ when you've said the line.
    public var hearsYou = true
    public var message: String?
    public var error: String?

    public init() {}

    /// Your turn to speak.
    public var isYourLine: Bool { phase == .listening || phase == .reviewing }
}

/// What the watch asks of the phone.
public enum RemoteCommand: Codable, Hashable, Sendable {
    /// Send the current `RemoteState`.
    case state
    /// Open a script and rehearse it: from where it was left, or one scene (`blocks`) from its top.
    case play(script: UUID, mode: RehearsalMode, blocks: Range<Int>?)
    case playPause
    case next
    case previous
    case setMode(RehearsalMode)
    /// While it's your line: show the next few words, you've finished it, skip it.
    case hint
    case done
    case skip
    /// Who you're playing in a script.
    case setMine(script: UUID, characters: [UUID])
    /// Send a script's audio, to rehearse on the watch alone: all of it, or (when `version` is
    /// still the one the phone would send) only the bundles not in `have`.
    case download(script: UUID, version: String?, have: [Int])
    /// Stop sending it.
    case cancelDownload(script: UUID)

    /// Must arrive even if the phone can't be reached now, rather than only make sense live.
    public var isLasting: Bool {
        switch self {
        case .setMine, .download, .cancelDownload: true
        default: false
        }
    }
}
