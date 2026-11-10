import Foundation

/// Turns SHOUTED script names into readable ones: "SIR BARTHOLOMEW PENNYWORTH III" →
/// "Sir Bartholomew Pennyworth III", "O'MALLEY" → "O'Malley", "MCGONAGALL" → "McGonagall",
/// "THE GHOST OF CHRISTMAS YET TO COME" → "The Ghost of Christmas Yet to Come".
/// Names already written in mixed case are left exactly as they are.
public enum NameCase {
    static let romanNumerals: Set<String> = ["II", "III", "IV", "VI", "VII", "VIII", "IX", "XI", "XII"]
    static let smallWords: Set<String> = ["of", "the", "and", "a", "an", "to", "in", "on", "at", "for", "de", "du", "da", "van", "von", "der", "den", "la", "le"]

    public static func display(_ text: String) -> String {
        guard text == text.uppercased(), text.contains(where: \.isLetter) else { return text }
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        return words.enumerated().map { i, word in
            let lower = word.lowercased()
            if i > 0, smallWords.contains(lower) { return lower }
            return word.split(separator: "-", omittingEmptySubsequences: false).map { casePart(String($0)) }.joined(separator: "-")
        }.joined(separator: " ")
    }

    private static func casePart(_ part: String) -> String {
        let letters = part.filter(\.isLetter)
        if romanNumerals.contains(letters), letters.count == part.count { return part }
        let lower = part.lowercased()
        // O'Malley, D'Arcy — but not a trailing possessive ("KING'S" → "King's").
        if let apostrophe = lower.firstIndex(where: { $0 == "'" || $0 == "’" }), lower.distance(from: lower.startIndex, to: apostrophe) == 1 {
            let after = lower.index(after: apostrophe)
            if lower.distance(from: after, to: lower.endIndex) > 1 {
                return lower.prefix(1).uppercased() + String(lower[apostrophe]) + lower[after...].prefix(1).uppercased() + lower[after...].dropFirst()
            }
        }
        if lower.hasPrefix("mc"), lower.count > 3 {
            return "Mc" + lower.dropFirst(2).prefix(1).uppercased() + lower.dropFirst(3)
        }
        guard let first = lower.firstIndex(where: \.isLetter) else { return lower }
        return lower[..<first] + lower[first...].prefix(1).uppercased() + lower[first...].dropFirst()
    }
}

extension Role {
    /// The character's name as it should appear on screen.
    public var displayName: String { NameCase.display(name) }
}
