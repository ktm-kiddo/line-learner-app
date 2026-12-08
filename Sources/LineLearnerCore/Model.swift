import Foundation

// MARK: - Script

/// A complete play. Stored as one JSON document so scripts are portable,
/// shareable with castmates, and diff-able in git.
public struct Script: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var createdAt: Date
    public var updatedAt: Date
    public var characters: [Role]
    /// Flat, ordered list of blocks. Scene boundaries are `.sceneHeading` blocks.
    /// A flat list keeps editing, playback cursors and indices trivial.
    public var blocks: [Block]
    /// Characters the user is currently rehearsing as.
    public var myCharacterIDs: Set<UUID>
    public var narrator: VoiceSelection?
    /// How the narrator should sound, for voices designed from a description (Breeze). Empty: a
    /// calm, neutral stage narrator.
    public var narratorNote: String
    /// Raw source text, kept so the script can be re-analysed later.
    public var sourceText: String
    /// Places the actor marked to come back to, listed beside the scenes. See `orderedBookmarks`.
    public var bookmarks: [Bookmark] = []
    /// When this copy was last saved, by any change (unlike `updatedAt`, which choosing a part or
    /// moving through the script leaves alone). iCloud sync keeps the later of two copies. Nil in
    /// files from before it.
    public var savedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        author: String = "",
        characters: [Role] = [],
        blocks: [Block] = [],
        sourceText: String = ""
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.createdAt = .now
        self.updatedAt = .now
        self.characters = characters
        self.blocks = blocks
        self.myCharacterIDs = []
        self.narrator = nil
        self.narratorNote = ""
        self.sourceText = sourceText
    }

    public func character(_ id: UUID?) -> Role? {
        guard let id else { return nil }
        return characters.first { $0.id == id }
    }

    public func index(ofBlock id: UUID) -> Int? {
        blocks.firstIndex { $0.id == id }
    }

    /// Scenes derived from heading blocks. Content before the first heading forms a prologue scene.
    public var scenes: [SceneRange] {
        var result: [SceneRange] = []
        var start = 0
        func close(at end: Int) {
            guard end > start else { return }
            let heading = blocks[start].kind == .sceneHeading ? blocks[start] : nil
            result.append(SceneRange(title: heading?.plainText ?? "Opening", range: start..<end, headingID: heading?.id))
        }
        for (i, block) in blocks.enumerated() where block.kind == .sceneHeading && i > start {
            close(at: i)
            start = i
        }
        close(at: blocks.count)
        return result
    }

    /// Does `characterID`'s owner speak this block? Handles group lines ("ALL", "KID & PARENT").
    public func isSpoken(by characterIDs: Set<UUID>, block: Block) -> Bool {
        guard block.kind == .dialogue, let speaker = block.characterID else { return false }
        if characterIDs.contains(speaker) { return true }
        guard let c = character(speaker) else { return false }
        if c.isChorus { return !characterIDs.isEmpty }
        return !c.groupMemberIDs.isEmpty && !characterIDs.isDisjoint(with: c.groupMemberIDs)
    }

    /// Who says a line given to `id`: the members of a group cue ("KID & PARENT"), else just them.
    public func speakers(of id: UUID?) -> [UUID] {
        guard let id else { return [] }
        if let members = character(id)?.groupMemberIDs, !members.isEmpty { return members }
        return [id]
    }

    /// The speaker to give a line said by `ids` in unison: one of them alone, or the group cue made
    /// of exactly them, added (named "MARY, JOHN & SUE") if the script doesn't have one yet. The
    /// group isn't a character of its own: it's hidden from the cast and speaks with its members' voices.
    public mutating func speaker(saying ids: [UUID]) -> UUID? {
        var members: [UUID] = []
        for id in ids.flatMap({ speakers(of: $0) }) where !members.contains(id) && character(id)?.isIndividual == true {
            members.append(id)
        }
        guard members.count > 1 else { return members.first ?? ids.first }
        if let existing = characters.first(where: { !$0.groupMemberIDs.isEmpty && Set($0.groupMemberIDs) == Set(members) }) {
            return existing.id
        }
        let names = members.compactMap { character($0)?.name }
        var group = Role(name: names.dropLast().joined(separator: ", ") + " & " + names.last!,
                         colorIndex: character(members[0])?.colorIndex ?? 0)
        group.groupMemberIDs = members
        characters.append(group)
        return group.id
    }

    public func lineCount(for characterID: UUID) -> Int {
        blocks.lazy.filter { $0.kind == .dialogue && $0.characterID == characterID }.count
    }

    /// Every character's number of lines, counted in one pass over the script (`lineCount(for:)`
    /// is a pass each, too slow to call per comparison in a sort).
    public func lineCounts() -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for block in blocks where block.kind == .dialogue {
            if let id = block.characterID { counts[id, default: 0] += 1 }
        }
        return counts
    }

    /// The cast as it's listed: the individual characters, most lines first (ties keep the
    /// script's order).
    public func castByLines() -> [Role] {
        let counts = lineCounts()
        return characters.enumerated()
            .filter { $0.element.isIndividual }
            .sorted { a, b in
                let (ca, cb) = (counts[a.element.id] ?? 0, counts[b.element.id] ?? 0)
                return ca != cb ? ca > cb : a.offset < b.offset
            }
            .map(\.element)
    }

    /// Each block's position, for looking up many at once (`index(ofBlock:)` scans the script).
    public func blockIndices() -> [UUID: Int] {
        Dictionary(blocks.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Bookmarks

/// A named place in the script the actor marked ("The fight", "Where I always dry"), to jump to
/// the way they jump to a scene.
public struct Bookmark: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// The line it sits on. A bookmark whose line is gone isn't listed (see `orderedBookmarks`).
    public var blockID: UUID
    public var name: String

    public init(id: UUID = UUID(), blockID: UUID, name: String) {
        self.id = id
        self.blockID = blockID
        self.name = name
    }
}

/// A bookmark and where it is in the script.
public struct PlacedBookmark: Hashable, Sendable, Identifiable {
    public var bookmark: Bookmark
    /// Its line's position in `Script.blocks`.
    public var index: Int
    public var id: UUID { bookmark.id }
}

extension Script {
    /// The bookmarks in script order. One whose line was deleted is left out (and comes back if
    /// the deletion is undone).
    public var orderedBookmarks: [PlacedBookmark] {
        guard !bookmarks.isEmpty else { return [] }
        return bookmarks.compactMap { mark in index(ofBlock: mark.blockID).map { PlacedBookmark(bookmark: mark, index: $0) } }
            .sorted { $0.index < $1.index }
    }

    public func bookmark(onBlock id: UUID) -> Bookmark? {
        bookmarks.first { $0.blockID == id }
    }

    /// Bookmarks a line (one bookmark per line: a second one renames the first). An empty name
    /// becomes `suggestedBookmarkName`.
    @discardableResult
    public mutating func addBookmark(onBlock blockID: UUID, name: String = "") -> Bookmark? {
        guard index(ofBlock: blockID) != nil else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? suggestedBookmarkName(forBlock: blockID) : trimmed
        if let i = bookmarks.firstIndex(where: { $0.blockID == blockID }) {
            bookmarks[i].name = name
            return bookmarks[i]
        }
        let mark = Bookmark(blockID: blockID, name: name)
        bookmarks.append(mark)
        return mark
    }

    public mutating func renameBookmark(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks[i].name = name
    }

    public mutating func removeBookmark(_ id: UUID) {
        bookmarks.removeAll { $0.id == id }
    }

    /// A name for a bookmark nobody named: the heading it's on, or who speaks and how the line
    /// starts ("Kid: I didn't touch it, I…").
    public func suggestedBookmarkName(forBlock blockID: UUID) -> String {
        guard let block = blocks.first(where: { $0.id == blockID }) else { return "Bookmark" }
        let words = (block.kind == .dialogue ? block.spokenText : block.plainText).split(whereSeparator: \.isWhitespace)
        var start = words.prefix(6).joined(separator: " ")
        if words.count > 6 { start = start.trimmingCharacters(in: CharacterSet(charactersIn: ",;:.-–— ")) + "…" }
        if block.kind == .sceneHeading { return start.isEmpty ? "Bookmark" : NameCase.display(start) }
        guard block.kind == .dialogue, let who = character(block.characterID) else { return start.isEmpty ? "Bookmark" : start }
        let name = NameCase.display(who.name)
        return start.isEmpty ? name : "\(name): \(start)"
    }

    /// What a bookmark covers when it's rehearsed on its own: from its line to the end of its scene.
    public func range(of placed: PlacedBookmark) -> Range<Int> {
        let end = scenes.first { $0.range.contains(placed.index) }?.range.upperBound ?? blocks.count
        return placed.index..<end
    }

    /// Gives every line a new id (a duplicate must not share rehearsal state with the original),
    /// keeping the bookmarks on their lines.
    public mutating func renewBlockIDs() {
        var renamed: [UUID: UUID] = [:]
        for i in blocks.indices {
            let id = UUID()
            renamed[blocks[i].id] = id
            blocks[i].id = id
        }
        bookmarks = bookmarks.compactMap { mark in
            guard let id = renamed[mark.blockID] else { return nil }
            return Bookmark(blockID: id, name: mark.name)
        }
    }
}

public struct SceneRange: Hashable, Sendable, Identifiable {
    public var title: String
    public var range: Range<Int>
    public var headingID: UUID?
    public var id: Int { range.lowerBound }
}

/// An act and the scenes inside it. Parts outside any act (an opening, a prologue, an epilogue)
/// are entries of their own with no scenes.
public struct ActRange: Hashable, Sendable, Identifiable {
    public var title: String
    public var range: Range<Int>
    public var headingID: UUID?
    public var scenes: [SceneRange]
    /// A real act ("ACT TWO"), rather than a prologue or opening beside the acts.
    public var isAct: Bool
    public var id: Int { range.lowerBound }
    /// The whole act as one range, for navigating or rehearsing it.
    public var asScene: SceneRange { SceneRange(title: title, range: range, headingID: headingID) }
}

extension Script {
    /// The play's acts, each holding its scenes, when its headings name acts ("ACT ONE", then
    /// "SCENE 1", "SCENE 2"…; or "ACT I, SCENE 2"). Empty for scripts divided into scenes only.
    public var acts: [ActRange] {
        let scenes = self.scenes
        guard scenes.contains(where: { ActHeading.number($0.title) != nil }) else { return [] }
        var acts: [ActRange] = []
        var current: Int?
        for scene in scenes {
            if let number = ActHeading.number(scene.title), number != current {
                current = number
                let actOnly = ActHeading.isActOnly(scene.title)
                acts.append(ActRange(title: actOnly ? scene.title : ActHeading.actPart(scene.title), range: scene.range,
                                     headingID: scene.headingID, scenes: actOnly ? [] : [scene], isAct: true))
            } else if current == nil || ActHeading.standsAlone(scene.title) {
                // Before the first act, or a prologue/epilogue between them.
                current = ActHeading.standsAlone(scene.title) ? nil : current
                acts.append(ActRange(title: scene.title, range: scene.range, headingID: scene.headingID, scenes: [], isAct: false))
            } else {
                acts[acts.count - 1].scenes.append(scene)
                acts[acts.count - 1].range = acts[acts.count - 1].range.lowerBound..<scene.range.upperBound
            }
        }
        return acts
    }

    /// Scenes to count and list: with acts, the scenes inside them (an act with none counts as one).
    public var sceneCount: Int {
        let acts = self.acts
        guard !acts.isEmpty else { return scenes.count }
        return acts.reduce(0) { $0 + max(1, $1.scenes.count) }
    }
}

/// Reading act headings: "ACT ONE", "Act 2", "ACT II, SCENE 3: The Garden".
public enum ActHeading {
    nonisolated(unsafe) static let act = #/(?i)^\s*act\s+([ivxlc]+|\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten)\b/#
    nonisolated(unsafe) static let scene = #/(?i)\bscene\s+([ivxlc]+|\d{1,3}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b/#
    nonisolated(unsafe) static let alone = #/(?i)^\s*(prologue|epilogue|entr'?acte|entr’acte)\b.*/#

    /// Which act a heading starts or belongs to, as a number, so "Act 1" and "ACT ONE" agree.
    public static func number(_ heading: String) -> Int? {
        guard let m = heading.firstMatch(of: act) else { return nil }
        return value(String(m.1))
    }

    /// "ACT ONE" alone, not "ACT ONE, SCENE 2".
    public static func isActOnly(_ heading: String) -> Bool {
        number(heading) != nil && heading.firstMatch(of: scene) == nil
    }

    public static func standsAlone(_ heading: String) -> Bool { heading.wholeMatch(of: alone) != nil }

    /// "ACT II, SCENE 3: The Garden" → "ACT II".
    public static func actPart(_ heading: String) -> String {
        guard let m = heading.firstMatch(of: act) else { return heading }
        return String(heading[m.range]).trimmingCharacters(in: .whitespaces)
    }

    /// A scene's title inside its act: "ACT II, SCENE 3: The Garden" → "SCENE 3: The Garden".
    public static func sceneTitle(_ heading: String) -> String {
        guard number(heading) != nil, let m = heading.firstMatch(of: scene) else { return heading }
        return String(heading[m.range.lowerBound...])
    }

    static func value(_ word: String) -> Int? {
        let w = word.lowercased()
        if let n = Int(w) { return n }
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        if let i = words.firstIndex(of: w) { return i + 1 }
        let roman: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100]
        var total = 0, previous = 0
        for c in w.reversed() {
            guard let v = roman[c] else { return nil }
            total += v < previous ? -v : v
            previous = max(previous, v)
        }
        return total > 0 ? total : nil
    }
}

