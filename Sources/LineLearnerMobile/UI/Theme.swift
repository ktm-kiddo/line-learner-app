#if !os(watchOS)
import SwiftUI
import LineLearnerCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The Mac app's visual language, sized for a phone: one vivid colour per character, the script
/// as a clean page, and glass controls that stay out of the way of the words.
enum Theme {
    /// Curated, high-contrast character hues, the same as on the Mac, so a character is the same
    /// colour on both.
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
    /// Nonisolated, as is its provider closure: SwiftUI resolves colours on its async render
    /// thread mid-animation, and a main-actor closure traps there.
    nonisolated static func adaptive(_ r: Double, _ g: Double, _ b: Double) -> Color {
        #if os(iOS)
        return Color(uiColor: UIColor { @Sendable traits in
            let (rr, gg, bb) = resolved(r, g, b, dark: traits.userInterfaceStyle == .dark)
            return UIColor(red: rr, green: gg, blue: bb, alpha: 1)
        })
        #else
        return Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            let (rr, gg, bb) = resolved(r, g, b, dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            return NSColor(srgbRed: rr, green: gg, blue: bb, alpha: 1)
        })
        #endif
    }

    /// Called by the system whenever it draws the colour, on any thread.
    nonisolated static func resolved(_ r: Double, _ g: Double, _ b: Double, dark: Bool) -> (Double, Double, Double) {
        var (rr, gg, bb) = (r, g, b)
        if !dark {
            while contrastOnWhite(rr, gg, bb) < 4.5 { rr *= 0.95; gg *= 0.95; bb *= 0.95 }
        }
        return (rr, gg, bb)
    }

    nonisolated static func contrastOnWhite(_ r: Double, _ g: Double, _ b: Double) -> Double {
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
            .accessibilityLabel(character?.displayName ?? "No character")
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

/// "1 line", "3 lines", "0 scenes".
func counted(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(n) \(n == 1 ? singular : plural ?? singular + "s")"
}

// MARK: - Platform

extension View {
    /// A compact title in the navigation bar (iOS only; the macOS build is for compiling and tests).
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

extension ToolbarItemPlacement {
    static var trailingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }
}

enum Screen {
    /// "iPhone" or "iPad", for what the app says about the device it's on.
    static var deviceName: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        "iPhone"
        #endif
    }

    /// An iPad can't pair with an Apple Watch, so it doesn't offer the watch app.
    static var hasAppleWatch: Bool { deviceName == "iPhone" }

    /// Keeps the screen on while rehearsing: you're listening and talking, not touching it.
    static func keepAwake(_ on: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    /// Not on screen: behind another app, or woken by the watch without ever being opened.
    static var isInBackground: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState == .background
        #else
        false
        #endif
    }
}
#endif
