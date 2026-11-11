#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// The themes, each drawn as a scrap of script. The free one is always there; the rest come with
/// Greenroom Supporter (tapping a locked one offers it, and what it unlocks is listed below).
struct ThemesView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        Form {
            Section {
                ForEach(AppTheme.allCases) { theme in
                    row(theme)
                }
            } footer: {
                Text("Themes change the colours and type, nothing else.")
            }
            SupporterSections()
        }
        .navigationTitle("Theme")
        .inlineTitle()
    }

    private func row(_ theme: AppTheme) -> some View {
        let supporter = model.supporter
        let locked = !theme.isFree && !supporter.isSupporter
        // What's on screen, which is the free theme again if the purchase was refunded.
        let selected = model.theme == theme
        return Button {
            if locked {
                Task {
                    await supporter.buy()
                    if supporter.isSupporter { model.settings.theme = theme }
                }
            } else {
                model.settings.theme = theme
            }
        } label: {
            HStack(spacing: 14) {
                ThemeSwatch(theme: theme)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title).foregroundStyle(.primary)
                    Text(theme.summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                } else if locked {
                    Image(systemName: "lock.fill").foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked && (supporter.product == nil || supporter.isPurchasing))
        .accessibilityLabel(theme.title + (locked ? ", for supporters" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A theme in miniature: its page, a character's name and a couple of lines.
/// Fixed colours throughout, so a swatch looks the same whichever theme is on around it.
private struct ThemeSwatch: View {
    @Environment(\.colorScheme) private var colorScheme
    let theme: AppTheme

    /// Greenroom follows the phone, not the theme on screen.
    private var phoneScheme: ColorScheme {
        #if os(iOS)
        AppTheme.phoneColorScheme
        #else
        colorScheme
        #endif
    }

    var body: some View {
        let dark = (theme.colorScheme ?? phoneScheme) == .dark
        let ink = dark ? Color.white : Color.black
        VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(theme.tint ?? .blue).frame(width: 18, height: 4)
            Capsule().fill(ink.opacity(0.75)).frame(width: 30, height: 3)
            Capsule().fill(ink.opacity(0.75)).frame(width: 22, height: 3)
            Capsule().fill(Theme.color(forIndex: 1)).frame(width: 14, height: 4).padding(.top, 2)
            Capsule().fill(ink.opacity(0.75)).frame(width: 26, height: 3)
        }
        .frame(width: 46, height: 54)
        .background(theme.page ?? (dark ? .black : .white), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.15)))
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}
#endif
