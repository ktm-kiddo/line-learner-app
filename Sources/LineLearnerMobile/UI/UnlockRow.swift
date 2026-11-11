import SwiftUI
import LineLearnerCore

// Built for watchOS too: the watch's locked screen lists the same.

/// One thing Greenroom Supporter unlocks, with its icon in the theme's tint.
public struct UnlockRow: View {
    let unlock: Supporter.Unlock
    var unlocked = false
    var iconWidth: CGFloat = 26

    public init(_ unlock: Supporter.Unlock, unlocked: Bool = false, iconWidth: CGFloat = 26) {
        self.unlock = unlock
        self.unlocked = unlocked
        self.iconWidth = iconWidth
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: unlock.symbol)
                .foregroundStyle(.tint)
                .frame(width: iconWidth)
            Text(unlock.title)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if unlocked {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                    .accessibilityLabel("Unlocked")
            }
        }
        .accessibilityElement(children: .combine)
    }
}
