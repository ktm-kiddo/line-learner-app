import Foundation

/// Script text as a voice should say it.
///
/// Scripts carry typesetting marks that voices would otherwise read aloud: a slash marking where
/// a character is cut off ("I only wanted to /"), `//` for overlapping speech, and Fountain's
/// `*emphasis*` and `_underline_`. The script on screen keeps them; only the audio changes.
public enum SpeechText {
    public static func forVoice(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        var cutOff = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "/" {
                var j = i
                while j < chars.count, chars[j] == "/" { j += 1 }
                let before = i > 0 ? chars[i - 1] : " "
                let after = j < chars.count ? chars[j] : " "
                if j == i + 1, before.isNumber, after.isNumber {
                    out.append(c) // "1/2"
                } else if j == i + 1, before.isLetter, after.isLetter {
                    // "he/she" → "he or she"; "and/or" → "and or".
                    let next = String(chars[j...].prefix { $0.isLetter }).lowercased()
                    out += next == "or" ? " " : " or "
                } else {
                    // A cut-off or overlap mark.
                    out.append(" ")
                    if chars[j...].allSatisfy(\.isWhitespace) { cutOff = true }
                }
                i = j
                continue
            }
            // Fountain emphasis marks, but not underscores inside a word.
            if c == "*" { i += 1; continue }
            if c == "_" {
                let inWord = i > 0 && i + 1 < chars.count && chars[i - 1].isLetter && chars[i + 1].isLetter
                if !inWord { i += 1; continue }
            }
            out.append(c)
            i += 1
        }
        var s = out.split(whereSeparator: { $0 == " " }).joined(separator: " ")
        // Ending on a dash makes the voice stop abruptly instead of winding down.
        if cutOff, let last = s.last, !"—–-…".contains(last) {
            if ",;:".contains(last) { s.removeLast() }
            s += "—"
        }
        return s
    }

    /// Splits a line into sentences, keeping each one's punctuation and closing quotes.
    /// For voices that only speak the first sentence they're given.
    public static func sentences(_ text: String) -> [String] {
        let chars = Array(text)
        var out: [String] = []
        var current = ""
        var i = 0
        while i < chars.count {
            current.append(chars[i])
            if ".!?…".contains(chars[i]) {
                var j = i + 1
                while j < chars.count, ".!?…\"'”’)]".contains(chars[j]) { current.append(chars[j]); j += 1 }
                // A sentence ends at terminal punctuation followed by a space and a new sentence;
                // "Mr. Smith" and "3.5" don't split because a capital or space must follow.
                let lastWord = current.split(separator: " ").last.map { $0.lowercased() } ?? ""
                let nextIsNumber = chars[j...].drop { $0.isWhitespace }.first?.isNumber ?? false
                // "No. 5" is an abbreviation; "No. I won't." is two sentences.
                let abbreviation = ["mr.", "mrs.", "ms.", "dr.", "st."].contains(lastWord) || (lastWord == "no." && nextIsNumber)
                if j < chars.count, chars[j].isWhitespace, !abbreviation {
                    out.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                }
                i = j
                continue
            }
            i += 1
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append(rest) }
        return out
    }
}
