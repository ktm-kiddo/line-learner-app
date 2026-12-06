import Foundation

/// How the apps look. All free. They change colours and type only: every theme rehearses the same.
///
/// Plain colour values here, the same on every device; each app turns them into its own colours.
public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    /// Follows the device's light or dark appearance.
    case standard
    /// The bare bulb left burning on an empty stage overnight.
    case ghostLight
    /// The stage manager's copy of the script: cream paper, typeset.
    case promptBook
    /// The house curtain in the dark before it rises: a muted, warm near-black with brass.
    case curtainUp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "Greenroom"
        case .ghostLight: "Ghost Light"
        case .promptBook: "Prompt Book"
        case .curtainUp: "Curtain Up"
        }
    }

    public var summary: String {
        switch self {
        case .standard: "The system's own colours."
        case .ghostLight: "A bare stage and one warm bulb."
        case .promptBook: "Paper and printed type."
        case .curtainUp: "Velvet and brass."
        }
    }

    /// Light, dark, or as the device is set: chosen apart from the theme, and every theme has both.
    public enum Appearance: String, CaseIterable, Identifiable, Sendable {
        case system, light, dark

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }
    }

    /// How the theme looked before the appearance could be chosen, so it looks the same until
    /// it's changed: the dark themes dark, the paper one light, the standard one as the device is.
    public var formerAppearance: Appearance {
        switch self {
        case .standard: .system
        case .ghostLight, .curtainUp: .dark
        case .promptBook: .light
        }
    }

    /// An sRGB colour, 0...1.
    public struct RGB: Hashable, Sendable {
        public var red, green, blue: Double
        public init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }
    }

    /// A theme's colours in light or dark. Nil is the system's own.
    public struct Palette: Hashable, Sendable {
        /// Behind everything.
        public var page: RGB?
        /// Rows, and the Mac's sheet of script, a shade off the page.
        public var card: RGB?
        /// Buttons, switches and highlights.
        public var tint: RGB?
    }

    /// The theme's colours in light (`dark == false`) or dark.
    public func palette(dark: Bool) -> Palette {
        switch (self, dark) {
        case (.standard, _):
            Palette()
        // A bare stage lit by one warm bulb: dark, or bright with the bulb's amber.
        case (.ghostLight, true):
            Palette(page: RGB(0.078, 0.078, 0.078), card: RGB(0.128, 0.127, 0.124), tint: RGB(0.96, 0.80, 0.54))
        case (.ghostLight, false):
            Palette(page: RGB(0.952, 0.942, 0.922), card: RGB(0.992, 0.988, 0.978), tint: RGB(0.70, 0.48, 0.14))
        // The stage manager's copy: cream paper, or the same type on dark, aged paper.
        case (.promptBook, false):
            Palette(page: RGB(0.945, 0.930, 0.900), card: RGB(0.985, 0.978, 0.962), tint: RGB(0.47, 0.31, 0.22))
        case (.promptBook, true):
            Palette(page: RGB(0.110, 0.098, 0.086), card: RGB(0.158, 0.142, 0.126), tint: RGB(0.82, 0.66, 0.50))
        // The house curtain: dark velvet with brass, or a lit house with deep red velvet.
        case (.curtainUp, true):
            Palette(page: RGB(0.128, 0.082, 0.090), card: RGB(0.180, 0.122, 0.132), tint: RGB(0.84, 0.69, 0.48))
        case (.curtainUp, false):
            Palette(page: RGB(0.962, 0.936, 0.930), card: RGB(0.994, 0.982, 0.979), tint: RGB(0.60, 0.14, 0.19))
        }
    }

    /// Set in a serif, like a printed script.
    public var isSerif: Bool { self == .promptBook }
}
