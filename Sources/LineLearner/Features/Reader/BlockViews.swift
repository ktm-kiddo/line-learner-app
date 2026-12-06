import SwiftUI
import LineLearnerCore

/// Everything a block needs to know about the rehearsal to draw itself.
struct BlockContext {
    var isCurrent = false
    var isMine = false
    var mode: RehearsalMode = .listen
    var memory: MemoryLevel = .full
    var isRevealed = false
    /// Live or final alignment for this block (only for the actor's lines).
    var match: LineMatcher.Result?
    var hintRange: Range<Int>?
    var isListening = false
    var scale: Double = 1
    var showConfidence = true
}

// MARK: - Block router

struct BlockView: View {
    let block: Block
    let role: Role?
    let context: BlockContext

    var body: some View {
        switch block.kind {
        case .sceneHeading:
            Text(block.plainText.uppercased())
                .font(.system(size: 26 * context.scale, weight: .bold))
                .tracking(0.3)
                .foregroundStyle(.primary.opacity(0.85))
                .padding(.top, 26)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .background(context.isCurrent ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear))
        case .transition:
            Text(block.plainText.uppercased())
                .font(.system(size: 14 * context.scale, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
                .background(context.isCurrent ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.clear))
        case .direction:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if StageBusiness.isTiming(block.plainText) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 15 * context.scale))
                        .help("Held as a silent pause during rehearsal")
                }
                Text(block.plainText)
            }
                .font(.system(size: 19 * context.scale).italic())
                .foregroundStyle(.secondary)
                .lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(context.isCurrent ? AnyShapeStyle(Theme.narrator.opacity(0.10)) : AnyShapeStyle(.clear))
                .overlay(alignment: .leading) {
                    if context.isCurrent { Rectangle().fill(Theme.narrator).frame(width: 4) }
                }
        case .dialogue:
            DialogueView(block: block, role: role, context: context)
        }
    }
}

// MARK: - Dialogue

struct DialogueView: View {
    let block: Block
    let role: Role?
    let context: BlockContext

    private var color: Color { Theme.color(for: role) }

    /// Masking only applies while performing, to the actor's own lines, until revealed.
    private var masked: Bool {
        context.isMine && context.mode == .perform && context.memory != .full && !context.isRevealed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(role?.name.uppercased() ?? "UNKNOWN")
                    .font(.system(size: 15 * context.scale, weight: .semibold))
                    .foregroundStyle(color)
                if context.isMine {
                    Image(systemName: "theatermasks.fill")
                        .font(.system(size: 11 * context.scale))
                        .foregroundStyle(color.opacity(0.8))
                        .help("Your line")
                }
                Spacer(minLength: 0)
                badges
            }
            lineBody
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .overlay(alignment: .leading) {
            if context.isCurrent { Rectangle().fill(color).frame(width: 4) }
        }
        .animation(.smooth(duration: 0.25), value: context.isCurrent)
    }

    private var background: some ShapeStyle {
        if context.isCurrent { return AnyShapeStyle(color.opacity(context.isListening ? 0.16 : 0.24)) }
        if context.isMine { return AnyShapeStyle(color.opacity(0.07)) }
        return AnyShapeStyle(.clear)
    }

    @ViewBuilder private var badges: some View {
        if context.showConfidence, block.confidence < ScriptParser.reviewThreshold {
            Image(systemName: "questionmark.circle.fill")
                .foregroundStyle(Theme.warning)
                .help("Greenroom isn't sure about this block. Right-click to fix its type or speaker.")
        }
    }

    @ViewBuilder private var lineBody: some View {
        let size = 24 * context.scale
        if context.isMine && context.mode == .perform && (context.match != nil || masked) {
            PerformedLine(block: block, context: context, color: color, fontSize: size, masked: masked)
        } else {
            // Not selectable: a click on the words acts like a click anywhere on the line (play
            // from here; double-click to edit), instead of selecting a word. Copy is in the line's menu.
            styledText(size: size)
                .lineSpacing(6)
        }
    }

    /// Spoken words in full weight, parentheticals as quiet italics — like the printed page.
    private func styledText(size: CGFloat) -> Text {
        var text = AttributedString()
        for (i, segment) in block.segments.enumerated() {
            if i > 0 { text += AttributedString(" ") }
            switch segment {
            case .spoken(let s):
                var run = AttributedString(s)
                run.font = .system(size: size)
                run.foregroundColor = .primary
                text += run
            case .parenthetical(let p):
                var run = AttributedString("(\(p))")
                run.font = .system(size: size).italic()
                run.foregroundColor = .secondary
                text += run
            }
        }
        return Text(text)
    }
}

