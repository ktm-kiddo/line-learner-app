import Foundation

/// The result of analysing raw script text.
public struct ParseResult: Sendable {
    public var title: String?
    public var author: String?
    public var characters: [Role]
    public var blocks: [Block]
    public var format: ScriptFormat
    /// Length-weighted mean of block confidences.
    public var confidence: Double
    /// The parser's reading of each normalised source line (0-based), used to brief an LLM.
    public var lineGuesses: [Int: LineGuess] = [:]

    public var uncertainBlockCount: Int { blocks.filter { $0.confidence < ScriptParser.reviewThreshold }.count }
}

public enum ScriptFormat: String, Sendable, Codable {
    case screenplay = "Screenplay"
    case stagePlay = "Stage play"
    case fountain = "Fountain"
    case unknown = "Unstructured"
}

/// Fast, deterministic, offline script analyser.
///
/// Recognises three families of layout:
/// - **Screenplay** — a CHARACTER cue alone on a line, dialogue beneath, `(parentheticals)`.
/// - **Stage play** — `HAMLET: To be…`, `HAMLET. To be…`, `MOM (sighing): Fine.`, `HAMLET — To be…`,
///   and the cue styles of printed and scanned editions, which are told from ordinary sentences
///   by how often a name opens a line across the whole script: `Hamlet To be…` (acting
///   editions), `Hamlet. To be…`, and `Hamlet` alone on a line above the speech.
/// - **Fountain** — including forced elements (`@Name`, `.HEADING`, `!action`, `> TRANSITION`).
///
/// Every block gets a confidence score so the UI (or an LLM pass) can focus on the doubtful parts.
public struct ScriptParser: Sendable {
    public static let reviewThreshold = 0.7

    public init() {}

    /// - Parameters:
    ///   - isFragment: the text is a slice of a larger script (no title page or cast list
    ///     detection, so no line is ever consumed as metadata).
    ///   - knownCharacters: speakers already established elsewhere; their cues are trusted.
    ///   - format: the layout of the surrounding script, when known.
    public func parse(_ raw: String, isFragment: Bool = false, knownCharacters: [String] = [], format knownFormat: ScriptFormat? = nil) -> ParseResult {
        var (lines, pageStarts) = Self.normalizeWithPages(raw)
        let original = lines
        var titlePage = isFragment ? TitlePage() : Self.consumeTitlePage(&lines)
        let castHints = isFragment ? [:] : Self.consumeCastList(&lines)
        // Names in the cast list are known speakers, so someone with a single line isn't flagged as unsure.
        let stats = Self.CueStats(lines: lines, known: Set(knownCharacters.map(CharacterKey.make)).union(castHints.keys.filter { !$0.isEmpty }))
        let format = knownFormat.flatMap { $0 == .unknown ? nil : $0 } ?? stats.format(fountainHint: titlePage.isFountain)

        var builder = Builder(format: format, wrapWidth: Self.wrapWidth(lines), cueStats: stats, pageStarts: pageStarts)
        for i in lines.indices {
            let next = lines[(i + 1)...].first { !$0.isEmpty }
            let nextIsAdjacent = i + 1 < lines.count && !lines[i + 1].isEmpty
            builder.consume(lines[i], at: i, nextNonEmpty: next, nextIsAdjacent: nextIsAdjacent)
        }
        builder.flush()
        // Title page and cast list lines were blanked: tell an AI pass to leave them alone too.
        for i in original.indices where !original[i].isEmpty && lines[i].isEmpty {
            builder.guesses[i] = LineGuess(code: .ignore)
        }

        // Title fallback: a lone first line that looks like a title (not a bracketed direction).
        let firstLine = lines.first { !$0.isEmpty } ?? ""
        if !isFragment, titlePage.title == nil, let first = builder.blocks.first, first.kind == .direction,
           first.plainText.count <= 60, !first.plainText.contains("."), LineRules.wrappedDirection(firstLine) == nil {
            titlePage.title = first.plainText.capitalized
            builder.blocks.removeFirst()
            // The page it started goes to the block that now opens the script.
            if let page = first.page, !builder.blocks.isEmpty, builder.blocks[0].page == nil { builder.blocks[0].page = page }
            if let titleLine = lines.firstIndex(where: { !$0.isEmpty }) { builder.guesses[titleLine] = LineGuess(code: .ignore) }
        }

        var characters = builder.finalizeCharacters()
        CharacterProfiler.profile(&characters, blocks: builder.blocks, castHints: castHints)

        return ParseResult(
            title: titlePage.title,
            author: titlePage.author,
            characters: characters,
            blocks: builder.blocks,
            format: format,
            confidence: Self.weightedConfidence(builder.blocks),
            lineGuesses: builder.guesses
        )
    }

    // MARK: - Shared by the rules and the AI assembly

    /// Length-weighted mean of block confidences (0 with no blocks).
    static func weightedConfidence(_ blocks: [Block]) -> Double {
        let weight = { (b: Block) in Double(max(1, b.plainText.count)) }
        let total = blocks.reduce(0.0) { $0 + weight($1) }
        return total > 0 ? blocks.reduce(0.0) { $0 + $1.confidence * weight($1) } / total : 0
    }

    /// Chorus cues ("ALL") and group cues ("KID & PARENT") whose members are all in `ids`.
    static func resolveEnsembles(_ characters: inout [Role], ids: [String: UUID]) {
        for i in characters.indices {
            let key = CharacterKey.make(characters[i].name)
            characters[i].isChorus = CharacterKey.chorusNames.contains(key)
            if characters[i].isChorus { continue }
            let parts = CharacterKey.groupParts(key)
            if parts.count >= 2 {
                let members = parts.compactMap { ids[$0] }
                if members.count == parts.count { characters[i].groupMemberIDs = members }
            }
        }
    }

    /// Leads (the most lines) get the most distinct colours.
    static func colourByProminence(_ characters: inout [Role], blocks: [Block]) {
        let lineCounts = Dictionary(grouping: blocks.compactMap(\.characterID), by: { $0 }).mapValues(\.count)
        let ranked = characters.sorted { (lineCounts[$0.id] ?? 0) > (lineCounts[$1.id] ?? 0) }
        for (rank, c) in ranked.enumerated() {
            if let i = characters.firstIndex(where: { $0.id == c.id }) { characters[i].colorIndex = rank }
        }
    }

    // MARK: - Normalisation

    static func normalize(_ raw: String) -> [String] { normalizeWithPages(raw).lines }

