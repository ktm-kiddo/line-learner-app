import Foundation

/// Where the pages of the original script begin, written into the script text as a line of its own:
/// `=== Page 12 ===`. It builds on Fountain's page break (a line of `===`), so it can't be mistaken
/// for a speech or a stage direction. Imported PDFs and photos get one per page, the AI formatting
/// prompt asks for them, and the parser turns each into the `page` of the block that follows.
public nonisolated enum PageMarker {
    /// The marker line for a page.
    public static func line(_ label: String) -> String { "=== Page \(label) ===" }

    /// `===`, `=== 12 ===`, `=== Page 12 ===`, `=== p. 4a ===`, `=== Page iv ===`.
    nonisolated(unsafe) private static let pattern = #/(?i)={3,}\s*(?:(?:page|pg|p)\.?\s*)?([0-9]{1,4}[a-z]?|[ivxlcdm]{1,8})?\s*=*/#

    /// The page a marker line starts, or nil if the line isn't one. A bare `===` (Fountain's page
    /// break, with no number) is the page after the last numbered one.
    static func label(_ line: String, after last: inout Int?) -> String? {
        guard line.hasPrefix("==="), let match = line.wholeMatch(of: pattern) else { return nil }
        if let given = match.1 {
            let label = String(given)
            if let number = Int(label) { last = number }
            return label
        }
        let number = (last ?? 1) + 1
        last = number
        return String(number)
    }

    // MARK: - Printed page numbers

    /// A label for each page of a document, in order: the numbers printed on the pages when they
    /// carry them consistently (so "page 3" of the play is the one the director means, even with a
    /// cover and cast list in front), otherwise simply 1, 2, 3… Pages before printed page 1 get none.
    public static func labels(forPages pages: [String]) -> [String?] {
        // printed number = page index + offset; the offset most pages agree on wins.
        var votes: [Int: Int] = [:]
        for (index, text) in pages.enumerated() {
            for number in Set(printedNumbers(on: text)) { votes[number - index, default: 0] += 1 }
        }
        let best = votes.max { ($0.value, -abs($0.key - 1)) < ($1.value, -abs($1.key - 1)) }
        let offset = best.flatMap { $0.value >= max(2, pages.count * 3 / 10) ? $0.key : nil } ?? 1
        return pages.indices.map { $0 + offset >= 1 ? String($0 + offset) : nil }
    }

    nonisolated(unsafe) private static let bareNumber = #/(?i)(?:page\s*)?(\d{1,4})\.?(?:\s*of\s*\d+)?/#
    nonisolated(unsafe) private static let dashedNumber = #/[-–—]\s*(\d{1,4})\s*[-–—]/#

    /// Numbers that look like page furniture in a page's first or last two lines: "12", "Page 12",
    /// "- 12 -", or a running head ("12 Joking Apart", "Act I Scene 1 3").
    static func printedNumbers(on page: String) -> [Int] {
        let lines = page.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let edges = Set(lines.indices.prefix(2)).union(lines.indices.suffix(2)).sorted()
        return edges.compactMap { i -> Int? in
            let line = lines[i]
            guard line.count <= 48 else { return nil }
            if let m = line.wholeMatch(of: bareNumber) { return Int(m.1) }
            if let m = line.wholeMatch(of: dashedNumber) { return Int(m.1) }
            if let m = line.wholeMatch(of: ParserPatterns.headLeadingNumber) { return Int(m.1) }
            if let m = line.wholeMatch(of: ParserPatterns.headTrailingNumber) { return Int(m.2) }
            return nil
        }
    }

    /// Pages joined into one text, each headed by its marker (pages without a label just follow on).
    public static func join(_ pages: [String]) -> String {
        zip(pages, labels(forPages: pages)).compactMap { text, label -> String? in
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return label.map { line($0) + "\n\n" + text } ?? text
        }.joined(separator: "\n\n")
    }
}
