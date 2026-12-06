import SwiftUI
import LineLearnerCore

/// One of your lines, word by word: the words you've reached shown, the rest hidden the way
/// you've chosen until you've said them.
struct MaskedLine: View {
    let text: String
    /// How many words, from the start, are shown.
    var reached = 0
    /// Words shown as a prompt.
    var hint: Range<Int>?
    var level: MemoryLevel
    var color: Color
    var fontSize: CGFloat = 17

    var body: some View {
        let words = LineMatcher(line: text).expected
        WordFlow(spacing: fontSize * 0.28, lineSpacing: 3) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                if index < reached {
                    Text(word)
                } else if hint?.contains(index) == true {
                    Text(word)
                        .foregroundStyle(color)
                        .padding(.horizontal, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.22)))
                } else {
                    masked(word)
                }
            }
        }
        .font(.system(size: fontSize))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reached >= words.count || level == .full ? text : "Your line, hidden")
    }

    @ViewBuilder private func masked(_ word: String) -> some View {
        switch level {
        case .full:
            Text(word).foregroundStyle(.primary.opacity(0.55))
        case .firstLetters:
            Text(Prompter.firstLetters(word)).foregroundStyle(.primary.opacity(0.5))
        case .blurred:
            Text(word).foregroundStyle(.primary.opacity(0.75)).blur(radius: fontSize * 0.22)
        case .hidden:
            // Every hidden word is the same size: a word's length is a strong clue to what it is.
            Text(MemoryLevel.hiddenPlaceholder).hidden()
                .background(Capsule().fill(color.opacity(0.3)).padding(.vertical, fontSize * 0.2))
        }
    }
}

/// A line as it's printed: spoken words plain, parentheticals as quiet italics.
struct PrintedLine: View {
    let block: Block
    var fontSize: CGFloat = 17

    var body: some View {
        var text = AttributedString()
        for (i, segment) in block.segments.enumerated() {
            if i > 0 { text += AttributedString(" ") }
            switch segment {
            case .spoken(let s):
                text += AttributedString(s)
            case .parenthetical(let p):
                var run = AttributedString("(\(p))")
                run.font = .system(size: fontSize * 0.9).italic()
                run.foregroundColor = .secondary
                text += run
            }
        }
        return Text(text).font(.system(size: fontSize))
    }
}

/// Who's speaking: their colour and name, small, above the line.
struct SpeakerLabel: View {
    let role: Role?
    var isMine = false

    var body: some View {
        HStack(spacing: 4) {
            Text(role?.name.uppercased() ?? "UNKNOWN")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            if isMine {
                Image(systemName: "theatermasks.fill").font(.system(size: 10))
                    .accessibilityLabel("Your line")
            }
        }
        .foregroundStyle(Theme.ink(for: role))
    }
}

/// Lays words out left-to-right, wrapping like text.
struct WordFlow: Layout {
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height)), proposal: .unspecified)
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                let y = row.y + row.height + lineSpacing
                rows.append(Row(indices: [i], y: y, width: size.width, height: size.height))
                continue
            }
            row.indices.append(i)
            row.width = needed
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