    /// The script's lines, with page markers ("=== Page 12 ===") taken out, and where each page
    /// starts: the index of its first non-empty line, and the page's label.
    static func normalizeWithPages(_ raw: String) -> (lines: [String], pages: [Int: String]) {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\t", with: "    ")
        // Word's soft line breaks, paragraph separators, vertical tabs and page breaks are line breaks.
        for separator in ["\u{2028}", "\u{2029}", "\u{000B}", "\u{000C}", "\u{0085}"] {
            text = text.replacingOccurrences(of: separator, with: "\n")
        }
        // Fountain boneyard /* … */ and notes [[ … ]] are never performed.
        text = removeDelimited(text, open: "/*", close: "*/")
        text = removeDelimited(text, open: "[[", close: "]]")
        // Page markers come out first, taking one of the blank lines around them, so the text reads
        // exactly as it would without them (a speech that runs over a page still joins up).
        var lines: [String] = []
        var markerBefore: [Int: String] = [:]
        var lastPage: Int?
        var dropBlank = false
        for raw in text.components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if let label = PageMarker.label(t, after: &lastPage) {
                markerBefore[lines.count] = label
                dropBlank = lines.last?.isEmpty ?? true
                continue
            }
            if dropBlank, t.isEmpty { dropBlank = false; continue }
            dropBlank = false
            lines.append(t)
        }
        let heads = runningHeads(lines)
        var out: [String] = []
        var pages: [Int: String] = [:]
        var pendingPage: String?
        out.reserveCapacity(lines.count)
        for (i, t) in lines.enumerated() {
            if let label = markerBefore[i] { pendingPage = label }
            if heads.contains(i) { continue }
            // A bare number or "More" straight under a cue is the line itself ("KID / 42"), not a page number.
            if isPageJunk(t), !(i > 0 && !lines[i - 1].isEmpty && LineRules.screenplayCue(lines[i - 1]) != nil) { continue }
            if let label = pendingPage, !t.isEmpty { pages[out.count] = label; pendingPage = nil }
            out.append(t)
        }
        return (out, pages)
    }

    /// Removes every `open … close` span in one linear pass (an unclosed opener keeps the rest).
    static func removeDelimited(_ text: String, open: String, close: String) -> String {
        guard text.contains(open) else { return text }
        var out = ""
        var rest = text[...]
        while let start = rest.range(of: open) {
            guard let end = rest[start.upperBound...].range(of: close) else { break }
            out += rest[..<start.lowerBound]
            rest = rest[end.upperBound...]
        }
        out += rest
        return out
    }

    /// Running heads of printed editions ("2 Joking Apart", "Act I Scene 1 3"): the play's title
    /// or the current scene beside a page number, at the top of each page. Where the page turned
    /// mid-sentence, the blank lines around the head go too, so the sentence stays in one piece.
    static func runningHeads(_ lines: [String]) -> Set<Int> {
        struct Head { var index: Int; var text: String; var number: Substring }
        func isBlank(_ i: Int) -> Bool { i < 0 || i >= lines.count || lines[i].isEmpty }
        var found: Set<Int> = []
        var candidates: [Head] = []
        for (i, t) in lines.enumerated() where t.count >= 3 && t.count <= 48 {
            guard let first = t.first, let last = t.last, first.isNumber || last.isNumber, !t.contains("(") else { continue }
            let head: Head
            if let m = t.wholeMatch(of: ParserPatterns.headTrailingNumber) {
                head = Head(index: i, text: String(m.1), number: m.2)
            } else if let m = t.wholeMatch(of: ParserPatterns.headLeadingNumber) {
                head = Head(index: i, text: String(m.2), number: m.1)
            } else { continue }
            let words = head.text.split(separator: " ")
            guard words.count <= 6 else { continue }
            // "Act I Scene 1 3" is a heading plus a page number; "SCENE 3" is just a heading.
            if LineRules.sceneHeading(head.text) != nil, let lastWord = words.last?.lowercased(), lastWord != "act", lastWord != "scene" {
                found.insert(i)
            } else if LineRules.sceneHeading(t) == nil, i == 0 || !(LineRules.screenplayCue(lines[i - 1]) != nil) {
                candidates.append(head)
            }
        }
        let smallWords: Set<Substring> = ["of", "the", "and", "a", "an", "in", "to", "for", "on", "at"]
        for (_, group) in Dictionary(grouping: candidates, by: { $0.text.lowercased() }) {
            let recurs = Set(group.map(\.number)).count >= 2
            for head in group {
                let words = head.text.split(separator: " ")
                let titled = words.count >= 2 && words.allSatisfy { smallWords.contains($0) || $0.first?.isUppercase == true }
                // Again and again with a different number: or once, straight after a page break.
                if recurs ? (isBlank(head.index - 1) || isBlank(head.index + 1)) : (titled && isBlank(head.index - 1) && !isBlank(head.index + 1)) {
                    found.insert(head.index)
                }
            }
        }
        for i in found {
            guard let before = lines[..<i].lastIndex(where: { !$0.isEmpty }), !found.contains(before),
                  let end = lines[before].last, !".!?:;\"”)…]".contains(end) else { continue }
            found.formUnion((before + 1)..<i)
            var after = i + 1
            while after < lines.count, lines[after].isEmpty { found.insert(after); after += 1 }
        }
        return found
    }

    /// Page numbers, "(MORE)", "(CONTINUED)", headers left behind by PDF extraction.
    static func isPageJunk(_ t: String) -> Bool {
        // Page furniture is short; skip the pattern matching for everything else (most lines).
        guard !t.isEmpty, t.count <= 24 else { return false }
        if t.wholeMatch(of: ParserPatterns.pageNumber) != nil { return true }
        // "(MORE)", "(CONTINUED)", "CONT'D" — bracketed or shouted; a plain "More" can be dialogue.
        if t.wholeMatch(of: ParserPatterns.bracketedMore) != nil { return true }
        if t == t.uppercased(), t.wholeMatch(of: ParserPatterns.shoutedMore) != nil { return true }
        if t.wholeMatch(of: ParserPatterns.continuedPage) != nil { return true }
        return false
    }

    /// Typical maximum line width; used to tell hard-wrapped lines from real paragraph breaks.
    static func wrapWidth(_ lines: [String]) -> Int {
        let lengths = lines.map(\.count).filter { $0 > 0 }.sorted()
        guard !lengths.isEmpty else { return 80 }
        return max(30, lengths[Int(Double(lengths.count - 1) * 0.9)])
    }

    // MARK: - Title page

    struct TitlePage {
        var title: String?
        var author: String?
        var isFountain = false
    }

    static func consumeTitlePage(_ lines: inout [String]) -> TitlePage {
        var page = TitlePage()
        guard let firstIndex = lines.firstIndex(where: { !$0.isEmpty }) else { return page }

        // Fountain key: value title page.
        if lines[firstIndex].firstMatch(of: ParserPatterns.titlePageKey) != nil {
            page.isFountain = true
            var i = firstIndex
            var currentKey = ""
            while i < lines.count, !lines[i].isEmpty {
                if let m = lines[i].firstMatch(of: ParserPatterns.keyValue) {
                    currentKey = m.1.lowercased()
                    let value = String(m.2).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { page.assign(currentKey, value) }
                } else {
                    page.assign(currentKey, lines[i])
                }
                i += 1
            }
            blank(&lines, firstIndex..<i)
            return page
        }

        // "THE BOX" / "by Jane Doe"
        let rest = lines[(firstIndex + 1)...].prefix(4)
        // A byline is short and unpunctuated: "by Jane Doe", not "By the way, dinner's ready."
        func isByline(_ line: String) -> Bool {
            let l = line.lowercased()
            guard l == "by" || l.hasPrefix("by ") else { return false }
            return line.split(separator: " ").count <= 7 && !line.contains(",") && !line.contains("?") && !line.contains("!") && !line.hasSuffix(".")
        }
        let titleLine = lines[firstIndex]
        if let byIndex = rest.firstIndex(where: isByline),
           titleLine.count <= 70, !titleLine.contains(":"), LineRules.sceneHeading(titleLine) == nil, LineRules.wrappedDirection(titleLine) == nil {
            page.title = lines[firstIndex].capitalizedIfShouting
            var author = String(lines[byIndex].dropFirst(2)).trimmingCharacters(in: .whitespaces)
            var end = byIndex + 1
            if author.isEmpty, end < lines.count { author = lines[end]; end += 1 }
            page.author = author
            blank(&lines, firstIndex..<end)
        }
        return page
    }

    // MARK: - Cast list ("CHARACTERS:", "Cast of Characters", "Dramatis Personae")

    static func consumeCastList(_ lines: inout [String]) -> [String: String] {
        let searchLimit = max(20, lines.count / 6)
        guard let header = lines.prefix(searchLimit).firstIndex(where: {
            $0.wholeMatch(of: ParserPatterns.castListHeader) != nil
        }) else { return [:] }

        var hints: [String: String] = [:]
        var i = header + 1
        var blanks = 0
        while i < lines.count, hints.count < 60 {
            let line = lines[i]
            if line.isEmpty {
                blanks += 1
                if blanks >= 2 && !hints.isEmpty { break }
                i += 1
                continue
            }
            if LineRules.sceneHeading(line) != nil || LineRules.isTransition(line) { break }
            // The play has started: a bracketed direction, or someone talking ("WENDY: Who's there?").
            if LineRules.wrappedDirection(line) != nil || line.contains("?") || line.contains("!") { break }
            if blanks > 0, !hints.isEmpty, let cue = LineRules.colonCue(line) ?? LineRules.dotCue(line), StageBusiness.speechScore(cue.text) > 0 { break }
            blanks = 0
            if let m = line.wholeMatch(of: ParserPatterns.castListEntry) {
                hints[CharacterKey.make(String(m.1))] = String(m.2).trimmingCharacters(in: CharacterSet(charactersIn: " )"))
            } else if line.count <= 30, line.split(separator: " ").count <= 4 {
                hints[CharacterKey.make(line)] = ""
            } else {
                break
            }
            i += 1
        }
        guard !hints.isEmpty else { return [:] }
        blank(&lines, header..<i)
        return hints
    }

    /// Metadata lines are blanked (not removed) so line numbers stay stable for AI labelling.
    private static func blank(_ lines: inout [String], _ range: Range<Int>) {
        for i in range where i < lines.count { lines[i] = "" }
    }

    // MARK: - Document-wide cue statistics

    struct CueStats {
        var colonCounts: [String: Int] = [:]
        var dotCounts: [String: Int] = [:]
        var screenplayCounts: [String: Int] = [:]
        var dashCounts: [String: Int] = [:]
        var forcedCount = 0
        var known: Set<String> = []

        /// Cue styles with nothing to mark them but habit: a name that opens line after line.
        /// They are only read when one of them is how most of the script's speeches begin.
        enum Style { case standard, bare, titleDot, alone }
        private(set) var style = Style.standard

        /// What follows a name at the start of a line, across the script.
        struct Tally {
            var display: String
            var count = 0
            /// Times a direction followed the name: "Anthea (off) Coming."
            var notes = 0
            /// Times "I" followed, as it would after "Oh" or "And" too.
            var firstPerson = 0
            var shouted = 0
            var followers: Set<String> = []
        }
        private var bare: [String: Tally] = [:]
        /// Names sure to be speakers in a bare-cue script, and names that only probably are.
        private(set) var strongBare: Set<String> = []
        private(set) var weakBare: Set<String> = []
        private var titleDotCounts: [String: Int] = [:]
        private var aloneCounts: [String: Int] = [:]
        private var titleDotNames: Set<String> = []
        private var aloneNames: Set<String> = []
        /// Words the script also writes in lowercase: a character's name hardly ever is.
        private var lowerWords: [String: Int] = [:]

        init(lines: [String], known: Set<String> = []) {
            self.known = known
            for (i, line) in lines.enumerated() where !line.isEmpty {
                if line.hasPrefix("@") || line.hasPrefix("!") || line.hasPrefix(">") || (line.hasPrefix(".") && !line.hasPrefix("..")) { forcedCount += 1 }
                if let cue = LineRules.colonCue(line) { colonCounts[CharacterKey.make(cue.name), default: 0] += 1 }
                if let cue = LineRules.dotCue(line) { dotCounts[CharacterKey.make(cue.name), default: 0] += 1 }
                if let cue = LineRules.dashCue(line) { dashCounts[CharacterKey.make(cue.name), default: 0] += 1 }
                let nextAdjacent = i + 1 < lines.count && !lines[i + 1].isEmpty
                if nextAdjacent, let cue = LineRules.screenplayCue(line) { screenplayCounts[CharacterKey.make(cue.name), default: 0] += 1 }

                for word in line.split(whereSeparator: { !$0.isLetter }) where word.first?.isLowercase == true {
                    lowerWords[word.uppercased(), default: 0] += 1
                }
                for lead in LineRules.bareLeads(line) {
                    var tally = bare[CharacterKey.make(lead.name)] ?? Tally(display: lead.name)
                    tally.count += 1
                    if lead.note != nil { tally.notes += 1 }
                    if lead.name == lead.name.uppercased() { tally.shouted += 1 }
                    let follower = lead.text.prefix { $0 != " " }.uppercased().filter(\.isLetter)
                    if ["I", "IM", "ILL", "IVE", "ID"].contains(follower) { tally.firstPerson += 1 }
                    tally.followers.insert(follower)
                    bare[CharacterKey.make(lead.name)] = tally
                }
                if let cue = LineRules.titleDotCue(line) { titleDotCounts[CharacterKey.make(cue.name), default: 0] += 1 }
                if nextAdjacent, let cue = LineRules.aloneCue(line) { aloneCounts[CharacterKey.make(cue.name), default: 0] += 1 }
            }
            settleNames()
        }

        /// Could these words be someone's name, going by the rest of the script?
        private func isNameLike(_ key: String) -> Bool {
            let words = key.split(separator: " ").map(String.init)
            guard let first = words.first, let last = words.last, LineRules.isPlausibleName(key) else { return false }
            if LineRules.sentenceOpeners.contains(last) || LineRules.honorifics.contains(last) { return false }
            return words.count == 1 || !LineRules.sentenceOpeners.contains(first)
        }

        private func lowercaseUses(_ key: String) -> Int {
            key.split(separator: " ").map { lowerWords[String($0)] ?? 0 }.min() ?? 0
        }

        private mutating func settleNames() {
            for (key, tally) in bare where isNameLike(key) {
                let lower = lowercaseUses(key)
                let varied = tally.count - tally.firstPerson >= 3 && tally.followers.count >= 3 && lower * 2 <= tally.count
                if known.contains(key) || tally.notes >= 2 || (tally.shouted >= 2 && tally.shouted == tally.count) || varied {
                    strongBare.insert(key)
                } else if tally.count >= 2, lower == 0, tally.followers.count >= 2 || tally.notes >= 1 {
                    weakBare.insert(key)
                }
            }
            // "Richard Oh" before a capital is Richard saying "Oh…", not someone called Richard Oh.
            for key in strongBare.union(weakBare) {
                guard let cut = key.lastIndex(of: " ") else { continue }
                let shorter = String(key[..<cut])
                if strongBare.contains(shorter) || weakBare.contains(shorter), (bare[key]?.count ?? 0) * 2 < (bare[shorter]?.count ?? 0) {
                    strongBare.remove(key)
                    weakBare.remove(key)
                }
            }
            titleDotNames = Set(titleDotCounts.filter { $0.value >= 3 && isNameLike($0.key) && lowercaseUses($0.key) == 0 }.keys)
            aloneNames = Set(aloneCounts.filter { $0.value >= 3 && isNameLike($0.key) && lowercaseUses($0.key) == 0 }.keys)

            let bareNames = strongBare.union(weakBare)
            let scores: [(Style, Int)] = [
                (.bare, strongBare.isEmpty && weakBare.count < 2 ? 0 : bareNames.reduce(0) { $0 + (bare[$1]?.count ?? 0) }),
                (.titleDot, titleDotNames.count < 2 ? 0 : titleDotNames.reduce(0) { $0 + (titleDotCounts[$1] ?? 0) }),
                (.alone, aloneNames.count < 2 ? 0 : aloneNames.reduce(0) { $0 + (aloneCounts[$1] ?? 0) }),
            ]
            if let best = scores.max(by: { $0.1 < $1.1 }), best.1 >= 3, best.1 > markedScore, best.1 > screenplayScore {
                style = best.0
            }
        }

        private func score(_ counts: [String: Int]) -> Int {
            counts.values.filter { $0 >= 2 }.reduce(0, +)
        }

        /// Speeches opened by a punctuated cue: "NAME:", "NAME.", "NAME —".
        private var markedScore: Int { score(colonCounts) + score(dotCounts) + score(dashCounts) }

        private var screenplayScore: Int {
            // Weak signal for short scripts: several distinct CAPS cues, each directly followed by
            // text. (Not applied to "Name:" layouts, where "Note:" / "Setting:" would false-positive.)
            let weakScreenplay = screenplayCounts.count >= 2 ? screenplayCounts.values.reduce(0, +) : 0
            return max(score(screenplayCounts), markedScore == 0 ? weakScreenplay : 0)
        }

        /// "Richard Have you brought the matches?", when Richard is a speaker in a bare-cue script.
        func bareCue(_ line: String) -> (cue: LineRules.Cue, confidence: Double)? {
            let leads = LineRules.bareLeads(line)
            for lead in leads.reversed() {
                let key = CharacterKey.make(lead.name)
                if strongBare.contains(key) { return (lead, 0.9) }
                if weakBare.contains(key) { return (lead, 0.65) }
            }
            // A scanning slip in a name: "Anthes (off) Coming." is Anthea.
            guard var lead = leads.first, !lead.name.contains(" ") else { return nil }
            let key = CharacterKey.make(lead.name)
            guard key.count >= 5, (bare[key]?.count ?? 0) <= 1, lowerWords[key] == nil,
                  let name = strongBare.sorted().first(where: { LineRules.isOneEditApart($0, key) }) else { return nil }
            lead.name = bare[name]?.display ?? name
            return (lead, 0.6)
        }

        /// Scans run speeches together ("…Ahhh... Richard All right back there?"): splits a line
        /// where a sentence ends and a speaker's cue follows, or a cue with its direction does.
        func splitMergedCues(_ line: String) -> [String] {
            var pieces: [String] = []
            var start = line.startIndex
            var depth = 0
            var previous: Character = " "
            var i = line.startIndex
            while i < line.endIndex {
                let c = line[i]
                if c == "(" { depth += 1 } else if c == ")" { depth = max(0, depth - 1) }
                let next = line.index(after: i)
                if c == " ", depth == 0, i > start, next < line.endIndex, line[next].isUppercase {
                    let rest = String(line[next...])
                    if let found = bareCue(rest), found.confidence >= 0.9 || found.cue.note != nil,
                       ".?!…-".contains(previous) || (found.cue.note != nil && previous != ",") {
                        pieces.append(String(line[start..<i]))
                        start = next
                    }
                }
                previous = c
                i = next
            }
            pieces.append(String(line[start...]))
            return pieces
        }

        /// "RICHARD — Have you…", for a name that opens its speeches this way more than once.
        func dashCue(_ line: String) -> LineRules.Cue? {
            guard let cue = LineRules.dashCue(line), (dashCounts[CharacterKey.make(cue.name)] ?? 0) >= 2 else { return nil }
            return cue
        }

        /// "Richard. Have you…", in a script whose speeches open this way.
        func titleDotCue(_ line: String) -> LineRules.Cue? {
            guard style == .titleDot, let cue = LineRules.titleDotCue(line), titleDotNames.contains(CharacterKey.make(cue.name)) else { return nil }
            return cue
        }

        /// "Richard" on a line of its own above the speech, in a script laid out this way.
        func aloneCue(_ line: String) -> LineRules.Cue? {
            guard style == .alone, let cue = LineRules.aloneCue(line), aloneNames.contains(CharacterKey.make(cue.name)) else { return nil }
            return cue
        }

        func format(fountainHint: Bool) -> ScriptFormat {
            if style != .standard { return .stagePlay }
            let colon = markedScore
            let screenplay = screenplayScore
            if colon == 0 && screenplay == 0 { return fountainHint ? .fountain : .unknown }
            if screenplay >= colon { return fountainHint || forcedCount > 2 ? .fountain : .screenplay }
            return .stagePlay
        }

        /// How often this name appears as a speaker, across any cue style.
        /// Ensemble cues ("ALL", "KID & PARENT" where both speak elsewhere) count as well established,
        /// as do groups where at least half speak elsewhere ("MARY, JOHN & SUE", Sue never alone).
        func frequency(of key: String) -> Int {
            var direct = (colonCounts[key] ?? 0) + (dotCounts[key] ?? 0) + (dashCounts[key] ?? 0) + (screenplayCounts[key] ?? 0)
            if titleDotNames.contains(key) { direct += titleDotCounts[key] ?? 0 }
            if aloneNames.contains(key) { direct += aloneCounts[key] ?? 0 }
            if direct >= 2 { return direct }
            if known.contains(key) || CharacterKey.chorusNames.contains(key) { return max(direct, 2) }
            let parts = CharacterKey.groupParts(key)
            if parts.count >= 2, parts.allSatisfy(CharacterKey.looksLikeName) {
                let established = parts.filter { frequency(of: $0) >= 2 }.count
                if established * 2 >= parts.count { return max(direct, 2) }
            }
            return direct
        }
    }

    // MARK: - Block builder

    struct Builder {
        let format: ScriptFormat
        let wrapWidth: Int
        let cueStats: CueStats

        var blocks: [Block] = []
        var characterOrder: [String] = []
        var displayNames: [String: String] = [:]
        var ids: [String: UUID] = [:]

        /// Per-line reading, for briefing an LLM.
        var guesses: [Int: LineGuess] = [:]
        /// Line index → the page that starts there; the next block to open is marked with it.
        let pageStarts: [Int: String]
        private var pendingPage: String?

        private var open: OpenBlock?
        private var previousLine = ""
        private var lineIndex = 0
        /// The most recent speaker in this scene: uncued speech after "Pause." belongs to them.
        private var lastSpeakerKey: String?
        /// A blank line has appeared since the last speech (lowers continuation confidence).
        private var blankSinceSpeech = false
        /// The previous block was pure timing business ("Pause.", "Beat.").
        private var afterPause = false
        private var afterNarration = false
        /// The character a narration line was about ("DAD picks it up."): likely the next to speak.
        private var narrationSubjectKey: String?

        struct OpenBlock {
            var kind: BlockKind
            var characterKey: String?
            var segments: [Segment]
            var confidence: Double
            var page: String?
        }

        init(format: ScriptFormat, wrapWidth: Int, cueStats: CueStats, pageStarts: [Int: String] = [:]) {
            self.format = format
            self.wrapWidth = wrapWidth
            self.cueStats = cueStats
            self.pageStarts = pageStarts
        }

        /// The page that started since the last block opened, if any (each is used once).
        private mutating func takePage() -> String? {
            defer { pendingPage = nil }
            return pendingPage
        }

        private mutating func guess(_ code: LineGuess.Code, _ speakerKey: String? = nil, confidence: Double? = nil) {
            guesses[lineIndex] = LineGuess(code: code, speaker: speakerKey.map { displayNames[$0] ?? $0 },
                                           confidence: confidence ?? open?.confidence ?? 0.9)
        }

        /// Acting-edition layout: "Richard Have you…", with directions as paragraphs of their own.
        private var bare: Bool { cueStats.style == .bare && format == .stagePlay }

        mutating func consume(_ line: String, at index: Int, nextNonEmpty: String?, nextIsAdjacent: Bool) {
            lineIndex = index
            if let page = pageStarts[index] { pendingPage = page }
            let pieces = bare && !line.isEmpty ? cueStats.splitMergedCues(line) : [line]
            for (n, piece) in pieces.enumerated() {
                let last = n == pieces.count - 1
                consumeLine(piece, split: n > 0, nextNonEmpty: last ? nextNonEmpty : pieces[n + 1], nextIsAdjacent: last ? nextIsAdjacent : true)
            }
            previousLine = line
        }

        private mutating func consumeLine(_ line: String, split: Bool, nextNonEmpty: String?, nextIsAdjacent: Bool) {
            defer { previousLine = line }
            if line.isEmpty {
                flush()
                blankSinceSpeech = true
                return
            }

            // Fountain forced elements.
            if line.hasPrefix("!") && !line.hasPrefix("!!") {
                flush(); startDirection(String(line.dropFirst()), confidence: 1); guess(.direction); return
            }
            if line.hasPrefix(">") && line.hasSuffix("<") { // centred text
                flush(); startDirection(String(line.dropFirst().dropLast()).trimmed, confidence: 0.9); guess(.direction); return
            }
            if line.hasPrefix(">") {
                flush(); emit(.transition, text: String(line.dropFirst()).trimmed, confidence: 1); guess(.transition); return
            }
            if line.hasPrefix(".") && !line.hasPrefix("..") && line.count > 1 {
                flush(); emit(.sceneHeading, text: String(line.dropFirst()).trimmed, confidence: 1)
                lastSpeakerKey = nil; guess(.heading); return
            }
            if line.hasPrefix("@") {
                flush(); startDialogue(name: String(line.dropFirst()).trimmed, text: nil, extensionNote: nil, confidence: 1)
                guess(.cue, lastSpeakerKey); return
            }
            if line.hasPrefix("~") { // lyric
                handleUncued(String(line.dropFirst()).trimmed); return
            }

            if let heading = LineRules.sceneHeading(line) {
                flush(); emit(.sceneHeading, text: heading, confidence: 0.95)
                lastSpeakerKey = nil; guess(.heading); return
            }
            if LineRules.isTransition(line) {
                flush(); emit(.transition, text: line, confidence: 0.9); guess(.transition); return
            }

            // Acting editions: "Name text". A speech split off a run-together line is less sure.
            if bare, let found = cueStats.bareCue(line) {
                flush()
                startDialogue(name: found.cue.name, text: found.cue.text, extensionNote: found.cue.note,
                              confidence: split ? min(found.confidence, 0.65) : found.confidence)
                guess(.dialogue, lastSpeakerKey)
                return
            }

            // Stage-play cues: "NAME: text" / "NAME. text" / "NAME — text"
            if format != .screenplay, let cue = LineRules.colonCue(line) ?? LineRules.dotCue(line) ?? cueStats.dashCue(line) ?? cueStats.titleDotCue(line) {
                let key = CharacterKey.make(cue.name)
                let freq = cueStats.frequency(of: key)
                let shouting = cue.name == cue.name.uppercased()
                if freq >= 2 || (shouting && format == .stagePlay) || ids[key] != nil {
                    flush()
                    let confidence = freq >= 2 ? (shouting ? 0.95 : 0.85) : 0.6
                    startDialogue(name: cue.name, text: cue.text, extensionNote: cue.note, confidence: confidence)
                    guess(.dialogue, lastSpeakerKey)
                    return
                }
            }

            // A name on its own line above the speech, in a play laid out that way.
            if nextIsAdjacent, let cue = cueStats.aloneCue(line) {
                flush()
                startDialogue(name: cue.name, text: nil, extensionNote: nil, confidence: 0.85)
                guess(.cue, lastSpeakerKey)
                return
            }

            // Screenplay cue: CAPS line directly followed by text.
            if nextIsAdjacent, let cue = LineRules.screenplayCue(line),
               let next = nextNonEmpty, LineRules.sceneHeading(next) == nil, !LineRules.isTransition(next) {
                let key = CharacterKey.make(cue.name)
                let freq = cueStats.frequency(of: key)
                // Mid-speech (no blank line since it began), a caps line is shouting or a lyric
                // ("TWINKLE TWINKLE LITTLE STAR") unless it's a name that's already speaking.
                let midSpeech = open?.kind == .dialogue && !previousLine.isEmpty
                if (format == .screenplay || format == .fountain || freq >= 2) && (!midSpeech || freq >= 2) {
                    flush()
                    startDialogue(name: cue.name, text: nil, extensionNote: cue.note, confidence: freq >= 2 ? 0.95 : 0.65)
                    guess(.cue, lastSpeakerKey)
                    return
                }
            }

            // Standalone parenthetical / bracketed direction.
            if let inner = LineRules.wrappedDirection(line) {
                if var current = open, current.kind == .dialogue {
                    current.segments.append(.parenthetical(inner))
                    open = current
                    guess(.dialogue, current.characterKey)
                } else {
                    flush()
                    startDirection(inner, confidence: 0.95)
                    afterPause = StageBusiness.isTiming(inner)
                    afterNarration = !afterPause
                    guess(.direction)
                }
                return
            }

            handleUncued(line)
        }

        /// A line with no cue: more of the current speech, a stage direction, or (in stage plays)
        /// the last speaker carrying on after a direction ("OLIVER. Fuck it. / Pause. / Talk?").
        private mutating func handleUncued(_ line: String) {
            let stageLayout = !(format == .screenplay || format == .fountain)
            let timing = StageBusiness.isTiming(line)
            let narration = !timing && StageBusiness.looksLikeNarration(line, knownNames: Set(characterOrder))
            // In an acting edition a direction sits inside a speech, never inside a direction.
            let speechLike = !timing && !narration && (StageBusiness.speechScore(line) > 0 || (bare && LineRules.hasInlineDirection(line)))
            let continues = LineRules.isContinuation(previous: previousLine, next: line, wrapWidth: wrapWidth)
            // There, a line that stops short of the margin ends its paragraph: what follows a
            // speech without a cue is a direction, not more of the speech.
            let endedShort = bare && LineRules.endsShort(previousLine, before: line, wrapWidth: wrapWidth)

            if var current = open {
                switch current.kind {
                case .dialogue:
                    // Screenplay dialogue runs until a blank line. In stage plays, a new line is still
                    // the same speech if it's a hard wrap, or plainly more talking.
                    // Verse and hard-wrapped speech: straight after the speech (no blank line), a line
                    // that isn't timing or narration is more of the same speech ("…to suffer / The
                    // slings and arrows…"), even after a full stop.
                    // A line finishing an unfinished sentence is always the same speech.
                    let adjacent = !previousLine.isEmpty
                    let wraps = continues && adjacent && !(endedShort && (timing || narration))
                    let carriesOn = !timing && !narration && (continues || speechLike || (adjacent && !endedShort))
                    if !stageLayout || current.segments.isEmpty || wraps || carriesOn {
                        // Joined to the line before, so a direction or a word broken across the
                        // line end ("(Extending her hand to someone / behind her)", "Chris- / topher") is read whole.
                        if case .spoken(let before)? = current.segments.last {
                            current.segments.removeLast()
                            current.segments.append(contentsOf: LineRules.segments(LineRules.joinWrapped(before, line)))
                        } else {
                            current.segments.append(contentsOf: LineRules.segments(line))
                        }
                        if stageLayout && !continues && !speechLike { current.confidence = min(current.confidence, 0.8) }
                        open = current
                        guess(.dialogue, current.characterKey)
                        return
                    }
                case .direction:
                    let resumesSpeech = stageLayout && lastSpeakerKey != nil && (afterPause ? !narration : speechLike)
                    let newParagraph = endedShort && (speechLike || line.first?.isUppercase == true)
                    if continues && !timing && !resumesSpeech && !newParagraph {
                        current.segments = [.spoken(LineRules.joinWrapped(current.segments.first?.text ?? "", line))]
                        open = current
                        guess(.direction)
                        return
                    }
                default:
                    break
                }
            }

            flush()
            // After "Pause." almost anything uncued is the same speaker carrying on (unless it's
            // narration); after other directions it needs to actually sound like speech. If the
            // direction was about someone ("DAD picks it up."), they're the likelier speaker.
            let subject = afterNarration ? narrationSubjectKey : nil
            if stageLayout, let speaker = subject ?? lastSpeakerKey, !timing, !narration, afterPause || afterNarration, afterPause || speechLike {
                var confidence = blankSinceSpeech ? 0.65 : (speechLike ? 0.85 : 0.75)
                if subject == nil && afterNarration && lastSpeakerKey != nil { confidence = min(confidence, 0.75) }
                startContinuation(speakerKey: speaker, text: line, confidence: confidence)
                guess(.dialogue, speaker)
                return
            }
            // A short, uncued, un-narrative line mid-scene ("Now.") could be either: flag it.
            let ambiguousShort = stageLayout && lastSpeakerKey != nil && !timing && !narration && line.split(separator: " ").count <= 4
            let confidence: Double = timing ? 0.95 : narration ? 0.9 : format == .unknown ? 0.5
                : (stageLayout && (speechLike || ambiguousShort) ? 0.6 : 0.85)
            startDirection(line, confidence: confidence)
            afterPause = timing
            afterNarration = !timing
            narrationSubjectKey = narration ? StageBusiness.subject(of: line, knownNames: Set(characterOrder)) : nil
            guess(.direction)
        }

        private mutating func startContinuation(speakerKey: String, text: String, confidence: Double) {
            open = OpenBlock(kind: .dialogue, characterKey: speakerKey, segments: LineRules.segments(text), confidence: confidence, page: takePage())
            afterPause = false
            afterNarration = false
            blankSinceSpeech = false
        }

        private mutating func startDirection(_ text: String, confidence: Double) {
            open = OpenBlock(kind: .direction, characterKey: nil, segments: [.spoken(LineRules.stripEmphasis(text))], confidence: confidence, page: takePage())
        }

        private mutating func startDialogue(name rawName: String, text: String?, extensionNote: String?, confidence: Double) {
            let name = CharacterKey.display(rawName)
            let key = CharacterKey.make(name)
            guard !key.isEmpty else { return }
            if ids[key] == nil {
                ids[key] = UUID()
                characterOrder.append(key)
                displayNames[key] = name
            }
            var segments: [Segment] = []
            if let note = extensionNote, !note.isEmpty { segments.append(.parenthetical(note)) }
            if let text { segments.append(contentsOf: LineRules.segments(text)) }
            open = OpenBlock(kind: .dialogue, characterKey: key, segments: segments, confidence: confidence, page: takePage())
            lastSpeakerKey = key
            blankSinceSpeech = false
            afterPause = false
            afterNarration = false
        }

        private mutating func emit(_ kind: BlockKind, text: String, confidence: Double) {
            var block = Block(kind: kind, text: LineRules.stripEmphasis(text), confidence: confidence)
            block.page = takePage()
            blocks.append(block)
        }

        mutating func flush() {
            guard let current = open else { return }
            open = nil
            var kept = false
            // A block that's dropped hands its page on to the next one.
            defer { if !kept, pendingPage == nil { pendingPage = current.page } }
            let segments = LineRules.mergeAdjacentSpoken(current.segments)
            if current.kind == .dialogue {
                // A cue with nothing spoken is almost certainly a misread (e.g. a shouted sound effect).
                guard segments.contains(where: { if case .spoken(let s) = $0 { !s.isEmpty } else { false } }) else {
                    if !segments.isEmpty {
                        blocks.append(Block(kind: .direction, segments: [.spoken(segments.map(\.text).joined(separator: " "))], confidence: 0.5, page: current.page))
                        kept = true
                    }
                    return
                }
            }
            guard !segments.isEmpty else { return }
            kept = true
            blocks.append(Block(
                kind: current.kind,
                characterID: current.characterKey.flatMap { ids[$0] },
                segments: segments,
                confidence: current.confidence,
                page: current.page
            ))
        }

        func finalizeCharacters() -> [Role] {
            // Only names that ended up speaking (a cue whose line was dropped isn't a character),
            // plus anyone an ensemble cue ("KID & PARENT") is made of.
            let speaking = Set(blocks.compactMap(\.characterID))
            var keep = characterOrder.filter { ids[$0].map(speaking.contains) ?? false }
            // Someone who only ever speaks with others ("MARY, JOHN & SUE") is still their own
            // character, so the line is the three of them in unison rather than a new person.
            var ids = ids, order = characterOrder
            for key in keep {
                let parts = CharacterKey.groupParts(key)
                guard parts.count >= 2, !CharacterKey.chorusNames.contains(key), parts.allSatisfy(CharacterKey.looksLikeName) else { continue }
                for part in parts where ids[part] == nil {
                    ids[part] = UUID()
                    order.insert(part, at: order.firstIndex(of: key) ?? order.endIndex)
                }
                for part in parts where !keep.contains(part) { keep.append(part) }
            }
            var characters = order.filter(keep.contains).map { key in
                Role(id: ids[key]!, name: displayNames[key] ?? key)
            }
            ScriptParser.resolveEnsembles(&characters, ids: ids)
            ScriptParser.colourByProminence(&characters, blocks: blocks)
            return characters
        }
    }
}

