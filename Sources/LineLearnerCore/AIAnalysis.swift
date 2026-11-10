import Foundation

/// Contract between the app and any LLM used to structure a script.
///
/// Design:
/// - The model **never rewrites script text**. It only classifies numbered source lines, and we
///   rebuild blocks from the original lines: no paraphrased lines, no dropped words.
/// - The model **reviews the rule-based parser's guesses** rather than starting from nothing. Each
///   line arrives as `L13 [S] Pause.` and the model answers `13 S`. Correcting a draft is a far
///   easier task, which matters for small on-device models.
/// - The reply is **one short line per input line** (`14 D OLIVER`), not nested JSON. It's cheap to
///   generate, hard to get wrong, and a partial reply is still useful. JSON replies are accepted too.
public enum AIAnalysis {
    public struct Chunk: Sendable {
        /// 1-based source line numbers included in this chunk.
        public var lineNumbers: [Int]
        public var prompt: String
    }

    public struct Response: Codable, Sendable {
        public struct Label: Codable, Sendable {
            public var from: Int
            public var to: Int?
            public var type: String
            public var character: String?

            public init(from: Int, to: Int? = nil, type: String, character: String? = nil) {
                self.from = from
                self.to = to
                self.type = type
                self.character = character
            }
        }
        public struct CharacterInfo: Codable, Sendable {
            public var name: String
            public var gender: String?
            public var age: String?
            public var description: String?
        }
        public var labels: [Label]
        public var characters: [CharacterInfo]?

        public init(labels: [Label], characters: [CharacterInfo]?) {
            self.labels = labels
            self.characters = characters
        }
    }

    public static let systemPrompt = """
    You are a script supervisor checking how a play has been split up. Each input line looks like:
    L<number> [<guess>] <text>
    The guess in brackets was made automatically and may be wrong; [?] means it's unknown, so
    decide those lines carefully from the context around them. Never rewrite the text.

    For EVERY input line, output exactly one line: <number> <code> <SPEAKER for D and C>
    Codes:
    H  scene or act heading
    S  stage direction: actions, descriptions, and timing like "Pause." "Beat." "Silence."
    C  a line that is only a character's name, introducing their speech
    D  spoken words; give the SPEAKER's name in capitals.
       "OLIVER. Hello." or "OLIVER: Hello." is spoken by OLIVER.
       A line with no name that carries on someone's speech (for example right after "Pause.")
       is spoken by the previous speaker.
    T  transition such as CUT TO:, BLACKOUT, CURTAIN
    X  ignore: page numbers, headers, the title page

    Example input:
    L4 [D OLIVER] OLIVER. Fuck it.
    L5 [S] Pause.
    L6 [S] Talk?
    L7 [D BERNADETTE] BERNADETTE. About what?
    L8 [D BERNADETTE] She walks to the window.
    L9 [?] Now.
    Example output:
    4 D OLIVER
    5 S
    6 D OLIVER
    7 D BERNADETTE
    8 S
    9 D BERNADETTE

    After the labels you may add a cast list for new characters, one per line:
    CAST
    NAME | female or male or unknown | child or teen or adult or elder | casting note using only facts from the text
    Output nothing else.
    """

    /// The normalised, numbered source lines the labels refer to (index + 1 = line number).
    public static func numberedLines(_ raw: String) -> [String] {
        ScriptParser.normalize(raw)
    }

    /// Splits a script into prompt-sized chunks at blank-line boundaries, briefing each line with
    /// the parser's guess.
    public static func chunks(for raw: String, targetLines: Int = 140, knownCharacters: [String] = [], guesses: [Int: LineGuess] = [:]) -> [Chunk] {
        let lines = numberedLines(raw)
        var chunks: [Chunk] = []
        var start = 0
        while start < lines.count {
            var end = min(lines.count, start + targetLines)
            if end < lines.count, let blank = lines[start..<end].lastIndex(where: \.isEmpty), blank > start + targetLines / 2 {
                end = blank + 1
            }
            // Title-page and cast-list lines the parser already consumed aren't worth the model's time.
            let numbers = (start..<end).filter { !lines[$0].isEmpty && guesses[$0]?.code != .ignore }.map { $0 + 1 }
            if !numbers.isEmpty {
                chunks.append(chunk(numbers, lines: lines, knownCharacters: knownCharacters, guesses: guesses))
            }
            start = end
        }
        return chunks
    }

    /// Builds a chunk for specific line numbers (used to split a chunk that was too big).
    public static func chunk(_ numbers: [Int], lines: [String], knownCharacters: [String], guesses: [Int: LineGuess]) -> Chunk {
        let body = numbers.map { n -> String in
            var text = lines[n - 1]
            if text.count > 180 { text = String(text.prefix(180)) + "…" }
            let tag = guesses[n - 1]?.tag ?? "?"
            return "L\(n) [\(tag)] \(text)"
        }.joined(separator: "\n")
        let known = knownCharacters.isEmpty ? "" : "Characters so far: \(knownCharacters.joined(separator: ", ")).\n\n"
        return Chunk(lineNumbers: numbers, prompt: known + body)
    }

