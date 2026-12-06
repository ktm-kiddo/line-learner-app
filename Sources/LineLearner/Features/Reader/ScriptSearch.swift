import SwiftUI
import LineLearnerCore

/// Finds lines by what's said in them. Picking one scrolls there, lights it up and moves the
/// rehearsal cursor to it, so Play starts from that line.
struct ScriptSearch: View {
    @Environment(AppModel.self) private var model
    let script: Script
    var close: () -> Void
    @State private var selection = 0
    @FocusState private var fieldFocused: Bool
    /// The results' height, measured: a scroll view in a popover has no height of its own, so
    /// unsized it shrank to a sliver that cut the first result in half.
    @State private var resultsHeight: CGFloat = 0

    struct Match: Identifiable {
        var id: UUID { block.id }
        var block: Block
        var speaker: Role?
        var snippet: AttributedString
    }

    private var query: String { model.findQuery }

    var body: some View {
        @Bindable var model = model
        let matches = Self.matches(for: query, in: script)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a line", text: $model.findQuery)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($fieldFocused)
                    .onSubmit { choose(matches) }
                    .onKeyPress(.downArrow) { selection = min(selection + 1, max(0, matches.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
                if !query.isEmpty {
                    Text(matches.count == 1 ? "1 line" : "\(matches.count) lines")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            Divider()
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                hint("Type a few words from any line, or a character's name.")
            } else if matches.isEmpty {
                hint("No lines match “\(query)”.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                                row(match, selected: index == selection)
                                    .onTapGesture { selection = index; choose(matches) }
                            }
                        }
                        .padding(6)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultsHeight = $0 }
                    }
                    // Until measured, a guess of about one two-line row per result.
                    .frame(height: min(380, resultsHeight > 0 ? resultsHeight : CGFloat(matches.count) * 52 + 12))
                    .onChange(of: selection) { _, index in if matches.indices.contains(index) { proxy.scrollTo(matches[index].id) } }
                }
            }
        }
        .frame(width: 440)
        .onAppear { fieldFocused = true; selection = 0 }
        .onChange(of: query) { _, _ in selection = 0 }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
    }

    private func row(_ match: Match, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(match.speaker?.displayName ?? match.block.kind.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(match.speaker.map { Theme.color(for: $0) } ?? .secondary)
            Text(match.snippet).font(.callout).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear)))
        .contentShape(Rectangle())
    }

    private func choose(_ matches: [Match]) {
        guard matches.indices.contains(selection) else { return }
        model.goToBlock(matches[selection].block.id, in: script)
        close()
    }

    // MARK: Matching

    /// Lines containing the words typed, ignoring case, accents and curly-vs-straight quotes.
    /// The exact phrase ranks first; otherwise every word must appear somewhere in the line (or be
    /// the speaker's name, so "oliver window" finds Oliver's line about the window).
    static func matches(for query: String, in script: Script) -> [Match] {
        let q = fold(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let words = q.split(separator: " ").map(String.init)
        var exact: [Match] = [], loose: [Match] = []
        for block in script.blocks where block.kind != .transition {
            let text = block.plainText
            let folded = fold(text)
            let speaker = script.character(block.characterID)
            let name = speaker.map { fold($0.name) } ?? ""
            if let range = folded.range(of: q) {
                exact.append(Match(block: block, speaker: speaker, snippet: snippet(text, folded: folded, match: range)))
            } else if words.allSatisfy({ folded.contains($0) || name.contains($0) }) {
                let first = words.lazy.compactMap { folded.range(of: $0) }.first
                loose.append(Match(block: block, speaker: speaker, snippet: snippet(text, folded: folded, match: first)))
            }
        }
        return exact + loose
    }

    /// Lowercased, accent-free, straight quotes. Keeps one character per character, so positions
    /// in the folded text are positions in the original.
    static func fold(_ text: String) -> String {
        String(text.map { c -> Character in
            switch c {
            case "’", "‘", "ʼ": return "'"
            case "“", "”": return "\""
            case "\n": return " "
            default:
                let s = String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                return s.count == 1 ? Character(s) : c
            }
        })
    }

    /// The line, starting a little before the match when it's far in, with the match in bold.
    static func snippet(_ text: String, folded: String, match: Range<String.Index>?) -> AttributedString {
        guard let match, folded.count == text.count else { return AttributedString(text) }
        let start = folded.distance(from: folded.startIndex, to: match.lowerBound)
        let length = folded.distance(from: match.lowerBound, to: match.upperBound)
        var lead = max(0, start - 40)
        // Start on a word, not halfway through one.
        if lead > 0, let space = text.dropFirst(lead).prefix(start - lead).firstIndex(of: " ") {
            lead = text.distance(from: text.startIndex, to: space) + 1
        }
        let shown = String(text.dropFirst(lead))
        var result = AttributedString((lead > 0 ? "…" : "") + shown)
        let offset = (lead > 0 ? 1 : 0) + (start - lead)
        let chars = result.characters
        if let lower = chars.index(chars.startIndex, offsetBy: offset, limitedBy: chars.endIndex),
           let upper = chars.index(lower, offsetBy: length, limitedBy: chars.endIndex) {
            result[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            result[lower..<upper].backgroundColor = Color.yellow.opacity(0.35)
        }
        return result
    }
}