// MARK: - Line rules

enum LineRules {
    static func sceneHeading(_ line: String) -> String? {
        if line.wholeMatch(of: ParserPatterns.sceneHeadingPrefix) != nil, line.count < 100 { return line }
        // "ACT ONE", "ACT I, SCENE 2", "Scene 3: The Garden", "PROLOGUE"
        if line.wholeMatch(of: ParserPatterns.actOrScene) != nil { return line }
        if line.wholeMatch(of: ParserPatterns.standaloneSection) != nil { return line }
        return nil
    }

    static func isTransition(_ line: String) -> Bool {
        guard line == line.uppercased(), line.count <= 40 else { return false }
        if line.wholeMatch(of: ParserPatterns.cutTo) != nil { return true }
        return line.wholeMatch(of: ParserPatterns.transitionPhrase) != nil
    }

    /// Words that look like cues in caps but never are.
    static let nonCueWords: Set<String> = [
        "THE END", "END", "CURTAIN", "BLACKOUT", "INTERMISSION", "CONTINUED", "MORE", "SETTING",
        "CHARACTERS", "CAST", "TIME", "PLACE", "SCENE", "ACT", "NOTE", "NOTES", "PAUSE", "BEAT", "SILENCE",
        "LATER", "MOMENTS LATER", "CONTINUOUS", "FLASHBACK", "MONTAGE", "TITLE", "SUPER",
        "OK", "OKAY", "YES", "NO", "LIGHTS", "LIGHTS UP", "LIGHTS DOWN", "LIGHTS OUT", "SFX", "FX", "SOUND", "SOUND EFFECT",
        "MUSIC", "AT RISE", "OFFSTAGE", "ENTER", "EXIT", "EXEUNT", "SONG", "LYRICS",
    ]

