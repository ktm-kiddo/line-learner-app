import Foundation

/// Aligns what the actor said against the scripted line.
///
/// Uses a word-level edit-distance alignment with *free trailing gaps* on the script side,
/// so partial transcripts ("Just a sec—") score as progress, not as missed words.
///
/// Speech recognisers rewrite what they hear, so words are compared by how they sound rather than
/// how they're spelled. All of these count as said: near-misses ("sweety" / "sweetie"), homophones
/// ("their" / "there"), contractions ("they're" / "they are"), numbers ("forty-two" / "42",
/// "half past three" / "3:30") and words split or joined ("cannot" / "can not").
public struct LineMatcher: Sendable {
    public struct Word: Sendable, Hashable, Identifiable {
        public enum Status: Sendable, Hashable {
            case pending
            case matched
            case close(heard: String)
            /// A small word ("the", "of") the recogniser didn't catch between words it did.
            /// Recognisers swallow these all the time, so it counts as said.
            case unclear
            case substituted(heard: String)
            case missed
        }
        public var id: Int
        public var display: String
        public var status: Status

        public init(id: Int, display: String, status: Status) {
            self.id = id
            self.display = display
            self.status = status
        }

        public var isCorrect: Bool {
            switch status {
            case .matched, .close, .unclear: true
            default: false
            }
        }
    }

    public struct Result: Sendable, Hashable {
        public var words: [Word]
        public var extraWords: [String]
        /// Index one past the furthest script word the actor has reached.
        public var reached: Int
        /// How many heard words the line has used up. Anything after them was said past the end
        /// of the line, so it belongs to whatever comes next.
        public var consumed: Int
        /// How many words were heard in all.
        public var heardCount: Int

        public init(words: [Word], extraWords: [String], reached: Int, consumed: Int = 0, heardCount: Int = 0) {
            self.words = words
            self.extraWords = extraWords
            self.reached = reached
            self.consumed = consumed
            self.heardCount = heardCount
        }

        /// Fraction of script words said correctly.
        public var accuracy: Double {
            guard !words.isEmpty else { return 1 }
            return Double(words.count - mistakes) / Double(words.count)
        }

        /// Script words missed or said wrong.
        public var mistakes: Int { words.count - words.filter(\.isCorrect).count }

        /// Good enough to move on at this accuracy. The mistakes a line is allowed are a share of
        /// its words, to the nearest word: at 70%, one in a three-word line (as likely the
        /// recogniser's mistake as the actor's), three in a ten-word one, and none in a one-word
        /// line, where the wrong word is the whole line wrong.
        public func passes(_ threshold: Double) -> Bool {
            let allowed = ((1 - threshold) * Double(words.count)).rounded()
            return Double(mistakes) <= allowed || accuracy >= threshold
        }

        /// How far through the line the actor has got (0...1).
        public var progress: Double {
            words.isEmpty ? 1 : Double(reached) / Double(words.count)
        }

        /// The actor has reached the end of the line (the last word, or one of the last two).
        public var reachedEnd: Bool {
            guard !words.isEmpty else { return true }
            return reached >= words.count && words.suffix(2).contains(where: \.isCorrect)
        }

        public static let empty = Result(words: [], extraWords: [], reached: 0)
    }

    /// Word comparisons already worked out, kept between transcripts of the same line: each new
    /// transcript mostly repeats the one before.
    public struct Memo: Sendable {
        var heard: [String: (token: Token, similarity: [Double])] = [:]
        public init() {}
    }

    /// A word and the ways it can be written once heard: "they're" is also "theyare".
    struct Token: Sendable {
        var display: String
        /// `forms[0]` is the word itself, normalised.
        var forms: [String]
    }

    public let expected: [String]
    private let script: [Token]
    /// Where each way of writing a script word occurs: "theyare" → the index of "they're".
    private let scriptForms: [String: [Int]]
    /// `scriptRuns[k - 2]`: where each run of k script words starts, by the words run together
    /// ("halfpastthree" → the index of "half").
    private let scriptRuns: [[String: [Int]]]

