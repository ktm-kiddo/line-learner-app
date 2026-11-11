import AppKit
import SwiftUI
import LineLearnerCore

/// The shared themes (`AppTheme`, in LineLearnerCore) as the Mac draws them: the theme's page
/// colour is the canvas, and its card colour the sheet of script that sits on it.
extension AppTheme {
    /// Light or dark for the whole app (every window, Settings too); nil follows the Mac.
    var nsAppearance: NSAppearance? {
        switch appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Sets light or dark on the app, which every open window follows at once.
    @MainActor func apply() {
        NSApp.appearance = nsAppearance
    }

    /// Behind the page; nil is the system's.
    var canvas: Color? { pageRGB.map(Color.init) }
    /// The sheet of script, and the cast panel; nil is the system's.
    var paper: Color? { cardRGB.map(Color.init) }
    /// Buttons, switches and highlights; nil is the system accent colour.
    var tint: Color? { tintRGB.map(Color.init) }
    var fontDesign: Font.Design? { isSerif ? .serif : nil }

    /// The Mac's own light or dark, whatever the theme has set on the app.
    static var macIsDark: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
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