    struct Cue { var name: String; var note: String?; var text: String }

    /// "HAMLET: To be…", "Mom (sighing): Fine.", "KID & PARENT: Hi!"
    static func colonCue(_ line: String) -> Cue? {
        guard let m = line.wholeMatch(of: ParserPatterns.colonCue) else { return nil }
        let name = String(m.1).trimmed
        guard isPlausibleName(name) else { return nil }
        let text = String(m.3).trimmed
        guard !text.isEmpty || m.2 != nil || name == name.uppercased() else { return nil }
        return Cue(name: name, note: m.2.map(String.init), text: text)
    }

    /// Shakespeare-style "HAMLET. To be…" — capitals only, to avoid swallowing prose. A direction
    /// may sit between the name and the speech: "OLIVER (robotically). Yes…". The dot after it is
    /// required, so screenplay action like "KID (8) stands by the door." stays action.
    static func dotCue(_ line: String) -> Cue? {
        // Honorifics keep their dot: "MRS. SMITH. Hello." is Mrs. Smith speaking.
        guard let m = line.wholeMatch(of: ParserPatterns.dotCue) else { return nil }
        let name = String(m.1).trimmed
        guard isPlausibleName(name), name.count >= 2 else { return nil }
        let note = (m.2 ?? m.3).map { String($0).trimmed }
        return Cue(name: name, note: note, text: String(m.4))
    }

