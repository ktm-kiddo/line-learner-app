import SwiftUI
import LineLearnerCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// Built for watchOS too, as the settings (which the watch shares) remember the choice.

extension AppTheme.Appearance {
    /// Light or dark; nil follows the phone.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// The shared themes (`AppTheme`, in LineLearnerCore) as the iPhone draws them. Each colour
/// follows light and dark by itself, so it's right in whichever appearance is showing.
extension AppTheme {
    /// Behind the script and the library; nil is the system's.
    var page: Color? { color(\.page) }
    /// Rows in the library, a shade off the page; nil is the system's.
    var card: Color? { color(\.card) }
    /// Buttons, switches and the highlight on headings; nil is the system's blue.
    var tint: Color? { color(\.tint) }
    /// The script's type; nil is the system's.
    var fontDesign: Font.Design? {
        switch lettering {
        case .plain: nil
        case .serif: .serif
        case .monospaced: .monospaced
        case .rounded: .rounded
        }
    }

    /// One of the theme's colours, resolving to its light or dark version. (The watch is always dark.)
    private func color(_ part: KeyPath<Palette, RGB?>) -> Color? {
        guard let light = palette(dark: false)[keyPath: part], let dark = palette(dark: true)[keyPath: part] else { return nil }
        return Self.dynamicColor(light: light, dark: dark)
    }

    /// Built outside the main actor: the system may resolve a colour on any thread, and a closure
    /// made on the main actor traps when it's called elsewhere.
    private nonisolated static func dynamicColor(light: RGB, dark: RGB) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
        #elseif os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
        #else
        Color(red: dark.red, green: dark.green, blue: dark.blue)
        #endif
    }
}

extension Color {
    init(_ rgb: AppTheme.RGB) { self.init(red: rgb.red, green: rgb.green, blue: rgb.blue) }
}

#if os(iOS)
import UIKit

extension AppTheme.Appearance {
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
}

extension AppTheme {
    /// Navigation bar titles in the theme's type, as everything under them is (SwiftUI's
    /// `fontDesign` doesn't reach the bar). For bars made from now on, and the ones already up.
    @MainActor func applyToNavigationBars() {
        let design: UIFontDescriptor.SystemDesign? = switch lettering {
        case .plain: nil
        case .serif: .serif
        case .monospaced: .monospaced
        case .rounded: .rounded
        }
        func font(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont? {
            guard let design else { return nil }
            let base = UIFont.preferredFont(forTextStyle: style)
            let weighted = base.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
            return (weighted.withDesign(design)).map { UIFont(descriptor: $0, size: base.pointSize) }
        }
        let title = font(.headline, .semibold).map { [NSAttributedString.Key.font: $0] }
        let large = font(.largeTitle, .bold).map { [NSAttributedString.Key.font: $0] }
        let appearance = UINavigationBar.appearance()
        appearance.titleTextAttributes = title
        appearance.largeTitleTextAttributes = large
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { Self.setFonts(in: window, title: title, large: large) }
        }
    }

    @MainActor private static func setFonts(in view: UIView, title: [NSAttributedString.Key: Any]?, large: [NSAttributedString.Key: Any]?) {
        if let bar = view as? UINavigationBar {
            bar.titleTextAttributes = title
            bar.largeTitleTextAttributes = large
            return
        }
        for subview in view.subviews { setFonts(in: subview, title: title, large: large) }
    }

    /// The phone's own light or dark, whatever the theme has set on the windows.
    @MainActor static var phoneColorScheme: ColorScheme {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first?.screen
        return screen?.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
}
#endif

extension View {
    /// The theme's tint and type. Applied to each sheet as well as the page, so a sheet changes
    /// along with the theme while it's open.
    func themed(_ theme: AppTheme) -> some View {
        tint(theme.tint).fontDesign(theme.fontDesign)
    }

    /// A list or form on the theme's page, as the library is, so a sheet looks like the screen
    /// it came from (and the cream of a theme doesn't give way to the system's grey). Its rows
    /// take `listRowBackground(theme.card)`.
    func themedList(_ theme: AppTheme) -> some View {
        scrollContentBackground(theme.page == nil ? .automatic : .hidden).pageBackground(theme)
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
