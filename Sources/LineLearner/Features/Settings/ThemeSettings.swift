import SwiftUI
import LineLearnerCore

// MARK: - Theme

/// The themes, each drawn as a scrap of script.
struct ThemeSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppTheme.Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Every theme comes in light and dark. System follows your Mac.")
            }
            Section {
                ForEach(AppTheme.allCases) { row($0) }
            } footer: {
                Text("Themes change the colours and type, nothing else.")
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ theme: AppTheme) -> some View {
        let selected = model.theme == theme
        return Button {
            model.settings.theme = theme
        } label: {
            HStack(spacing: 14) {
                ThemeSwatch(theme: theme, dark: model.settings.appearance.isDark)
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title).foregroundStyle(.primary)
                    Text(theme.summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A theme in miniature: its page, a character's name and a couple of lines. Fixed colours, so a
/// swatch looks the same whichever theme is on around it.
private struct ThemeSwatch: View {
    let theme: AppTheme
    /// Shown as it looks in the appearance chosen.
    let dark: Bool

    var body: some View {
        let palette = theme.palette(dark: dark)
        let ink = dark ? Color.white : Color.black
        VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(palette.tint.map(Color.init) ?? .blue).frame(width: 18, height: 4)
            Capsule().fill(ink.opacity(0.75)).frame(width: 30, height: 3)
            Capsule().fill(ink.opacity(0.75)).frame(width: 22, height: 3)
            Capsule().fill(Theme.color(forIndex: 1)).frame(width: 14, height: 4).padding(.top, 2)
            Capsule().fill(ink.opacity(0.75)).frame(width: 26, height: 3)
        }
        .frame(width: 46, height: 54)
        .background(palette.page.map(Color.init) ?? (dark ? .black : .white), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.15)))
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}