    /// "RICHARD — Have you…", "RICHARD - Have you…": capitals only, like the dot.
    static func dashCue(_ line: String) -> Cue? {
        guard let m = line.wholeMatch(of: ParserPatterns.dashCue) else { return nil }
        let name = String(m.1).trimmed
        guard isPlausibleName(name), name.count >= 2 else { return nil }
        return Cue(name: name, note: m.2.map { String($0).trimmed }, text: String(m.3))
    }

    /// "Richard. Have you…": a name in ordinary capitals. Any sentence can look like this
    /// ("Yes. I do."), so it only counts for names the whole script bears out.
    static func titleDotCue(_ line: String) -> Cue? {
        guard let first = line.first, first.isUppercase, let m = line.wholeMatch(of: ParserPatterns.titleDotCue) else { return nil }
        let name = String(m.1)
        guard name != name.uppercased(), isPlausibleName(name) else { return nil }
        return Cue(name: name, note: m.2.map { String($0).trimmed }, text: String(m.3))
    }

    /// "Richard" or "Mrs Emerson:" on a line of its own, in ordinary capitals.
    static func aloneCue(_ line: String) -> Cue? {
        guard line.count <= 30, line != line.uppercased() else { return nil }
        var name = line
        if name.hasSuffix(":") || name.hasSuffix(".") { name = String(name.dropLast()) }
        let words = name.split(separator: " ")
        guard (1...3).contains(words.count), words.allSatisfy(isNameWord), isPlausibleName(name) else { return nil }
        return Cue(name: words.joined(separator: " "), note: nil, text: "")
    }

