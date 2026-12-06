import SwiftUI
import LineLearnerCore
#if os(watchOS)
import WatchKit
#endif

/// The iPhone app's look on a watch face: the same colour for each character, on black.
enum Theme {
    /// The same hues, in the same order, as on the Mac and iPhone. (The watch is always dark, so
    /// they're used as they are.)
    static let characterColors: [Color] = [
        Color(red: 0.55, green: 0.27, blue: 0.93), // violet
        Color(red: 0.06, green: 0.60, blue: 0.56), // teal
        Color(red: 0.95, green: 0.48, blue: 0.12), // orange
        Color(red: 0.89, green: 0.20, blue: 0.52), // magenta
        Color(red: 0.16, green: 0.45, blue: 0.93), // blue
        Color(red: 0.30, green: 0.66, blue: 0.24), // green
        Color(red: 0.85, green: 0.63, blue: 0.05), // amber
        Color(red: 0.85, green: 0.22, blue: 0.20), // red
        Color(red: 0.36, green: 0.35, blue: 0.84), // indigo
        Color(red: 0.12, green: 0.70, blue: 0.80), // cyan
        Color(red: 0.62, green: 0.42, blue: 0.28), // brown
        Color(red: 0.55, green: 0.60, blue: 0.20), // olive
    ]

    static func color(for character: Role?) -> Color {
        guard let character else { return .gray }
        let count = characterColors.count
        return characterColors[((character.colorIndex % count) + count) % count]
    }

    /// A character's colour as text on black: the darker hues lifted until they read.
    static func ink(for character: Role?) -> Color {
        color(for: character).mix(with: .white, by: 0.35)
    }

    /// The app's own colour: the violet of its icon, lightened to read on black.
    static let accent = Color(red: 0.68, green: 0.48, blue: 1.0)
    static let go = Color(red: 0.20, green: 0.72, blue: 0.45)
    static let listening = Color(red: 0.36, green: 0.35, blue: 0.95)
    static let again = Color(red: 0.95, green: 0.42, blue: 0.36)
}

/// Initials in a thin coloured ring — how characters appear throughout the app.
struct CharacterAvatar: View {
    var character: Role?
    var size: CGFloat = 24
    var body: some View {
        let initials = character?.initials ?? "?"
        Text(initials)
            .font(.system(size: size * (initials.count > 1 ? 0.37 : 0.42), weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.ink(for: character))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Theme.color(for: character), lineWidth: max(1.25, size * 0.065)))
            .accessibilityLabel(character?.displayName ?? "No character")
    }
}

/// Taps on the wrist: you're often looking away from the watch, at a scene partner or the page.
enum Haptic {
    case tap, yourTurn, gotIt, again, finished

    func play() {
        #if os(watchOS)
        let kind: WKHapticType = switch self {
        case .tap: .click
        case .yourTurn: .start
        case .gotIt: .success
        case .again: .retry
        case .finished: .notification
        }
        WKInterfaceDevice.current().play(kind)
        #endif
    }
}

/// "1 line", "3 lines", "0 scenes".
func counted(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(n) \(n == 1 ? singular : plural ?? singular + "s")"
}

extension Script {
    /// The characters you play, in cast order.
    var myRoles: [Role] { characters.filter { myCharacterIDs.contains($0.id) } }

    /// How many lines you have.
    var myLineCount: Int { blocks.count { isSpoken(by: myCharacterIDs, block: $0) } }
}

extension View {
    /// Double-tap (thumb and finger) presses this button, on watches that can tell.
    func primaryGesture() -> some View {
        #if os(watchOS)
        handGestureShortcut(.primaryAction)
        #else
        self
        #endif
    }
}

extension ToolbarItemPlacement {
    static var trailingBar: ToolbarItemPlacement {
        #if os(watchOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }
}

/// A round control: a symbol on a disc of its colour.
struct RoundButton: View {
    let label: String
    let symbol: String
    var color: Color = .white
    var size: CGFloat = 42
    /// The one you'll want most: filled in.
    var isProminent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(isProminent ? .white : color)
                .frame(width: size, height: size)
                .background(Circle().fill(isProminent ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.22))))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
