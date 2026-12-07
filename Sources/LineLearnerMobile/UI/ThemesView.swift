#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// The themes, each drawn as a scrap of script.
struct ThemesView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Group {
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
            .listRowBackground(model.theme.card)
        }
        .themedList(model.theme)
        // Above the list, so a change shows straight away: the page itself is under this sheet.
        .safeAreaInset(edge: .top, spacing: 0) {
            ThemePreview(theme: model.theme)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.1)))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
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

/// The theme as it'll look, drawn with the script's own rows: a scrap of the sample scene on the
/// theme's page, in its type, with its accent, in the appearance showing (the one chosen).
private struct ThemePreview: View {
    let theme: AppTheme
    @Environment(\.colorScheme) private var colorScheme

    private static let kid = Role(name: "KID", colorIndex: 1)
    private static let parent = Role(name: "PARENT", colorIndex: 0)
    private static let blocks: [(Block, Role?, BlockContext)] = [
        (Block(kind: .direction, text: "KID stands a few feet away, holding a lopsided cardboard box."), nil, BlockContext(scale: 0.8)),
        (Block(kind: .dialogue, text: "Mom?", characterID: kid.id), kid, BlockContext(isMine: true, scale: 0.8)),
        (Block(kind: .dialogue, text: "(without looking up) Just a second, sweetie.", characterID: parent.id), parent,
         BlockContext(isCurrent: true, scale: 0.8)),
    ]

    var body: some View {
        let palette = theme.palette(dark: colorScheme == .dark)
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.blocks, id: \.0.id) { block, role, context in
                    BlockView(block: block, role: role, context: context)
                }
            }
            .padding(.vertical, 6)
            .background(palette.card.map { AnyShapeStyle(Color($0)) } ?? AnyShapeStyle(.background),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Label("Listen", systemImage: "headphones")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.tint, in: Capsule())
                Text("Line 4 of 29").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Toggle("Narrator", isOn: .constant(true)).labelsHidden()
            }
        }
        .padding(12)
        .background(palette.page.map { AnyShapeStyle(Color($0)) } ?? AnyShapeStyle(.background.secondary))
        .tint(palette.tint.map(Color.init))
        .fontDesign(theme.fontDesign)
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.25), value: theme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(theme.title)")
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