    /// Words that open sentences, and so open lines, far more often than any name does.
    static let sentenceOpeners: Set<String> = [
        "OH", "AH", "WELL", "YES", "NO", "AND", "BUT", "SO", "NOW", "THEN", "HELLO", "HI", "HEY", "GOOD", "DEAR", "OKAY", "OK",
        "PLEASE", "THANK", "THANKS", "SORRY", "LOOK", "LISTEN", "COME", "GO", "WHAT", "WHERE", "WHEN", "WHY", "WHO", "HOW",
        "THE", "AN", "THIS", "THAT", "THESE", "THOSE", "IT", "HE", "SHE", "WE", "YOU", "THEY", "MY", "YOUR", "HIS", "HER",
        "OUR", "THEIR", "IF", "OR", "AS", "AT", "IN", "ON", "TO", "FOR", "WITH", "FROM", "NOT", "IS", "ARE", "WAS", "DO", "DID",
        "DOES", "HAVE", "HAS", "CAN", "WILL", "WOULD", "SHOULD", "COULD", "MAY", "LET", "GOD", "LORD", "CHRIST", "JESUS",
        "HEAVENS", "DARLING", "DURING", "AFTER", "BEFORE", "THERE", "HERE", "POOR", "MAYBE", "PERHAPS", "REALLY", "RIGHT",
    ]
    static let honorifics: Set<String> = ["MR", "MRS", "MS", "MISS", "DR", "SIR", "LADY", "LORD", "MADAM", "MADAME", "PROF", "REV", "ST", "SGT", "CAPT"]

    /// A word a name could be made of: capitalised, letters only ("O'Neill", "Anne-Marie", "Mrs.").
    static func isNameWord(_ word: Substring) -> Bool {
        var w = word
        if w.hasSuffix("."), honorifics.contains(w.dropLast().uppercased()) { w = w.dropLast() }
        guard w.count >= 2, let first = w.first, first.isUppercase else { return false }
        for (offset, c) in w.enumerated() {
            if c.isLetter || c == "-" { continue }
            // "O'Neill" and "D'Arcy", but not "Where's" or "You're".
            guard (c == "'" || c == "’"), offset == 1 else { return false }
        }
        return w.last?.isLetter == true
    }