    public init(line: String) {
        expected = Self.displayWords(line)
        script = expected.map(Self.token)
        var forms: [String: [Int]] = [:]
        for (index, token) in script.enumerated() { for form in token.forms { forms[form, default: []].append(index) } }
        scriptForms = forms
        scriptRuns = Self.joined(script).map { runs in
            var starts: [String: [Int]] = [:]
            for (index, run) in runs.enumerated() { starts[run, default: []].append(index) }
            return starts
        }
    }

    public var isEmpty: Bool { expected.isEmpty }

    /// Unique words to prime the speech recogniser with (names, unusual words).
    public var vocabulary: [String] {
        Array(Set(expected.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count > 3 }))
    }

    /// - Parameter final: when true, unreached words are marked `.missed` instead of `.pending`.
    public func match(_ transcript: String, final: Bool = false) -> Result {
        var memo = Memo()
        var result = align(transcript, final: final, memo: &memo)
        Self.forgiveSmallWords(&result.words)
        Self.forgiveVocalSounds(&result.words, reached: &result.reached)
        return result
    }

    /// The alignment itself, before small words are forgiven.
    func align(_ transcript: String, final: Bool, memo: inout Memo) -> Result {
        let n = script.count
        guard n > 0 else { return .empty }
        let heard = Self.displayWords(transcript).map { word -> (token: Token, similarity: [Double]) in
            if let known = memo.heard[word] { return known }
            let token = Self.token(word)
            let entry = (token, script.map { Self.similarity($0.forms, token.forms) })
            memo.heard[word] = entry
            return entry
        }
        let m = heard.count
        // Words split or joined are rare, so find the few places they could be up front:
        // split[j]: script word i was heard as the k words ending at heard word j;
        // merged[j]: the k script words ending at i were heard as the one word j.
        var split: [[(i: Int, k: Int)]] = Array(repeating: [], count: m + 1)
        var merged: [[(i: Int, k: Int)]] = Array(repeating: [], count: m + 1)
        for (offset, runs) in Self.joined(heard.map(\.token)).enumerated() {
            let k = offset + 2
            for (start, run) in runs.enumerated() {
                for index in scriptForms[run] ?? [] { split[start + k].append((index + 1, k)) }
            }
        }
        for (index, word) in heard.enumerated() {
            for form in word.token.forms {
                for (offset, runs) in scriptRuns.enumerated() {
                    for start in runs[form] ?? [] { merged[index + 1].append((start + offset + 2, offset + 2)) }
                }
            }
        }

        // cost[i][j]: cost of aligning expected[..<i] with heard[..<j], stored flat.
        // op: 1 word for word, 2 script word skipped, 3 extra heard word,
        //     10 + k one script word heard as k words, 20 + k k script words heard as one.
        let width = m + 1
        var cost = Array(repeating: 0.0, count: (n + 1) * width)
        var op = Array(repeating: UInt8(0), count: (n + 1) * width)
        for i in 1...n { cost[i * width] = Double(i); op[i * width] = 2 }
        if m > 0 {
            for j in 1...m { cost[j] = Double(j); op[j] = 3 }
            for i in 1...n {
                for j in 1...m {
                    let sim = heard[j - 1].similarity[i - 1]
                    var best = cost[(i - 1) * width + j - 1] + (sim >= 1 ? 0 : sim >= Self.closeThreshold ? 0.3 : 1)
                    var bestOp: UInt8 = 1
                    for run in split[j] where run.i == i {
                        let c = cost[(i - 1) * width + j - run.k]
                        if c < best { best = c; bestOp = UInt8(10 + run.k) }
                    }
                    for run in merged[j] where run.i == i {
                        let c = cost[(i - run.k) * width + j - 1]
                        if c < best { best = c; bestOp = UInt8(20 + run.k) }
                    }
                    let del = cost[(i - 1) * width + j] + 1
                    if del < best { best = del; bestOp = 2 }
                    let ins = cost[i * width + j - 1] + 1
                    if ins < best { best = ins; bestOp = 3 }
                    cost[i * width + j] = best
                    op[i * width + j] = bestOp
                }
            }
        }

        // Free trailing gap on the script side: choose the best row for the last heard word,
        // preferring further progress on ties.
        var endRow = n
        if !final {
            var best = Double.infinity
            for i in 0...n where cost[i * width + m] <= best {
                best = cost[i * width + m]
                endRow = i
            }
        }

        var words = expected.enumerated().map { Word(id: $0.offset, display: $0.element, status: final ? .missed : .pending) }
        var extras: [String] = []
        var consumed = 0
        var i = endRow, j = m
        while i > 0 || j > 0 {
            let step = op[i * width + j]
            if step != 2, step != 3, consumed == 0 { consumed = j }
            switch step {
            case 1:
                let sim = heard[j - 1].similarity[i - 1], said = heard[j - 1].token.display
                words[i - 1].status = sim >= 1 ? .matched : sim >= Self.closeThreshold ? .close(heard: said) : .substituted(heard: said)
                i -= 1; j -= 1
            case 2:
                words[i - 1].status = .missed
                i -= 1
            case 3:
                extras.append(heard[j - 1].token.display)
                j -= 1
            case 10...19:
                words[i - 1].status = .matched
                i -= 1; j -= Int(step) - 10
            default:
                let run = Int(step) - 20
                for w in (i - run)..<i { words[w].status = .matched }
                i -= run; j -= 1
            }
        }
        return Result(words: words, extraWords: extras.reversed(), reached: endRow, consumed: consumed, heardCount: m)
    }

    // MARK: - Small words

    /// Words recognisers routinely drop or swap because nobody stresses them.
    static let smallWords: Set<String> = ["a", "an", "the", "of", "to", "in", "on", "at", "and", "or", "as", "is", "are", "it", "oh", "ah"]

    /// A small word that wasn't heard, between words that were, counts as said: the recogniser
    /// can't be trusted on it either way, so it shouldn't cost the actor a line.
    static func forgiveSmallWords(_ words: inout [Word]) {
        guard words.count > 1 else { return }
        let correct = words.map(\.isCorrect)
        for i in words.indices {
            switch words[i].status {
            case .missed: break
            case .substituted(let heard) where normalize(heard).count <= 3 || smallWords.contains(normalize(heard)): break
            default: continue
            }
            guard smallWords.contains(normalize(words[i].display)) else { continue }
            if (i == 0 || correct[i - 1]) && (i == words.count - 1 || correct[i + 1]) { words[i].status = .unclear }
        }
    }

    // MARK: - Vocal sounds

    /// Sounds written as words ("Mmh?", "Hm.", "Uh-huh", "Shh!", "Tsk", "Ugh", "Pfft"): an actor
    /// makes them, but recognisers don't transcribe them, so they could never be "heard".
    nonisolated(unsafe) static let vocalSound = #/(?i)(m+h*m*|h+m+|u+h+|u+m+|e+r+m*|a+h+|o+h+|o+o+h*|a+a+h*|e+h+|h+u+h+|s+h+|p+s+t+|t+s+k+|u+g+h+|p+f+t+|p+h+e+w+|w+h+e+w+|g+r+r+|b+r+r+|z+z+|a+r+g+h+|h+a+h+|h+e+h+|h+a+(-?h+a+)+|h+e+(-?h+e+)+|m+m+-?h+m+|u+h+-?h+u+h+|u+h+-?o+h+|u+h+-?u+h+|m+-?m+)/#

    public static func isVocalSound(_ word: String) -> Bool {
        let w = word.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        return !w.isEmpty && w.wholeMatch(of: vocalSound) != nil
    }

    /// The line is only sounds, with no word a recogniser could hear ("Mmh?"): only hearing the
    /// actor's voice can tell it was said.
    public var isVocalSoundsOnly: Bool { !expected.isEmpty && expected.allSatisfy(Self.isVocalSound) }

    /// A sound beside words that were heard counts as made (runs of sounds too), and the line's
    /// progress carries past sounds at its end, so "Fine. Hmm." is done once "Fine" is heard.
    static func forgiveVocalSounds(_ words: inout [Word], reached: inout Int) {
        let sounds = words.map { isVocalSound($0.display) }
        guard sounds.contains(true), sounds.contains(false), words.contains(where: \.isCorrect) else { return }
        func forgivable(_ i: Int) -> Bool {
            guard sounds[i], !words[i].isCorrect else { return false }
            let before = i == 0 || words[i - 1].isCorrect
            let after = i == words.count - 1 || words[i + 1].isCorrect
            // Leading sounds wait for the word after them; the rest for the word before.
            return i == 0 || (sounds[..<i].allSatisfy { $0 }) ? after : before
        }
        // Forward then back, so a run of sounds is forgiven from whichever side was heard.
        for i in words.indices where forgivable(i) { words[i].status = .unclear }
        for i in words.indices.reversed() where forgivable(i) { words[i].status = .unclear }
        if reached < words.count, words[reached...].allSatisfy({ $0.isCorrect || sounds[$0.id] }),
           reached > 0, words[reached - 1].isCorrect {
            for i in reached..<words.count where !words[i].isCorrect { words[i].status = .unclear }
            reached = words.count
        }
    }

    // MARK: - Normalisation

    static func displayWords(_ text: String) -> [String] {
        text.replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "–", with: " ")
            .replacingOccurrences(of: "...", with: "… ")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
    }

    static let spellOut: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .spellOut
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    static func normalize(_ word: String) -> String {
        var w = word.lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
        w = String(w.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        if let n = Int(w), let spelled = spell(n) { w = spelled }
        return w.folding(options: .diacriticInsensitive, locale: nil)
    }

    /// 42 → "fortytwo".
    static func spell(_ n: Int) -> String? {
        spellOut.string(from: NSNumber(value: n))?.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
    }

    /// The longest run of words that can stand for a single one ("a quarter past three" for "3:15").
    static let longestRun = 4

    static func token(_ word: String) -> Token {
        var forms = [normalize(word)]
        for form in contractionForms(word) + numberForms(word) where !forms.contains(form) { forms.append(form) }
        if let variant = variants[forms[0]], !forms.contains(variant) { forms.append(variant) }
        return Token(display: word, forms: forms)
    }

    /// `joined(tokens)[k - 2][i]`: words `i..<i + k` run together, for k = 2...longestRun.
    static func joined(_ tokens: [Token]) -> [[String]] {
        (2...longestRun).map { k in
            tokens.count < k ? [] : (0...(tokens.count - k)).map { i in tokens[i..<(i + k)].map { $0.forms[0] }.joined() }
        }
    }

    static let negatives = ["ca": "can", "wo": "will", "sha": "shall"]

    /// A contraction written out: "they're" → "theyare", "can't" → "cannot", "she'd" → "shewould" / "shehad".
    static func contractionForms(_ word: String) -> [String] {
        let w = word.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard let mark = w.lastIndex(of: "'") else { return [] }
        let stem = normalize(String(w[..<mark])), ending = String(w[w.index(after: mark)...])
        guard !stem.isEmpty else { return [] }
        switch ending {
        case "t" where stem.hasSuffix("n"):
            let verb = String(stem.dropLast())
            return [(negatives[verb] ?? verb) + "not"]
        case "re": return [stem + "are"]
        case "ve": return [stem + "have"]
        case "ll": return [stem + "will"]
        case "m": return [stem + "am"]
        case "d": return [stem + "would", stem + "had", stem + "did"]
        case "s": return [stem + "is", stem + "has"] + (stem == "let" ? ["letus"] : [])
        default: return []
        }
    }

    /// How a word with digits in it is said: "42" → fortytwo, "3:30" → threethirty / halfpastthree,
    /// "$5" → fivedollars, "1st" → first, "1984" → nineteeneightyfour.
    static func numberForms(_ word: String) -> [String] {
        var s = Substring(word.lowercased())
        while let first = s.first, !(first.isNumber || first.isLetter || "$£€".contains(first)) { s.removeFirst() }
        while let last = s.last, !(last.isNumber || last.isLetter || last == "%") { s.removeLast() }
        guard s.contains(where: \.isNumber) else { return [] }
        let currency = s.first.flatMap { ["$": "dollar", "£": "pound", "€": "euro"][$0] }
        if currency != nil { s.removeFirst() }
        let percent = s.last == "%"
        if percent { s.removeLast() }
        let digits = s.replacingOccurrences(of: ",", with: "")

        if let n = Int(digits), n >= 0, let said = spell(n) {
            if let currency { return [said + currency + "s", said + currency, said] }
            if percent { return [said + "percent"] }
            var forms = [said]
            // British: "a hundred and five".
            if said.contains("hundred"), !said.hasSuffix("hundred") { forms.append(said.replacingOccurrences(of: "hundred", with: "hundredand")) }
            // Years: "nineteen eighty-four", "nineteen oh five", "nineteen hundred".
            if digits.count == 4, (1100...1999).contains(n) || (2010...2099).contains(n), let century = spell(n / 100), let rest = spell(n % 100) {
                forms.append(century + (n % 100 == 0 ? "hundred" : n % 100 < 10 ? "oh" + rest : rest))
            }
            return forms
        }
        for suffix in ["st", "nd", "rd", "th"] where digits.hasSuffix(suffix) {
            if let n = Int(digits.dropLast(2)), let said = spell(n) { return [ordinal(said)] }
        }
        guard let mark = digits.firstIndex(where: { $0 == ":" || $0 == "." }),
              let whole = Int(digits[..<mark]), whole >= 0, let said = spell(whole) else { return [] }
        let after = digits[digits.index(after: mark)...]
        guard !after.isEmpty, after.allSatisfy(\.isNumber), let part = Int(after), let partSaid = spell(part) else { return [] }
        var forms: [String] = []
        if digits[mark] == "." {
            forms.append(said + "point" + after.compactMap { spell(Int(String($0)) ?? 0) }.joined())
        }
        // A time of day; "3.30" is one in Britain.
        if after.count == 2, (1...24).contains(whole), part < 60, let next = spell(whole % 12 + 1) {
            switch part {
            case 0: forms += [said + "oclock", said]
            case 15: forms += [said + "fifteen", "quarterpast" + said, "aquarterpast" + said]
            case 30: forms += [said + "thirty", "halfpast" + said]
            case 45: forms += [said + "fortyfive", "quarterto" + next, "aquarterto" + next]
            case ..<10: forms += [said + "oh" + partSaid, partSaid + "past" + said]
            case ..<30: forms += [said + partSaid, partSaid + "past" + said]
            default: forms += [said + partSaid, (spell(60 - part) ?? "") + "to" + next]
            }
        }
        return forms
    }

    /// "one" → "first", "twenty" → "twentieth", "fortytwo" → "fortysecond".
    static func ordinal(_ said: String) -> String {
        for (cardinal, ordinal) in [("one", "first"), ("two", "second"), ("three", "third"), ("five", "fifth"), ("eight", "eighth"), ("nine", "ninth"), ("twelve", "twelfth")] where said.hasSuffix(cardinal) {
            return String(said.dropLast(cardinal.count)) + ordinal
        }
        return said.hasSuffix("y") ? String(said.dropLast()) + "ieth" : said + "th"
    }

    // MARK: - Similarity

    /// Similarity at or above this counts as "close enough" (recogniser spelling variants).
    static let closeThreshold = 0.7

    /// The best similarity between any two ways of writing the words.
    static func similarity(_ a: [String], _ b: [String]) -> Double {
        var best = 0.0
        for x in a {
            for y in b {
                best = max(best, similarity(x, y))
                if best >= 1 { return 1 }
            }
        }
        return best
    }

    /// 1 = identical; otherwise how alike two words are, by spelling and by sound (short words
    /// must be the same word or a homophone). Common spelling variants the recogniser produces
    /// ("sweety"/"sweetie", "okay"/"ok") are folded first.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let fa = fold(a), fb = fold(b)
        if fa == fb { return 0.95 }
        if let sound = homophones[fa], sound == homophones[fb] { return 0.9 }
        guard fa.count >= 4 || fb.count >= 4 else { return 0 }
        let d = levenshtein(Array(fa), Array(fb))
        let spelling = 1 - Double(d) / Double(max(fa.count, fb.count))
        if spelling >= closeThreshold { return spelling }
        // Spelled differently, sounds the same: "witch" / "which", "threw" / "through", "gone" / "gun".
        let sound = phonetic(fa)
        if sound.count >= 2, abs(fa.count - fb.count) <= 3, sound == phonetic(fb) { return 0.75 }
        return spelling
    }

    static let variants: [String: String] = ["ok": "okay", "yeah": "yes", "yep": "yes", "gonna": "goingto", "wanna": "wantto", "gotta": "gotto", "kinda": "kindof", "cos": "because", "cause": "because", "til": "until", "till": "until", "mom": "mum", "mommy": "mummy", "alright": "allright"]

    static func fold(_ w: String) -> String {
        var w = variants[w] ?? w
        for (suffix, replacement) in [("ie", "y"), ("ey", "y"), ("our", "or"), ("ise", "ize")] where w.count > 3 && w.hasSuffix(suffix) {
            w = String(w.dropLast(suffix.count)) + replacement
            break
        }
        return w
    }

    /// Words that sound alike but are too short, or spelled too differently, for the rules to catch.
    static let homophones: [String: Int] = {
        let groups = [
            ["to", "too", "two"], ["for", "four", "fore"], ["by", "buy", "bye"], ["no", "know"], ["new", "knew"],
            ["i", "eye", "aye"], ["oh", "owe", "o"], ["you", "ewe", "u"], ["be", "bee", "b"], ["see", "sea", "c"],
            ["so", "sew", "sow"], ["or", "oar", "ore"], ["our", "hour", "are", "r"], ["we", "wee"], ["in", "inn"],
            ["one", "won"], ["ate", "eight"], ["hi", "high"], ["whole", "hole"], ["wood", "would"], ["sun", "son"],
            ["some", "sum"], ["tea", "tee", "t"], ["die", "dye"], ["lie", "lye"], ["add", "ad"], ["air", "heir"],
            ["scene", "seen"], ["way", "weigh", "whey"], ["aloud", "allowed"], ["lead", "led"], ["read", "red", "reed"],
            ["cue", "queue", "q"], ["flour", "flower"], ["not", "knot"], ["nose", "knows"], ["do", "due", "dew"],
            ["him", "hymn"], ["its", "it's"], ["ill", "isle", "aisle"], ["why", "y"], ["war", "wore"], ["sight", "site", "cite"],
        ]
        var map: [String: Int] = [:]
        for (index, group) in groups.enumerated() { for word in group { map[normalize(word)] = index } }
        return map
    }()

    /// A rough key for how a word sounds (after Metaphone): its consonant sounds, with silent
    /// letters dropped, so different spellings of one sound agree.
    static func phonetic(_ word: String) -> String {
        var c = Array(word.lowercased()).filter { $0 >= "a" && $0 <= "z" }
        if c.count > 1 {
            switch String(c[0...1]) {
            case "kn", "gn", "pn", "wr", "ps": c.removeFirst()
            case "wh": c.remove(at: 1)
            default: if c[0] == "x" { c[0] = "s" }
            }
        }
        func at(_ i: Int) -> Swift.Character? { c.indices.contains(i) ? c[i] : nil }
        func isVowel(_ ch: Swift.Character?) -> Bool { ch.map { "aeiou".contains($0) } ?? false }
        var out = ""
        var i = 0
        while i < c.count {
            let ch = c[i], prev = at(i - 1), next = at(i + 1)
            i += 1
            if ch == prev, ch != "c" { continue }
            switch ch {
            case "a", "e", "i", "o", "u": if i == 1 { out.append("A") }
            case "b": if !(prev == "m" && next == nil) { out.append("B") }
            case "c":
                if next == "h" { out.append("X"); i += 1 }
                else if let next, "eiy".contains(next) { if prev != "s" { out.append("S") } }
                else { out.append("K") }
            case "d":
                if next == "g", let after = at(i + 1), "eiy".contains(after) { out.append("J"); i += 1 } else { out.append("T") }
            case "g":
                if next == "h" { if i == 1 { out.append("K") }; i += 1 }
                else if next == "n" { break }
                else if let next, "eiy".contains(next) { out.append("J") }
                else { out.append("K") }
            case "h": if isVowel(next), !(prev.map { "cspgtw".contains($0) } ?? false) { out.append("H") }
            case "k": if prev != "c" { out.append("K") }
            case "p": if next == "h" { out.append("F"); i += 1 } else { out.append("P") }
            case "q": out.append("K")
            case "s": if next == "h" { out.append("X"); i += 1 } else { out.append("S") }
            case "t":
                if next == "h" { out.append("0"); i += 1 }
                else if next == "c", at(i + 1) == "h" { break }
                else if next == "i", let after = at(i + 1), "oa".contains(after) { out.append("X") }
                else { out.append("T") }
            case "v": out.append("F")
            case "w": if isVowel(next) { out.append("W") }
            case "y": if isVowel(next) { out.append("Y") }
            case "x": out.append("KS")
            case "z": out.append("S")
            default: out.append(ch.uppercased())
            }
        }
        return out
    }

    static func levenshtein(_ a: [Swift.Character], _ b: [Swift.Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = prev
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

// MARK: - Prompting

/// How much of an actor's own line is visible while rehearsing.
public enum MemoryLevel: Int, Codable, CaseIterable, Sendable, Identifiable {
    case full, firstLetters, blurred, hidden

    /// What sizes every masked word in Hidden: one width for all, so word lengths give nothing away.
    public static let hiddenPlaceholder = "xxxx"

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .full: "Full Text"
        case .firstLetters: "First Letters"
        case .blurred: "Blurred"
        case .hidden: "Hidden"
        }
    }

    public var symbol: String {
        switch self {
        case .full: "text.alignleft"
        case .firstLetters: "textformat.characters"
        case .blurred: "aqi.medium"
        case .hidden: "eye.slash"
        }
    }
}

public enum Prompter {
    /// "Just a second, sweetie." → "J__ a s_____, s_____."
    public static func firstLetters(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            var out = ""
            var seenLetter = false
            for ch in word {
                if ch.isLetter || ch.isNumber || (seenLetter && (ch == "'" || ch == "’")) {
                    out.append(seenLetter ? "_" : ch)
                    seenLetter = true
                } else {
                    out.append(ch)
                }
            }
            return out
        }.joined(separator: " ")
    }

    /// Progressive hint: the next few words after what's already been said.
    public static func hint(for words: [String], from reached: Int, level: Int) -> String {
        guard reached < words.count else { return "" }
        let count = min(words.count - reached, level * 3)
        return words[reached..<(reached + count)].joined(separator: " ") + (reached + count < words.count ? "…" : "")
    }
}