// MARK: - The actor's line, word by word

/// Shows each word in the state the actor has reached: pending words are masked to the chosen
/// memory level, and reveal themselves (with a little spring) as they're spoken.
struct PerformedLine: View {
    let block: Block
    let context: BlockContext
    let color: Color
    let fontSize: CGFloat
    let masked: Bool

    var body: some View {
        let words = context.match?.words ?? LineMatcher(line: block.spokenText).expected.enumerated().map {
            LineMatcher.Word(id: $0.offset, display: $0.element, status: .pending)
        }
        VStack(alignment: .leading, spacing: 8) {
            if !block.parentheticals.isEmpty {
                Text("(\(block.parentheticals.joined(separator: "; ")))")
                    .font(.system(size: fontSize * 0.8).italic())
                    .foregroundStyle(.secondary)
            }
            WordFlow(spacing: fontSize * 0.28, lineSpacing: 8) {
                ForEach(words) { word in
                    WordView(word: word, level: masked ? context.memory : .full, isHinted: context.hintRange?.contains(word.id) == true,
                             color: color, fontSize: fontSize)
                }
            }
            if let extras = context.match?.extraWords, !extras.isEmpty, !context.isListening {
                Text("Also heard: " + extras.joined(separator: " "))
                    .font(.system(size: fontSize * 0.55))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct WordView: View {
    let word: LineMatcher.Word
    let level: MemoryLevel
    let isHinted: Bool
    let color: Color
    let fontSize: CGFloat

    var body: some View {
        content
            .font(.system(size: fontSize))
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: word.status)
            .help(helpText)
    }

    @ViewBuilder private var content: some View {
        switch word.status {
        case .matched:
            Text(word.display).foregroundStyle(.primary)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        case .close:
            Text(word.display).foregroundStyle(.primary)
                .underline(pattern: .dot, color: .orange)
        case .unclear:
            Text(word.display).foregroundStyle(.primary)
                .underline(pattern: .dot, color: .secondary)
        case .substituted(let heard):
            VStack(spacing: 0) {
                Text(word.display).foregroundStyle(.red)
                Text(heard).font(.system(size: fontSize * 0.45)).foregroundStyle(.red.opacity(0.7)).strikethrough()
            }
        case .missed:
            Text(word.display).foregroundStyle(.red).underline(color: .red.opacity(0.6))
        case .pending:
            if isHinted {
                Text(word.display)
                    .foregroundStyle(color)
                    .padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.15)))
            } else {
                masked
            }
        }
    }

    @ViewBuilder private var masked: some View {
        switch level {
        case .full:
            Text(word.display).foregroundStyle(.primary.opacity(0.45))
        case .firstLetters:
            Text(Prompter.firstLetters(word.display)).foregroundStyle(.primary.opacity(0.4)).monospaced(false)
        case .blurred:
            Text(word.display).foregroundStyle(.primary.opacity(0.7)).blur(radius: fontSize * 0.22)
        case .hidden:
            // Every hidden word is the same size: a word's length is a strong clue to what it is.
            Text(MemoryLevel.hiddenPlaceholder).hidden()
                .background(Capsule().fill(color.opacity(0.18)).padding(.vertical, fontSize * 0.18))
        }
    }

    private var helpText: String {
        switch word.status {
        case .close(let heard): "Heard “\(heard)” — close enough"
        case .unclear: "Didn't catch this one — small words get the benefit of the doubt"
        case .substituted(let heard): "You said “\(heard)”"
        case .missed: "Missed"
        default: ""
        }
    }
}

// MARK: - Flow layout

/// Lays words out left-to-right, wrapping like text.
struct WordFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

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