    /// Readings of a line as a bare cue, "Name text" or "Name (direction) text", one for each
    /// length the name could be: "Mrs Emerson Hello" may be Mrs Emerson, or someone called Mrs.
    /// What follows has to start like speech (a capital), so "Richard goes off" is no cue.
    static func bareLeads(_ line: String) -> [Cue] {
        guard let first = line.first, first.isUppercase else { return [] }
        var leads: [Cue] = []
        var words: [Substring] = []
        var rest = line[...]
        while words.count < 3, let space = rest.firstIndex(of: " ") {
            let word = rest[..<space]
            guard isNameWord(word) else { break }
            words.append(word)
            rest = rest[space...].drop { $0 == " " }
            var text = rest
            var note: String?
            if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
                note = String(text[text.index(after: text.startIndex)..<close]).trimmed
                text = text[text.index(after: close)...].drop { $0 == " " }
            }
            guard let start = text.first, start.isUppercase || "\"“'‘…—".contains(start) else { continue }
            let name = words.joined(separator: " ")
            // "TWINKLE TWINKLE LITTLE STAR" is a shout or a song, not Twinkle speaking.
            let opener = text.prefix { $0 != " " }
            if name == name.uppercased(), opener.count > 1, opener == opener.uppercased(), opener.contains(where: \.isLetter) { continue }
            leads.append(Cue(name: name, note: note, text: String(text)))
        }
        return leads
    }

    /// The same name but for one letter changed, dropped or added.
    static func isOneEditApart(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.count <= b.count ? (Array(a), Array(b)) : (Array(b), Array(a))
        guard long.count - short.count <= 1, a != b else { return false }
        var i = 0
        while i < short.count, short[i] == long[i] { i += 1 }
        let skip = long.count - short.count
        return Array(short[(i + 1 - skip)...]) == Array(long[(i + 1)...])
    }

    /// "…in the dark. (Extending her hand)": a direction in round brackets after other words.
    static func hasInlineDirection(_ line: String) -> Bool {
        line.firstMatch(of: ParserPatterns.inlineCapitalDirection) != nil
    }

    /// Did `previous` stop before the margin, with room to spare for the first word of `next`?
    /// Then the line break was the writer's, not the typesetter's.
    static func endsShort(_ previous: String, before next: String, wrapWidth: Int) -> Bool {
        guard !previous.isEmpty else { return false }
        return previous.count + 1 + next.prefix { $0 != " " }.count < Int(Double(wrapWidth) * 0.85)
    }

    /// Joins a hard-wrapped line to the one before, mending a word hyphenated across the break.
    static func joinWrapped(_ previous: String, _ next: String) -> String {
        if previous.hasSuffix("-"), next.first?.isLowercase == true {
            let stem = previous.dropLast()
            if stem.reversed().prefix(while: \.isLetter).count >= 3 { return stem + next }
        }
        return previous.isEmpty ? next : previous + " " + next
    }

    /// A screenplay character cue: "KID", "KID (8)", "PARENT (V.O.)", "MRS. O'NEILL (CONT'D)".
    static func screenplayCue(_ line: String) -> Cue? {
        var base = line
        var notes: [String] = []
        while let m = base.firstMatch(of: ParserPatterns.trailingNote) {
            notes.append(String(m.1))
            base = String(base[..<m.range.lowerBound])
        }
        base = base.trimmed
        if base.hasSuffix("^") { base = String(base.dropLast()).trimmed } // Fountain dual dialogue
        // Needs real capital letters: scripts without case (Chinese, Japanese) equal their own
        // uppercase, which would make every short line a cue.
        guard base.count <= 35, base.contains(where: \.isUppercase), base == base.uppercased(),
              !base.contains("!"), !base.contains("?"), !base.hasSuffix("."), !base.hasSuffix(":"),
              isPlausibleName(base) else { return nil }
        // Keep age/emotion notes; drop technical extensions.
        let meaningful = notes.reversed().filter {
            $0.wholeMatch(of: ParserPatterns.technicalExtension) == nil
        }
        return Cue(name: base, note: meaningful.isEmpty ? nil : meaningful.joined(separator: ", "), text: "")
    }

    static func isPlausibleName(_ name: String) -> Bool {
        let words = name.split(whereSeparator: { $0 == " " })
        guard !words.isEmpty, words.count <= 4 || name.contains("&") || name.uppercased().contains(" AND ") else { return false }
        if nonCueWords.contains(CharacterKey.make(name)) { return false }
        if sceneHeading(name) != nil { return false }
        return true
    }

    /// Is `next` the rest of a hard-wrapped `previous` line (PDF / narrow-column text)?
    /// Only when the sentence clearly didn't end, or it carries on in lowercase after a long line.
    static func isContinuation(previous: String, next: String, wrapWidth: Int) -> Bool {
        guard !previous.isEmpty else { return false }
        let terminal = previous.last.map { ".!?:;\"”)…]".contains($0) } ?? false
        if !terminal { return true }
        if let first = next.first, first.isLowercase, previous.count >= Int(Double(wrapWidth) * 0.6) { return true }
        return false
    }

    /// "(beat)", "[She exits.]" → inner text.
    static func wrappedDirection(_ line: String) -> String? {
        if let m = line.wholeMatch(of: ParserPatterns.parenthesized), !m.1.contains(")") { return String(m.1).trimmed }
        if let m = line.wholeMatch(of: ParserPatterns.bracketed), !m.1.contains("]") { return String(m.1).trimmed }
        if let m = line.wholeMatch(of: ParserPatterns.underscored) { return String(m.1).trimmed } // markdown italics
        return nil
    }

    /// Splits "(without looking up) Just a second [beat] okay" into segments.
    static func segments(_ text: String) -> [Segment] {
        var result: [Segment] = []
        var rest = Substring(text)
        while let m = rest.firstMatch(of: ParserPatterns.inlineDirection) {
            let before = String(rest[..<m.range.lowerBound]).trimmed
            if !before.isEmpty { result.append(.spoken(stripEmphasis(before))) }
            let inner = String(m.1 ?? m.2 ?? "").trimmed
            if !inner.isEmpty { result.append(.parenthetical(inner)) }
            rest = rest[m.range.upperBound...]
        }
        let tail = String(rest).trimmed
        if !tail.isEmpty { result.append(.spoken(stripEmphasis(tail))) }
        return result
    }

    static func mergeAdjacentSpoken(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        for seg in segments {
            if case .spoken(let s) = seg, case .spoken(let prev)? = out.last {
                out[out.count - 1] = .spoken(prev + " " + s)
            } else {
                out.append(seg)
            }
        }
        return out
    }

    static func stripEmphasis(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacing(ParserPatterns.underlineEmphasis) { "\($0.1)\($0.2)" }
    }
}

// MARK: - Role keys

public enum CharacterKey {
    public static let chorusNames: Set<String> = ["ALL", "EVERYONE", "BOTH", "TOGETHER", "CHORUS", "ENSEMBLE", "CROWD", "COMPANY", "OMNES"]

    /// Canonical identity for a name: "Mrs. O’Neill" and "MRS O'NEILL" are the same person.
    public static func make(_ name: String) -> String {
        display(name).uppercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: ".", with: "")
            .split(separator: " ").joined(separator: " ")
    }

    /// Display name with technical extensions stripped.
    public static func display(_ name: String) -> String {
        var s = name.trimmed
        while let m = s.firstMatch(of: ParserPatterns.trailingNote) { s = String(s[..<m.range.lowerBound]) }
        return s.trimmed
    }

    /// The people a group cue names: "KID & PARENT" → ["KID", "PARENT"]; one name → just it.
    public static func groupParts(_ key: String) -> [String] {
        key.split(separator: ParserPatterns.groupSeparator).map { String($0).trimmed }.filter { !$0.isEmpty }
    }

    /// A part of a group cue that reads as one person's name: a few words of letters ("MRS. BROWN").
    public static func looksLikeName(_ part: String) -> Bool {
        let words = part.split(separator: " ")
        return (1...3).contains(words.count) && part.contains(where: \.isLetter)
            && part.allSatisfy { $0.isLetter || $0 == " " || $0 == "." || $0 == "'" || $0 == "-" || $0 == "’" }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var capitalizedIfShouting: String {
        self == uppercased() && contains(where: \.isLetter) ? capitalized : self
    }
}

extension ScriptParser.TitlePage {
    mutating func assign(_ key: String, _ value: String) {
        switch key {
        case "title": title = title.map { $0 + " " + value } ?? value
        case "author", "authors": author = author.map { $0 + ", " + value } ?? value
        default: break
        }
    }
}

/// The parser's reading of one source line, used to brief an LLM ("L13 [S] Pause.").
public struct LineGuess: Sendable, Hashable {
    public enum Code: String, Sendable {
        case heading = "H", direction = "S", cue = "C", dialogue = "D", transition = "T", ignore = "X"
    }
    public var code: Code
    public var speaker: String?
    /// The parser's confidence; unsure lines are shown to the model as "?" so it decides afresh.
    public var confidence: Double

    public init(code: Code, speaker: String? = nil, confidence: Double = 1) {
        self.code = code
        self.speaker = speaker
        self.confidence = confidence
    }

    public var tag: String {
        if confidence < ScriptParser.reviewThreshold { return "?" }
        return speaker.map { "\(code.rawValue) \($0)" } ?? code.rawValue
    }

    public static func == (a: LineGuess, b: LineGuess) -> Bool { a.code == b.code && a.speaker == b.speaker }
    public func hash(into h: inout Hasher) { h.combine(code); h.combine(speaker) }
}

/// Recognising stage business in plays that don't bracket their directions.
public enum StageBusiness {
    /// "Pause.", "A long pause.", "Beat.", "Silence.", "A moment." — timing, not narration.
    public static func isTiming(_ text: String) -> Bool {
        text.trimmed.wholeMatch(of: ParserPatterns.timing) != nil
    }

    /// How long a timing direction should last in playback.
    public static func pauseDuration(_ text: String) -> Double? {
        guard isTiming(text) else { return nil }
        let t = text.lowercased()
        if t.contains("long") { return 2.4 }
        if t.contains("silence") { return 2.0 }
        if t.contains("beat") || t.contains("short") || t.contains("brief") || t.contains("slight") { return 0.9 }
        return 1.4
    }