// MARK: - Block

public enum BlockKind: String, Codable, CaseIterable, Sendable {
    case sceneHeading
    case direction
    case dialogue
    case transition

    public var label: String {
        switch self {
        case .sceneHeading: "Scene Heading"
        case .direction: "Stage Direction"
        case .dialogue: "Dialogue"
        case .transition: "Transition"
        }
    }
}

/// A piece of a dialogue line: spoken words, or an inline parenthetical like "(without looking up)".
public enum Segment: Codable, Hashable, Sendable {
    case spoken(String)
    case parenthetical(String)

    public var text: String {
        switch self {
        case .spoken(let s), .parenthetical(let s): s
        }
    }
}

public struct Block: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: BlockKind
    public var characterID: UUID?
    public var segments: [Segment]
    /// 0...1 — how sure the analyser is about this block. Low values are flagged for review.
    public var confidence: Double
    /// The printed page this block starts, when it's the first block on a new page of the original
    /// script ("12", "iv"). Nil for every other block, and for scripts imported without page breaks.
    public var page: String?

    public init(id: UUID = UUID(), kind: BlockKind, characterID: UUID? = nil, segments: [Segment], confidence: Double = 1, page: String? = nil) {
        self.id = id
        self.kind = kind
        self.characterID = characterID
        self.segments = segments
        self.confidence = confidence
        self.page = page
    }

    public init(kind: BlockKind, text: String, characterID: UUID? = nil, confidence: Double = 1) {
        self.init(kind: kind, characterID: characterID, segments: [.spoken(text)], confidence: confidence)
    }

    /// Everything, including parentheticals, as displayed.
    public var plainText: String {
        segments.map { seg in
            if case .parenthetical(let p) = seg { return "(\(p))" }
            return seg.text
        }.joined(separator: " ")
    }

    /// Only the words an actor actually says.
    public var spokenText: String {
        segments.compactMap { if case .spoken(let s) = $0 { s } else { nil } }.joined(separator: " ")
    }

    public var parentheticals: [String] {
        segments.compactMap { if case .parenthetical(let p) = $0 { p } else { nil } }
    }
}

