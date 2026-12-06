#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// The themes, each drawn as a scrap of script.
struct ThemesView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppTheme.Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Every theme comes in light and dark. System follows your \(Screen.deviceName).")
            }
            Section {
                ForEach(AppTheme.allCases) { theme in
                    row(theme)
                }
            } footer: {
                Text("Themes change the colours and type, nothing else.")
            }
        }
        .navigationTitle("Theme")
        .inlineTitle()
    }

    private func row(_ theme: AppTheme) -> some View {
        let selected = model.theme == theme
        return Button {
            model.settings.theme = theme
        } label: {
            HStack(spacing: 14) {
                ThemeSwatch(theme: theme, appearance: model.settings.appearance)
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

/// A theme in miniature: its page, a character's name and a couple of lines.
/// Fixed colours throughout, so a swatch looks the same whichever theme is on around it.
private struct ThemeSwatch: View {
    @Environment(\.colorScheme) private var colorScheme
    let theme: AppTheme
    /// Shown as it looks in the appearance chosen.
    let appearance: AppTheme.Appearance

    /// What System means: the phone's own, not what the app has been set to.
    private var phoneScheme: ColorScheme {
        #if os(iOS)
        AppTheme.phoneColorScheme
        #else
        colorScheme
        #endif
    }

    var body: some View {
        let dark = (appearance.colorScheme ?? phoneScheme) == .dark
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
#endif
