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
/// - **Stage play** — `HAMLET: To be…`, `Hamlet. To be…`, `MOM (sighing): Fine.`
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
        var lines = Self.normalize(raw)
        let original = lines
        var titlePage = isFragment ? TitlePage() : Self.consumeTitlePage(&lines)
        let castHints = isFragment ? [:] : Self.consumeCastList(&lines)
        // Names in the cast list are known speakers, so someone with a single line isn't flagged as unsure.
        let stats = Self.CueStats(lines: lines, known: Set(knownCharacters.map(CharacterKey.make)).union(castHints.keys.filter { !$0.isEmpty }))
        let format = knownFormat.flatMap { $0 == .unknown ? nil : $0 } ?? stats.format(fountainHint: titlePage.isFountain)

        var builder = Builder(format: format, wrapWidth: Self.wrapWidth(lines), cueStats: stats)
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

    static func normalize(_ raw: String) -> [String] {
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
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        out.reserveCapacity(lines.count)
        for (i, t) in lines.enumerated() {
            // A bare number or "More" straight under a cue is the line itself ("KID / 42"), not a page number.
            if isPageJunk(t), !(i > 0 && !lines[i - 1].isEmpty && LineRules.screenplayCue(lines[i - 1]) != nil) { continue }
            out.append(t)
        }
        return out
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
        var forcedCount = 0
        var known: Set<String> = []

        init(lines: [String], known: Set<String> = []) {
            self.known = known
            for (i, line) in lines.enumerated() where !line.isEmpty {
                if line.hasPrefix("@") || line.hasPrefix("!") || line.hasPrefix(">") || (line.hasPrefix(".") && !line.hasPrefix("..")) { forcedCount += 1 }
                if let cue = LineRules.colonCue(line) { colonCounts[CharacterKey.make(cue.name), default: 0] += 1 }
                if let cue = LineRules.dotCue(line) { dotCounts[CharacterKey.make(cue.name), default: 0] += 1 }
                let nextAdjacent = i + 1 < lines.count && !lines[i + 1].isEmpty
                if nextAdjacent, let cue = LineRules.screenplayCue(line) { screenplayCounts[CharacterKey.make(cue.name), default: 0] += 1 }
            }
        }

        private func score(_ counts: [String: Int]) -> Int {
            counts.values.filter { $0 >= 2 }.reduce(0, +)
        }

        func format(fountainHint: Bool) -> ScriptFormat {
            let colon = score(colonCounts) + score(dotCounts)
            // Weak signal for short scripts: several distinct CAPS cues, each directly followed by
            // text. (Not applied to "Name:" layouts, where "Note:" / "Setting:" would false-positive.)
            let weakScreenplay = screenplayCounts.count >= 2 ? screenplayCounts.values.reduce(0, +) : 0
            let screenplay = max(score(screenplayCounts), colon == 0 ? weakScreenplay : 0)
            if colon == 0 && screenplay == 0 { return fountainHint ? .fountain : .unknown }
            if screenplay >= colon { return fountainHint || forcedCount > 2 ? .fountain : .screenplay }
            return .stagePlay
        }

        /// How often this name appears as a speaker, across any cue style.
        /// Ensemble cues ("ALL", "KID & PARENT" where both speak elsewhere) count as well established.
        func frequency(of key: String) -> Int {
            let direct = (colonCounts[key] ?? 0) + (dotCounts[key] ?? 0) + (screenplayCounts[key] ?? 0)
            if direct >= 2 { return direct }
            if known.contains(key) || CharacterKey.chorusNames.contains(key) { return max(direct, 2) }
            let parts = CharacterKey.groupParts(key)
            if parts.count >= 2, parts.allSatisfy({ frequency(of: $0) >= 2 }) { return max(direct, 2) }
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
        }

        init(format: ScriptFormat, wrapWidth: Int, cueStats: CueStats) {
            self.format = format
            self.wrapWidth = wrapWidth
            self.cueStats = cueStats
        }

        private mutating func guess(_ code: LineGuess.Code, _ speakerKey: String? = nil, confidence: Double? = nil) {
            guesses[lineIndex] = LineGuess(code: code, speaker: speakerKey.map { displayNames[$0] ?? $0 },
                                           confidence: confidence ?? open?.confidence ?? 0.9)
        }

        mutating func consume(_ line: String, at index: Int, nextNonEmpty: String?, nextIsAdjacent: Bool) {
            lineIndex = index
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

            // Stage-play cues: "NAME: text" / "NAME. text"
            if format != .screenplay, let cue = LineRules.colonCue(line) ?? LineRules.dotCue(line) {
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
            let speechLike = !timing && !narration && StageBusiness.speechScore(line) > 0
            let continues = LineRules.isContinuation(previous: previousLine, next: line, wrapWidth: wrapWidth)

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
                    if !stageLayout || current.segments.isEmpty || (continues && adjacent) || (!timing && !narration && (continues || speechLike || adjacent)) {
                        current.segments.append(contentsOf: LineRules.segments(line))
                        if stageLayout && !continues && !speechLike { current.confidence = min(current.confidence, 0.8) }
                        open = current
                        guess(.dialogue, current.characterKey)
                        return
                    }
                case .direction:
                    let resumesSpeech = stageLayout && lastSpeakerKey != nil && (afterPause ? !narration : speechLike)
                    if continues && !timing && !resumesSpeech {
                        current.segments = [.spoken((current.segments.first?.text ?? "") + " " + line)]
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
            open = OpenBlock(kind: .dialogue, characterKey: speakerKey, segments: LineRules.segments(text), confidence: confidence)
            afterPause = false
            afterNarration = false
            blankSinceSpeech = false
        }

        private mutating func startDirection(_ text: String, confidence: Double) {
            open = OpenBlock(kind: .direction, characterKey: nil, segments: [.spoken(LineRules.stripEmphasis(text))], confidence: confidence)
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
            open = OpenBlock(kind: .dialogue, characterKey: key, segments: segments, confidence: confidence)
            lastSpeakerKey = key
            blankSinceSpeech = false
            afterPause = false
            afterNarration = false
        }

        private mutating func emit(_ kind: BlockKind, text: String, confidence: Double) {
            blocks.append(Block(kind: kind, text: LineRules.stripEmphasis(text), confidence: confidence))
        }

        mutating func flush() {
            guard let current = open else { return }
            open = nil
            let segments = LineRules.mergeAdjacentSpoken(current.segments)
            if current.kind == .dialogue {
                // A cue with nothing spoken is almost certainly a misread (e.g. a shouted sound effect).
                guard segments.contains(where: { if case .spoken(let s) = $0 { !s.isEmpty } else { false } }) else {
                    if !segments.isEmpty {
                        blocks.append(Block(kind: .direction, segments: [.spoken(segments.map(\.text).joined(separator: " "))], confidence: 0.5))
                    }
                    return
                }
            }
            guard !segments.isEmpty else { return }
            blocks.append(Block(
                kind: current.kind,
                characterID: current.characterKey.flatMap { ids[$0] },
                segments: segments,
                confidence: current.confidence
            ))
        }

        func finalizeCharacters() -> [Role] {
            // Only names that ended up speaking (a cue whose line was dropped isn't a character),
            // plus anyone an ensemble cue ("KID & PARENT") is made of.
            let speaking = Set(blocks.compactMap(\.characterID))
            var keep = characterOrder.filter { ids[$0].map(speaking.contains) ?? false }
            for key in keep {
                for part in CharacterKey.groupParts(key) where ids[part] != nil && !keep.contains(part) {
                    keep.append(part)
                }
            }
            var characters = characterOrder.filter(keep.contains).map { key in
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
    static func groupParts(_ key: String) -> [String] {
        key.split(separator: ParserPatterns.groupSeparator).map { String($0).trimmed }.filter { !$0.isEmpty }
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
    nonisolated(unsafe) static let colonCue = #/([\p{Lu}\p{Lo}][\p{L}0-9 .'’\-&/]{0,34}?)\s*(?:\(([^)]{1,60})\))?\s*[:：]\s*(.*)/#
    nonisolated(unsafe) static let dotCue = #/((?:(?:MR|MRS|MS|DR|ST|PROF|SGT|CAPT|REV)\.\s+)?[\p{Lu}][\p{Lu} '’\-&]{1,30}?)\s*(?:(?:\(([^)]{1,60})\)|\[([^\]]{1,60})\])\s*[.,]|\.)\s+(\S.*)/#
    nonisolated(unsafe) static let trailingNote = #/\s*\(([^)]*)\)\s*$/#
    nonisolated(unsafe) static let technicalExtension = #/(?i)v\.?o\.?|o\.?s\.?|o\.?c\.?|cont'?d|cont’d|contd|cont\.|continuing|off|on phone|\d{1,3}s?/#
    nonisolated(unsafe) static let parenthesized = #/\((.+)\)/#
    nonisolated(unsafe) static let bracketed = #/\[(.+)\]/#
    nonisolated(unsafe) static let underscored = #/_(.+)_/#
    nonisolated(unsafe) static let inlineDirection = #/\(([^)]*)\)|\[([^\]]*)\]/#
    nonisolated(unsafe) static let underlineEmphasis = #/(^|\s)_([^_]+)_(?=\s|$|[.,!?])/#
    nonisolated(unsafe) static let timing = #/(?i)(an?\s+)?((long|longer|short|brief|slight|little|tiny|small|another|awkward|pregnant|tense|uncomfortable|very)\s+)*(pause|beat|silence|moment|beats|pauses|silences)(\s+(again|passes|follows|falls))?[.!…]*/#
}