// MARK: - Role

public enum Gender: String, Codable, CaseIterable, Sendable {
    case female, male, unknown
}

public enum AgeGroup: String, Codable, CaseIterable, Sendable {
    case child, teen, adult, elder, unknown

    public var label: String { rawValue.capitalized }
}

public struct Role: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var aliases: [String]
    public var colorIndex: Int
    public var gender: Gender
    public var age: AgeGroup
    /// Free-form description used to direct AI voices ("anxious 8-year-old").
    public var descriptor: String
    public var voice: VoiceSelection?
    /// For combined cues like "KID & PARENT".
    public var groupMemberIDs: [UUID]
    /// For "ALL", "EVERYONE", "CHORUS" — spoken by whoever is rehearsing.
    public var isChorus: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        colorIndex: Int = 0,
        gender: Gender = .unknown,
        age: AgeGroup = .unknown,
        descriptor: String = ""
    ) {
        self.id = id
        self.name = name
        self.aliases = []
        self.colorIndex = colorIndex
        self.gender = gender
        self.age = age
        self.descriptor = descriptor
        self.voice = nil
        self.groupMemberIDs = []
        self.isChorus = false
    }

    /// One person, rather than a chorus ("ALL") or group ("KID & PARENT") cue: someone who can
    /// be played, cast a voice of their own, and profiled.
    public var isIndividual: Bool { !isChorus && groupMemberIDs.isEmpty }

    public var initials: String {
        let words = name.split(whereSeparator: { !$0.isLetter })
        if words.count >= 2 { return String(words[0].prefix(1) + words[1].prefix(1)).uppercased() }
        return String(name.prefix(1)).uppercased()
    }
}

