import AppKit
import SwiftUI
import LineLearnerCore

/// Visual language: a paper-white script page floating on a soft canvas, one vivid colour per
/// character, and glass controls that stay out of the way of the words.
enum Theme {
    /// Curated, high-contrast character hues. Ordered so the leads get the most distinct colours.
    static let characterColors: [Color] = [
        adaptive(0.55, 0.27, 0.93), // violet
        adaptive(0.06, 0.60, 0.56), // teal
        adaptive(0.95, 0.48, 0.12), // orange
        adaptive(0.89, 0.20, 0.52), // magenta
        adaptive(0.16, 0.45, 0.93), // blue
        adaptive(0.30, 0.66, 0.24), // green
        adaptive(0.85, 0.63, 0.05), // amber
        adaptive(0.85, 0.22, 0.20), // red
        adaptive(0.36, 0.35, 0.84), // indigo
        adaptive(0.12, 0.70, 0.80), // cyan
        adaptive(0.62, 0.42, 0.28), // brown
        adaptive(0.55, 0.60, 0.20), // olive
    ]

    /// A hue as-is on dark backgrounds, and darkened on light ones just enough to read as text on
    /// white (WCAG 4.5:1), since names, chips and the go-green are all drawn as text too.
    static func adaptive(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            var (rr, gg, bb) = (r, g, b)
            if !dark {
                while contrastOnWhite(rr, gg, bb) < 4.5 { rr *= 0.95; gg *= 0.95; bb *= 0.95 }
            }
            return NSColor(srgbRed: rr, green: gg, blue: bb, alpha: 1)
        })
    }

    static func contrastOnWhite(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return 1.05 / (luminance + 0.05)
    }

    static func color(forIndex index: Int) -> Color {
        characterColors[((index % characterColors.count) + characterColors.count) % characterColors.count]
    }

    static func color(for character: Role?) -> Color {
        guard let character else { return .secondary }
        return color(forIndex: character.colorIndex)
    }

    static let narrator = Color.gray
    static let go = adaptive(0.20, 0.72, 0.45)
    static let listening = Color(red: 0.36, green: 0.35, blue: 0.95)
    static let warning = Color.orange

    static let pageMaxWidth: CGFloat = 780

}

// MARK: - Canvas & page

struct CanvasBackground: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        if let canvas = theme.canvas {
            Rectangle().fill(canvas).ignoresSafeArea()
        } else {
            Rectangle().fill(.background.secondary).ignoresSafeArea()
        }
    }
}

extension View {
    /// The "sheet of paper" the script sits on.
    func pageStyle() -> some View {
        background { PageSheet() }
    }
}

/// The sheet of paper itself: white (or dark), or the theme's paper.
private struct PageSheet: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Group {
            if let paper = theme.paper { shape.fill(paper) } else { shape.fill(.background) }
        }
        .shadow(color: .black.opacity(0.06), radius: 18, y: 6)
    }
}

// MARK: - Reusable controls

/// A circular icon button, sized to sit with the rehearsal bar's other controls.
struct CircleButton: View {
    var systemImage: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(Circle().fill(.quaternary.opacity(0.6)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Initials in a thin coloured ring — how characters appear throughout the app.
/// `onColor` draws it in white, for when it sits on the character's own colour (a selected chip).
struct CharacterAvatar: View {
    var character: Role?
    var size: CGFloat = 28
    var onColor = false
    var body: some View {
        let color = onColor ? Color.white : Theme.color(for: character)
        let initials = character?.initials ?? "?"
        Text(initials)
            .font(.system(size: size * (initials.count > 1 ? 0.37 : 0.42), weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(color, lineWidth: max(1.25, size * 0.065)))
            .accessibilityLabel(character?.name ?? "No character")
    }
}

/// A live microphone level meter: a row of capsules that bounce with the voice.
struct LevelMeter: View {
    var level: Double // 0...1
    var bars = 11
    var color: Color = .white

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<bars, id: \.self) { i in
                let centre = Double(bars - 1) / 2
                let falloff = 1 - abs(Double(i) - centre) / (centre + 1)
                let h = 4 + 20 * max(0.08, min(1, level * 1.6 * falloff + 0.08 * sin(Double(i) * 1.7)))
                Capsule().fill(color).frame(width: 3, height: h)
            }
        }
        .frame(height: 24)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

struct Chip: View {
    var text: String
    var color: Color
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

/// "1 line", "3 lines", "0 scenes".
func counted(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(n) \(n == 1 ? singular : plural ?? singular + "s")"
}

/// "4.7 GB", "212 KB".
nonisolated func fileSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

/// A cost estimate in dollars: "Under 1¢", "About $0.42".
func estimatedDollars(_ cost: Double) -> String {
    cost < 0.01 ? "Under 1¢" : String(format: "About $%.2f", cost)
}

extension Binding {
    /// For a sheet or dialog shown while an optional holds a value: dismissing it clears the value.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}
