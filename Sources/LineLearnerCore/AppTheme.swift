import Foundation

/// How the apps look. All free. They change colours and type only: every theme rehearses the same.
///
/// Plain colour values here, the same on every device; each app turns them into its own colours.
public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    /// Follows the device's light or dark appearance.
    case standard
    /// A typed script on onion-skin paper, in ribbon ink.
    case typewriter
    /// The stage manager's copy of the script: cream paper, typeset.
    case promptBook
    /// The programme handed out at the door: warm paper, coral, round type.
    case playbill

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "Greenroom"
        case .typewriter: "Typewriter"
        case .promptBook: "Prompt Book"
        case .playbill: "Playbill"
        }
    }

    public var summary: String {
        switch self {
        case .standard: "The system's own colours."
        case .typewriter: "Onion-skin paper and ribbon ink."
        case .promptBook: "Paper and printed type."
        case .playbill: "Warm, round and friendly."
        }
    }

    /// The theme saved under `rawValue`, including ones since retired, which become the nearest
    /// theme still here: Ghost Light's warm amber is closest to Prompt Book, Curtain Up's warm
    /// red to Playbill.
    public init?(saved rawValue: String) {
        switch rawValue {
        case "ghostLight": self = .promptBook
        case "curtainUp": self = .playbill
        default: self.init(rawValue: rawValue)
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

    /// How the theme saved under `rawValue` looked before the appearance could be chosen, so it
    /// looks the same until it's changed: the dark themes (since retired) dark, the paper one
    /// light, the standard one as the device is. Themes added since then follow the device.
    public static func formerAppearance(saved rawValue: String) -> Appearance {
        switch rawValue {
        case "ghostLight", "curtainUp": .dark
        case "promptBook": .light
        default: .system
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
        // Onion-skin paper and blue-black ribbon ink, or the same ink's blue on a dark desk.
        case (.typewriter, false):
            Palette(page: RGB(0.949, 0.937, 0.910), card: RGB(1.000, 0.992, 0.973), tint: RGB(0.169, 0.298, 0.494))
        case (.typewriter, true):
            Palette(page: RGB(0.082, 0.090, 0.106), card: RGB(0.122, 0.133, 0.157), tint: RGB(0.561, 0.702, 0.910))
        // The stage manager's copy: cream paper, or neutral charcoal with the paper's cream as accent.
        case (.promptBook, false):
            Palette(page: RGB(0.945, 0.930, 0.900), card: RGB(0.985, 0.978, 0.962), tint: RGB(0.47, 0.31, 0.22))
        case (.promptBook, true):
            Palette(page: RGB(0.090, 0.090, 0.090), card: RGB(0.133, 0.129, 0.129), tint: RGB(0.937, 0.886, 0.776))
        // A programme: warm paper with coral, or soft graphite with a warmer coral.
        case (.playbill, false):
            Palette(page: RGB(0.980, 0.945, 0.906), card: RGB(1.000, 0.992, 0.980), tint: RGB(0.788, 0.310, 0.180))
        case (.playbill, true):
            Palette(page: RGB(0.110, 0.110, 0.122), card: RGB(0.153, 0.153, 0.169), tint: RGB(1.000, 0.498, 0.420))
        }
    }

    /// The typeface's style: plain, typeset, typewritten or rounded. Each app turns it into its own.
    public enum Lettering: Sendable { case plain, serif, monospaced, rounded }

    public var lettering: Lettering {
        switch self {
        case .standard: .plain
        case .typewriter: .monospaced
        case .promptBook: .serif
        case .playbill: .rounded
        }
    }
}