// MARK: - Voice

/// A provider-agnostic reference to a voice plus performance tweaks.
public struct VoiceSelection: Codable, Hashable, Sendable {
    public var providerID: String
    public var voiceID: String
    public var displayName: String
    /// Provider model, when the provider has several (e.g. "openai/gpt-4o-mini-tts").
    public var model: String?
    /// 0.5...2.0 (Apple voices only).
    public var pitch: Double

    public init(providerID: String, voiceID: String, displayName: String, model: String? = nil, pitch: Double = 1) {
        self.providerID = providerID
        self.voiceID = voiceID
        self.displayName = displayName
        self.model = model
        self.pitch = pitch
    }
}


// MARK: - Tolerant decoding

// Scripts travel between castmates' Macs, which may run different versions of the app. Missing
// fields get sensible defaults and unknown values fall back, so a file from a newer (or older)
// version never silently disappears from the library.

extension Script {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        characters = try c.decodeIfPresent([Role].self, forKey: .characters) ?? []
        blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) ?? []
        myCharacterIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .myCharacterIDs) ?? []
        narrator = try? c.decodeIfPresent(VoiceSelection.self, forKey: .narrator)
        narratorNote = try c.decodeIfPresent(String.self, forKey: .narratorNote) ?? ""
        sourceText = try c.decodeIfPresent(String.self, forKey: .sourceText) ?? ""
        bookmarks = (try? c.decodeIfPresent([Bookmark].self, forKey: .bookmarks)) ?? []
        savedAt = try? c.decodeIfPresent(Date.self, forKey: .savedAt)
    }
}

