import SwiftUI
import LineLearnerCore

// Built for watchOS too, as the settings (which the watch shares) remember the choice.

/// The shared themes (`AppTheme`, in LineLearnerCore) as the iPhone draws them.
extension AppTheme {
    /// Light or dark; nil follows the phone.
    var colorScheme: ColorScheme? {
        switch appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Behind the script and the library; nil is the system's.
    var page: Color? { pageRGB.map(Color.init) }
    /// Rows in the library, a shade off the page; nil is the system's.
    var card: Color? { cardRGB.map(Color.init) }
    /// Buttons, switches and the highlight on headings; nil is the system's blue.
    var tint: Color? { tintRGB.map(Color.init) }
    /// The script's type; nil is the system's.
    var fontDesign: Font.Design? { isSerif ? .serif : nil }
}

extension Color {
    init(_ rgb: AppTheme.RGB) { self.init(red: rgb.red, green: rgb.green, blue: rgb.blue) }
}

#if os(iOS)
import UIKit

extension AppTheme {
    /// Sets light or dark on the app's windows, and with them every sheet already open over the
    /// page. (SwiftUI's `preferredColorScheme` leaves an open sheet as it was, and doesn't always
    /// go back to following the phone.)
    @MainActor func applyToWindows() {
        let style: UIUserInterfaceStyle = switch colorScheme {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }

    /// The phone's own light or dark, whatever the theme has set on the windows.
    @MainActor static var phoneColorScheme: ColorScheme {
        UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
}
#endif

extension View {
    /// The theme's tint and type. Applied to each sheet as well as the page, so a sheet changes
    /// along with the theme while it's open.
    func themed(_ theme: AppTheme) -> some View {
        tint(theme.tint).fontDesign(theme.fontDesign)
    }

    /// The theme's page colour behind a screen, out to the edges.
    @ViewBuilder func pageBackground(_ theme: AppTheme) -> some View {
        if let page = theme.page {
            background(page.ignoresSafeArea())
        } else {
            self
        }
    }
}
