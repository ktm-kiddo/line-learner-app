import SwiftUI
import LineLearnerCore

// MARK: - Theme

/// The themes, each drawn as a scrap of script.
struct ThemeSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            // Above the list, so it stays in view however far the list is scrolled.
            ThemePreview()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.1)))
                .padding(.horizontal, 20)
                .padding(.top, 16)
            themeForm
        }
    }

    private var themeForm: some View {
        @Bindable var settings = model.settings
        return Form {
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

/// The theme as it'll look, drawn with the reader's own rows: a scrap of the sample scene on the
/// theme's page and sheet, in its type, with its accent. Settings covers the window, so without
/// this a change can't be seen until Settings is closed. It follows the appearance showing, which
/// is the one chosen (Settings takes it from the app).
struct ThemePreview: View {
    /// The window's theme, which Settings follows as it's chosen.
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private static let kid = Role(name: "KID", colorIndex: 1)
    private static let parent = Role(name: "PARENT", colorIndex: 0)
    private static let blocks: [(Block, Role?, BlockContext)] = [
        (Block(kind: .sceneHeading, text: "Int. Kitchen - Night"), nil, BlockContext(scale: 0.6)),
        (Block(kind: .direction, text: "KID stands a few feet away, holding a lopsided cardboard box."), nil, BlockContext(scale: 0.6)),
        (Block(kind: .dialogue, text: "Mom?", characterID: kid.id), kid, BlockContext(isMine: true, scale: 0.6)),
        (Block(kind: .dialogue, text: "(without looking up) Just a second, sweetie.", characterID: parent.id), parent,
         BlockContext(isCurrent: true, scale: 0.6)),
    ]

    var body: some View {
        let palette = theme.palette(dark: colorScheme == .dark)
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.blocks, id: \.0.id) { block, role, context in
                    BlockView(block: block, role: role, context: context)
                }
            }
            .padding(.bottom, 10)
            .background(palette.card.map(Color.init) ?? Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 10, y: 3)

            HStack(spacing: 10) {
                Label("Listen", systemImage: "headphones")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(.tint, in: Capsule())
                Text("Line 4 of 29").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Toggle("Narrator", isOn: .constant(true)).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            .padding(.horizontal, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(palette.page.map(Color.init) ?? Color(nsColor: .underPageBackgroundColor))
        .tint(palette.tint.map(Color.init))
        .fontDesign(theme.fontDesign)
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.25), value: theme)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(theme.title)")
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