    static let narrationStarters: Set<String> = ["HE", "SHE", "THEY", "IT", "BOTH", "EVERYONE", "NOBODY", "SOMEONE", "LIGHTS", "SOUND", "MUSIC", "OFFSTAGE"]
    /// Classic stage directions, whatever follows: "Enter ROMEO.", "Exeunt.", "Exit, pursued by a bear."
    static let entranceWords: Set<String> = ["ENTER", "ENTERS", "EXIT", "EXITS", "EXEUNT", "REENTER", "RE-ENTER", "FLOURISH", "ALARUM", "SENNET"]
    static let articles: Set<String> = ["THE", "A", "AN"]
    static let firstSecondPerson: Set<String> = ["I", "IM", "ILL", "IVE", "ID", "ME", "MY", "MINE", "MYSELF", "YOU", "YOUR", "YOURE", "YOURS", "YOUVE", "YOULL", "WE", "US", "OUR", "WERE", "LETS"]

    /// "She stands and goes to the window.", "Oliver looks away." — third-person description.
    public static func looksLikeNarration(_ text: String, knownNames: Set<String>) -> Bool {
        let t = text.trimmed
        let leading = t.split(separator: " ").first.map { $0.uppercased().filter { $0.isLetter || $0 == "-" } } ?? ""
        if entranceWords.contains(leading) { return true }
        guard !t.contains("?"), !t.contains("!") else { return false }
        let words = t.split(separator: " ").map { String($0) }
        guard words.count >= 2 else { return false }
        let first = words[0].uppercased().filter(\.isLetter)
        let secondStartsLower = words[1].first?.isLowercase ?? false
        if speechScore(t) > 0 { return false }
        if narrationStarters.contains(first) && secondStartsLower { return true }
        // "The door opens slowly." — but not short fragments like "The weather."
        if articles.contains(first) && words.count >= 4 && secondStartsLower { return true }
        // A known character's name (any case) followed by a lowercase verb, no comma: "Oliver laughs."
        for name in knownNames {
            let nameWords = name.split(separator: " ").count
            guard words.count > nameWords else { continue }
            let lead = words.prefix(nameWords).joined(separator: " ").uppercased().filter { $0.isLetter || $0 == " " }
            if lead == name, !words[nameWords - 1].hasSuffix(","), words[nameWords].first?.isLowercase == true { return true }
            // "OLIVER and BERNADETTE sit…"
            if lead == name, words[nameWords].lowercased() == "and" { return true }
        }
        return false
    }

    /// The known character a narration line opens with: "DAD picks it up anyway." → DAD.
    public static func subject(of text: String, knownNames: Set<String>) -> String? {
        let upper = text.uppercased()
        return knownNames.sorted { $0.count > $1.count }.first { name in
            upper.hasPrefix(name + " ") || upper.hasPrefix(name + ",") || upper.hasPrefix(name + "'S")
        }
    }

    /// Positive when a line sounds spoken: questions, exclamations, first/second person.
    public static func speechScore(_ text: String) -> Double {
        var score = 0.0
        if text.contains("?") || text.contains("!") { score += 2 }
        let words = text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" })
            .map { $0.uppercased().filter(\.isLetter) }
        if words.contains(where: firstSecondPerson.contains) { score += 1.5 }
        if text.contains("\"") || text.contains("“") { score += 0.5 }
        return score
    }
}

extension Segment {
    /// Splits edited dialogue text into spoken words and (parentheticals) / [brackets].
    public static func parse(_ text: String) -> [Segment] {
        let joined = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        let segments = LineRules.mergeAdjacentSpoken(LineRules.segments(joined))
        return segments.isEmpty ? [.spoken(joined)] : segments
    }

    /// Joins neighbouring spoken segments into one ("Hi." + "Bye." → "Hi. Bye.").
    public static func mergingAdjacentSpoken(_ segments: [Segment]) -> [Segment] {
        LineRules.mergeAdjacentSpoken(segments)
    }
}

/// Every pattern the parser uses, built once. (A regex literal inline is rebuilt on each call,
/// which made parsing a long script take seconds.)
enum ParserPatterns {
    nonisolated(unsafe) static let sceneHeadingPrefix = #/(?i)^(int\.?/ext|ext\.?/int|i/e|int|ext|est)[\. ]\s*\S.*/#
    nonisolated(unsafe) static let pageNumber = #/(?i)(page\s*)?\d{1,3}\.?(\s*of\s*\d+)?/#
    nonisolated(unsafe) static let bracketedMore = #/(?i)\((more|continued|cont'?d|cont’d)\):?/#
    nonisolated(unsafe) static let shoutedMore = #/(MORE|CONTINUED|CONT'?D|CONT’D):?/#
    nonisolated(unsafe) static let continuedPage = #/(?i)continued:?\s*\(\d+\)/#
    nonisolated(unsafe) static let titlePageKey = #/(?i)^(title|credit|author|authors|source|draft date|contact):/#
    nonisolated(unsafe) static let keyValue = #/^([A-Za-z ]+):\s*(.*)$/#
    nonisolated(unsafe) static let castListHeader = #/(?i)(the\s+)?(cast( of characters)?|characters|dramatis personae|people of the play)\s*:?/#
    nonisolated(unsafe) static let castListEntry = #/([\p{L}][\p{L}0-9 .'’\-]{0,30}?)\s*(?:,|:|–|—|-|\()\s*(.+)/#
    nonisolated(unsafe) static let groupSeparator = #/ AND | & |\/|, /#
    nonisolated(unsafe) static let actOrScene = #/(?i)(act|scene)\s+([ivxlc]+|\d+|one|two|three|four|five|six|seven|eight|nine|ten)\b.{0,80}/#
    nonisolated(unsafe) static let standaloneSection = #/(?i)(prologue|epilogue|intermission|interval)\.?/#
    nonisolated(unsafe) static let cutTo = #/[A-Z .\-]+ TO:/#
    nonisolated(unsafe) static let transitionPhrase = #/(FADE (IN|OUT)|FADE TO BLACK|BLACKOUT|LIGHTS (UP|DOWN|OUT|FADE)|CURTAIN|THE END|END OF (ACT|SCENE|PLAY)( [A-Z0-9]+)?)[.:!]?/#
    nonisolated(unsafe) static let colonCue = #/([\p{Lu}\p{Lo}][\p{L}0-9 .'’\-&/,]{0,34}?)\s*(?:\(([^)]{1,60})\))?\s*[:：]\s*(.*)/#
    nonisolated(unsafe) static let dotCue = #/((?:(?:MR|MRS|MS|DR|ST|PROF|SGT|CAPT|REV)\.\s+)?[\p{Lu}][\p{Lu} '’\-&]{1,30}?)\s*(?:(?:\(([^)]{1,60})\)|\[([^\]]{1,60})\])\s*[.,]|\.)\s+(\S.*)/#
    nonisolated(unsafe) static let dashCue = #/((?:(?:MR|MRS|MS|DR|ST|PROF|SGT|CAPT|REV)\.\s+)?[\p{Lu}][\p{Lu} '’\-&]{1,30}?)\s*(?:\(([^)]{1,60})\))?\s+[–—\-]\s+(\S.*)/#
    nonisolated(unsafe) static let titleDotCue = #/((?:(?:Mr|Mrs|Ms|Dr|Prof|Rev|St)\. )?(?:\p{Lu}[\p{L}'’\-]* ){0,2}\p{Lu}[\p{L}'’\-]+)\.\s+(?:\(([^)]{1,80})\)\s*)?(\S.*)/#
    nonisolated(unsafe) static let inlineCapitalDirection = #/\S\s+\(\p{Lu}\p{Ll}/#
    nonisolated(unsafe) static let headLeadingNumber = #/(\d{1,3})\s+(\p{Lu}.*[\p{L}\d])/#
    nonisolated(unsafe) static let headTrailingNumber = #/(\p{Lu}.*[\p{L}\d'’])\s+(\d{1,3})/#
    nonisolated(unsafe) static let trailingNote = #/\s*\(([^)]*)\)\s*$/#
    nonisolated(unsafe) static let technicalExtension = #/(?i)v\.?o\.?|o\.?s\.?|o\.?c\.?|cont'?d|cont’d|contd|cont\.|continuing|off|on phone|\d{1,3}s?/#
    nonisolated(unsafe) static let parenthesized = #/\((.+)\)/#
    nonisolated(unsafe) static let bracketed = #/\[(.+)\]/#
    nonisolated(unsafe) static let underscored = #/_(.+)_/#
    nonisolated(unsafe) static let inlineDirection = #/\(([^)]*)\)|\[([^\]]*)\]/#
    nonisolated(unsafe) static let underlineEmphasis = #/(^|\s)_([^_]+)_(?=\s|$|[.,!?])/#
    nonisolated(unsafe) static let timing = #/(?i)(an?\s+)?((long|longer|short|brief|slight|little|tiny|small|another|awkward|pregnant|tense|uncomfortable|very)\s+)*(pause|beat|silence|moment|beats|pauses|silences)(\s+(again|passes|follows|falls))?[.!…]*/#
}