    // MARK: - Focused questions

    /// For lines still undecided after the batch pass: one small, direct question per line.
    /// Small on-device models answer a single question far more reliably than they judge a line
    /// buried in a long batch.
    public static let focusedSystemPrompt = """
    You decide whether ONE line of a play is spoken by a character or is a stage direction.
    Reply with exactly one line: "D NAME" if a character says it (NAME in capitals), or "S" if it
    describes action or timing. Nothing else.
    """

    public static func focusedQuestion(line n: Int, lines: [String], knownCharacters: [String]) -> String {
        let context = (max(1, n - 4)...min(lines.count, n + 2)).compactMap { i -> String? in
            let text = lines[i - 1]
            guard !text.isEmpty else { return nil }
            return (i == n ? ">>> " : "    ") + text
        }.joined(separator: "\n")
        return """
        Characters: \(knownCharacters.joined(separator: ", ")).

        \(context)

        Is the line marked >>> spoken (and by whom) or a stage direction?
        """
    }

    public static func decodeFocused(_ reply: String, line n: Int) -> Response.Label? {
        guard let m = reply.firstMatch(of: #/(?m)^\s*[\"'`*]*\s*([DS])\b\s*[:\-]?\s*([^\n\"'`*]*)/#) else { return nil }
        let speaker = String(m.2).trimmingCharacters(in: CharacterSet(charactersIn: " .()[]")).uppercased()
        if m.1 == "S" { return .init(from: n, type: "direction") }
        guard !speaker.isEmpty, speaker.count <= 40 else { return nil }
        return .init(from: n, type: "dialogue", character: speaker)
    }

    /// Lines the parser was unsure about that no response has settled yet.
    public static func undecidedLines(responses: [Response], guesses: [Int: LineGuess]) -> [Int] {
        let decided = Set(responses.flatMap { r in r.labels.flatMap { $0.from...max($0.from, $0.to ?? $0.from) } })
        return guesses.filter { $0.value.tag == "?" && !decided.contains($0.key + 1) }.map { $0.key + 1 }.sorted()
    }

    // MARK: - Decoding

    public enum DecodeError: Error, LocalizedError {
        case noLabels(String)
        public var errorDescription: String? {
            switch self {
            case .noLabels(let reply): "The model's reply didn't contain any line labels: “\(reply.prefix(120))”"
            }
        }
    }

    /// Accepts the compact line format (`12 D OLIVER`) or JSON, with or without code fences or prose.
    public static func decode(_ reply: String) throws -> Response {
        if let compact = decodeCompact(reply), !compact.labels.isEmpty { return compact }
        if let json = decodeJSON(reply), !json.labels.isEmpty { return json }
        throw DecodeError.noLabels(reply)
    }

    static let typeForCode: [String: String] = ["H": "heading", "S": "direction", "C": "cue", "D": "dialogue", "T": "transition", "X": "ignore"]

    static func decodeCompact(_ reply: String) -> Response? {
        var labels: [Response.Label] = []
        var cast: [Response.CharacterInfo] = []
        var inCast = false
        for raw in reply.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "`*-•"))
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.uppercased().hasPrefix("CAST") { inCast = true; continue }
            if inCast {
                let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count >= 2, !parts[0].isEmpty {
                    cast.append(.init(name: parts[0], gender: parts[1].lowercased(),
                                      age: parts.count > 2 ? parts[2].lowercased() : nil,
                                      description: parts.count > 3 ? parts[3] : nil))
                }
                continue
            }
            guard let m = line.firstMatch(of: #/^L?(\d+)\s*[\]:.)|\-]?\s*\[?\s*([HSCDTX])\b\]?\s*[:\-]?\s*(.*)$/#),
                  let n = Int(m.1), let type = typeForCode[String(m.2)] else { continue }
            // Models often echo the line after the label ("L4 [D OLIVER] OLIVER. Fuck it."):
            // the speaker ends at the closing bracket, and is a name, not a sentence.
            var raw = String(m.3)
            if let close = raw.firstIndex(of: "]") { raw = String(raw[..<close]) }
            var speaker = raw.trimmingCharacters(in: CharacterSet(charactersIn: " []().:"))
            if speaker.isEmpty || speaker.count > 40 || speaker.split(separator: " ").count > 4 || speaker.contains(where: { ".?!,".contains($0) }) { speaker = "" }
            // Only speech has a speaker; text after a direction or heading label is just an echo.
            if !["dialogue", "cue"].contains(type) { speaker = "" }
            labels.append(.init(from: n, type: type, character: speaker.isEmpty ? nil : speaker.uppercased()))
        }
        return Response(labels: labels, characters: cast.isEmpty ? nil : cast)
    }

    /// A line without Fountain's forcing marks.
    static func unforced(_ line: String) -> String {
        var t = line
        if t.hasPrefix(">") && t.hasSuffix("<") { t = String(t.dropFirst().dropLast()) }
        else if let first = t.first, ".!>@~".contains(first), !t.hasPrefix(".."), !t.hasPrefix("!!") { t = String(t.dropFirst()) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func decodeJSON(_ reply: String) -> Response? {
        var text = reply
        if let fence = text.range(of: "```") {
            text = String(text[fence.upperBound...])
            if text.hasPrefix("json") { text = String(text.dropFirst(4)) }
            if let close = text.range(of: "```") { text = String(text[..<close.lowerBound]) }
        }
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else { return nil }
        return try? JSONDecoder().decode(Response.self, from: Data(text[open...close].utf8))
    }

    // MARK: - Assembly

    /// Rebuilds a parse result from labels over the original lines.
    /// Lines the model didn't label are read by the rule-based parser instead, and flagged.
    public static func assemble(raw: String, responses: [Response], fallback: ParseResult) -> ParseResult {
        let lines = numberedLines(raw)
        // Expand to one label per line, remembering which labels were multi-line ranges.
        var labelForLine = [Int: (label: Response.Label, id: Int, isRange: Bool)]()
        var labelID = 0
        for response in responses {
            for label in response.labels {
                labelID += 1
                let to = max(label.from, label.to ?? label.from)
                guard label.from >= 1, to <= lines.count else { continue }
                for n in label.from...to { labelForLine[n] = (label, labelID, to > label.from) }
            }
        }
        // The AI resolves uncertainty; it doesn't overrule structure the rules are sure of
        // (an explicit "NAME." cue, a heading, a "Pause."). Lines it skipped use the rules' own
        // per-line reading, which had full context.
        // (Guesses from a different version of the text can point past its end; skip those.)
        for (index, guess) in fallback.lineGuesses where index < lines.count && !lines[index].isEmpty && guess.code != .ignore {
            let n = index + 1
            let fromGuess = Response.Label(from: n, type: typeForCode[guess.code.rawValue] ?? "direction", character: guess.speaker)
            if let existing = labelForLine[n] {
                let agrees = existing.label.type == fromGuess.type
                    && (fromGuess.character == nil || CharacterKey.make(existing.label.character ?? "") == CharacterKey.make(fromGuess.character ?? ""))
                if guess.confidence >= 0.9 && !agrees && !existing.isRange {
                    labelID += 1
                    labelForLine[n] = (fromGuess, labelID, false)
                }
            } else if guess.confidence >= ScriptParser.reviewThreshold {
                labelID += 1
                labelForLine[n] = (fromGuess, labelID, false)
            }
        }

        var ids: [String: UUID] = [:]
        var names: [String: String] = [:]
        var order: [String] = []
        // Keep IDs stable with the fallback parse where names agree (preserves voice choices).
        for c in fallback.characters { ids[CharacterKey.make(c.name)] = c.id; names[CharacterKey.make(c.name)] = c.name }

        func characterID(_ rawName: String) -> UUID {
            let display = CharacterKey.display(rawName).uppercased()
            let key = CharacterKey.make(display)
            if ids[key] == nil { ids[key] = UUID(); names[key] = display }
            if !order.contains(key) { order.append(key) }
            return ids[key]!
        }

        var blocks: [Block] = []
        var open: (block: Block, labelID: Int, lastLine: Int)?
        var pendingCue: String?
        var lastSpeaker: String?

        func close() {
            if let o = open { blocks.append(o.block) }
            open = nil
        }

        var n = 1
        while n <= lines.count {
            // Fountain forcing marks (".HEADING", "!Action", "> CUT TO:", "@McGregor", "~lyric") aren't text.
            let text = Self.unforced(lines[n - 1])
            guard !text.isEmpty, fallback.lineGuesses[n - 1]?.code != .ignore else { close(); n += 1; continue }

            guard let entry = labelForLine[n] else {
                // Unlabelled run: read it with the rules, with context, and flag it for review.
                close()
                var end = n
                while end < lines.count, labelForLine[end + 1] == nil, fallback.lineGuesses[end]?.code != .ignore { end += 1 }
                let run = (n...end).map { lines[$0 - 1] }.joined(separator: "\n")
                let reparsed = ScriptParser().parse(run, isFragment: true, knownCharacters: Array(names.values), format: fallback.format)
                for var block in reparsed.blocks {
                    if let speaker = reparsed.characters.first(where: { $0.id == block.characterID }) {
                        block.characterID = characterID(speaker.name)
                        lastSpeaker = speaker.name
                    }
                    block.confidence = min(block.confidence, 0.5)
                    blocks.append(block)
                }
                n = end + 1
                continue
            }

            let (label, id, isRange) = entry
            let adjacent = open.map { $0.lastLine == n - 1 } ?? false
            let sameRange = isRange && open?.labelID == id

            switch label.type.lowercased() {
            case "heading":
                close()
                blocks.append(Block(kind: .sceneHeading, text: text, confidence: 0.9))
                lastSpeaker = nil
            case "transition":
                close()
                blocks.append(Block(kind: .transition, text: text, confidence: 0.9))
            case "ignore":
                close()
            case "cue":
                close()
                pendingCue = label.character ?? CharacterKey.display(text)
            case "dialogue":
                guard let speaker = label.character ?? pendingCue ?? lastSpeaker else {
                    close()
                    open = (Block(kind: .direction, text: text, confidence: 0.5), id, n)
                    break
                }
                let key = CharacterKey.make(speaker)
                let cueOnLine = (LineRules.colonCue(text) ?? LineRules.dotCue(text)).map { CharacterKey.make($0.name) == key } ?? false
                let body = stripSpeakerPrefix(text, speaker: speaker)
                let startsNewSpeech = cueOnLine || pendingCue != nil
                pendingCue = nil
                lastSpeaker = speaker

                if var o = open, o.block.kind == .dialogue, o.block.characterID == ids[key], adjacent || sameRange, !startsNewSpeech || sameRange {
                    if let inner = LineRules.wrappedDirection(body) {
                        o.block.segments.append(.parenthetical(inner))
                    } else {
                        o.block.segments = LineRules.mergeAdjacentSpoken(o.block.segments + LineRules.segments(body))
                    }
                    o.lastLine = n
                    open = o
                } else {
                    close()
                    var segments = LineRules.segments(body)
                    if segments.isEmpty { segments = [.spoken(body)] }
                    open = (Block(kind: .dialogue, characterID: characterID(speaker), segments: segments, confidence: 0.9), id, n)
                }
            default: // direction
                let inner = LineRules.stripEmphasis(LineRules.wrappedDirection(text) ?? text)
                if var o = open, o.block.kind == .dialogue, adjacent, LineRules.wrappedDirection(text) != nil {
                    // A bracketed aside inside a speech stays with the speech.
                    o.block.segments.append(.parenthetical(inner))
                    o.lastLine = n
                    open = o
                } else if var o = open, o.block.kind == .direction, adjacent,
                          sameRange || LineRules.isContinuation(previous: lines[n - 2], next: text, wrapWidth: 60) {
                    o.block.segments = [.spoken(o.block.plainText + " " + inner)]
                    o.lastLine = n
                    open = o
                } else {
                    close()
                    open = (Block(kind: .direction, text: inner, confidence: 0.9), id, n)
                }
            }
            n += 1
        }
        close()

        // Characters: reuse fallback records (voices, colours) where possible, add new ones.
        let infos = responses.flatMap { $0.characters ?? [] }
        var characters: [Role] = order.map { key in
            if var existing = fallback.characters.first(where: { CharacterKey.make($0.name) == key }) {
                existing.id = ids[key]!
                return existing
            }
            return Role(id: ids[key]!, name: names[key] ?? key)
        }
        for i in characters.indices {
            let key = CharacterKey.make(characters[i].name)
            guard let info = infos.first(where: { CharacterKey.make($0.name) == key }) else { continue }
            if let g = info.gender.flatMap(Gender.init(rawValue:)), g != .unknown { characters[i].gender = g }
            if let a = info.age.flatMap(AgeGroup.init(rawValue:)), a != .unknown { characters[i].age = a }
            if let d = info.description, !d.isEmpty { characters[i].descriptor = d }
        }
        ScriptParser.resolveEnsembles(&characters, ids: ids)
        ScriptParser.colourByProminence(&characters, blocks: blocks)

        return ParseResult(
            title: fallback.title,
            author: fallback.author,
            characters: characters,
            blocks: blocks.isEmpty ? fallback.blocks : blocks,
            format: fallback.format,
            confidence: blocks.isEmpty ? fallback.confidence : ScriptParser.weightedConfidence(blocks),
            lineGuesses: fallback.lineGuesses
        )
    }

    static func stripSpeakerPrefix(_ text: String, speaker: String) -> String {
        let key = CharacterKey.make(speaker)
        if let cue = LineRules.colonCue(text) ?? LineRules.dotCue(text), CharacterKey.make(cue.name) == key {
            return cue.note.map { "(\($0)) " + cue.text } ?? cue.text
        }
        return text
    }
}