extension Block {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(BlockKind.self, forKey: .kind) ?? .direction
        characterID = try c.decodeIfPresent(UUID.self, forKey: .characterID)
        segments = try c.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 1
        page = try? c.decodeIfPresent(String.self, forKey: .page)
    }
}

extension Role {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "?"
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        gender = try c.decodeIfPresent(Gender.self, forKey: .gender) ?? .unknown
        age = try c.decodeIfPresent(AgeGroup.self, forKey: .age) ?? .unknown
        descriptor = try c.decodeIfPresent(String.self, forKey: .descriptor) ?? ""
        voice = try? c.decodeIfPresent(VoiceSelection.self, forKey: .voice)
        groupMemberIDs = try c.decodeIfPresent([UUID].self, forKey: .groupMemberIDs) ?? []
        isChorus = try c.decodeIfPresent(Bool.self, forKey: .isChorus) ?? false
    }
}

extension VoiceSelection {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try c.decode(String.self, forKey: .providerID)
        voiceID = try c.decodeIfPresent(String.self, forKey: .voiceID) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? voiceID
        model = try c.decodeIfPresent(String.self, forKey: .model)
        pitch = try c.decodeIfPresent(Double.self, forKey: .pitch) ?? 1
    }
}

extension BlockKind {
    public init(from decoder: Decoder) throws {
        self = BlockKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .direction
    }
}

extension Gender {
    public init(from decoder: Decoder) throws {
        self = Gender(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

extension AgeGroup {
    public init(from decoder: Decoder) throws {
        self = AgeGroup(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}
