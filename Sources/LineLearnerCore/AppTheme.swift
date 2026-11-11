import Foundation

/// How the apps look. The first is free; the others come with Greenroom Supporter (see
/// `Supporter`). They change colours and type only: every theme rehearses the same.
///
/// Plain colour values here, the same on every device; each app turns them into its own colours.
public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    /// Follows the device's light or dark appearance.
    case standard
    /// The bare bulb left burning on an empty stage overnight.
    case ghostLight
    /// The stage manager's copy of the script: cream paper, typeset.
    case promptBook
    /// The house curtain: deep red and gold.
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
        case .standard: "Light or dark, as your device is set."
        case .ghostLight: "A dark stage and one warm bulb."
        case .promptBook: "Cream paper and printed type."
        case .curtainUp: "Red velvet and gold."
        }
    }

    public var isFree: Bool { self == .standard }

    /// The theme to draw: the chosen one, if it's free or you're a supporter.
    public static func shown(_ chosen: AppTheme, isSupporter: Bool) -> AppTheme {
        chosen.isFree || isSupporter ? chosen : .standard
    }

    public enum Appearance: Sendable { case system, light, dark }

    public var appearance: Appearance {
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

    /// Behind everything; nil is the system's.
    public var pageRGB: RGB? {
        switch self {
        case .standard: nil
        case .ghostLight: RGB(0.04, 0.04, 0.06)
        case .promptBook: RGB(0.97, 0.94, 0.86)
        case .curtainUp: RGB(0.17, 0.02, 0.05)
        }
    }

    /// Rows, and the Mac's sheet of script, a shade off the page; nil is the system's.
    public var cardRGB: RGB? {
        switch self {
        case .standard: nil
        case .ghostLight: RGB(0.10, 0.10, 0.13)
        case .promptBook: RGB(0.99, 0.97, 0.92)
        case .curtainUp: RGB(0.25, 0.04, 0.08)
        }
    }

    /// Buttons, switches and highlights; nil is the system's accent colour.
    public var tintRGB: RGB? {
        switch self {
        case .standard: nil
        case .ghostLight: RGB(1.00, 0.78, 0.36)
        case .promptBook: RGB(0.56, 0.24, 0.10)
        case .curtainUp: RGB(0.93, 0.76, 0.38)
        }
    }

    /// Set in a serif, like a printed script.
    public var isSerif: Bool { self == .promptBook }
}
