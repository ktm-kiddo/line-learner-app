import AppKit
import SwiftUI
import LineLearnerCore

/// Light, dark or the Mac's own, for the whole app (every window, Settings too).
extension AppTheme.Appearance {
    /// Nil follows the Mac.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Sets it on the app, which every open window follows at once.
    @MainActor func apply() {
        NSApp.appearance = nsAppearance
    }

    /// Whether it comes out dark on this Mac as it's set now.
    var isDark: Bool { self == .dark || (self == .system && AppTheme.macIsDark) }
}

/// The shared themes (`AppTheme`, in LineLearnerCore) as the Mac draws them: the theme's page
/// colour is the canvas, and its card colour the sheet of script that sits on it. Each colour
/// follows light and dark by itself, so it's right in whichever appearance is showing.
extension AppTheme {
    /// Behind the page; nil is the system's.
    var canvas: Color? { color(\.page) }
    /// The sheet of script, and the cast panel; nil is the system's.
    var paper: Color? { color(\.card) }
    /// Buttons, switches and highlights; nil is the system accent colour.
    var tint: Color? { color(\.tint) }
    var fontDesign: Font.Design? {
        switch lettering {
        case .plain: nil
        case .serif: .serif
        case .monospaced: .monospaced
        case .rounded: .rounded
        }
    }

    /// The Mac's own light or dark, whatever the app has been set to.
    static var macIsDark: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    /// One of the theme's colours, as a colour that resolves to its light or dark version.
    private func color(_ part: KeyPath<Palette, RGB?>) -> Color? {
        guard let light = palette(dark: false)[keyPath: part], let dark = palette(dark: true)[keyPath: part] else { return nil }
        return Color(nsColor: Self.dynamicColor(light: light, dark: dark))
    }

    /// Built outside the main actor: AppKit may resolve a colour on any thread, and a closure made
    /// on the main actor traps when it's called elsewhere.
    private nonisolated static func dynamicColor(light: RGB, dark: RGB) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        }
    }
}

extension Color {
    init(_ rgb: AppTheme.RGB) { self.init(red: rgb.red, green: rgb.green, blue: rgb.blue) }
}

extension EnvironmentValues {
    /// The theme on screen, for the backgrounds that draw it.
    @Entry var appTheme: AppTheme = .standard
}

extension View {
    /// The theme's tint, type and backgrounds, for a window's content.
    func themed(_ theme: AppTheme) -> some View {
        tint(theme.tint).fontDesign(theme.fontDesign).environment(\.appTheme, theme)
    }
}

/// The cast panel's background: the theme's paper, or the system's.
struct PaperBackground: View {
    @Environment(\.appTheme) private var theme
    var body: some View {
        if let paper = theme.paper { Rectangle().fill(paper) } else { Rectangle().fill(.background) }
    }
}
