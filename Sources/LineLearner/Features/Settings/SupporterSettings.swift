import SwiftUI
import LineLearnerCore

// MARK: - Theme

/// The themes, each drawn as a scrap of script. The free one is always there; the rest come with
/// Greenroom Supporter (clicking a locked one offers it).
struct ThemeSettings: View {
    @Environment(AppModel.self) private var model
    /// Shows the Support tab.
    var showSupport: () -> Void

    var body: some View {
        let supporter = model.supporter
        Form {
            Section {
                ForEach(AppTheme.allCases) { row($0) }
            } footer: {
                Text("Themes change the colours and type, nothing else.")
            }
            if !supporter.isSupporter {
                Section {
                    LabeledContent {
                        Button("Unlock…", action: showSupport)
                    } label: {
                        Text("Unlock the themes")
                        Text("They come with Greenroom Supporter, a one-time purchase that also unlocks the Apple Watch app.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await supporter.load() }
    }

    private func row(_ theme: AppTheme) -> some View {
        let supporter = model.supporter
        let locked = !theme.isFree && !supporter.isSupporter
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
        .help(locked ? "Comes with Greenroom Supporter" : "")
        .accessibilityLabel(theme.title + (locked ? ", for supporters" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A theme in miniature: its page, a character's name and a couple of lines. Fixed colours, so a
/// swatch looks the same whichever theme is on around it.
private struct ThemeSwatch: View {
    let theme: AppTheme

    var body: some View {
        let dark = theme.appearance == .dark || (theme.appearance == .system && AppTheme.macIsDark)
        let ink = dark ? Color.white : Color.black
        VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(theme.tint ?? .blue).frame(width: 18, height: 4)
            Capsule().fill(ink.opacity(0.75)).frame(width: 30, height: 3)
            Capsule().fill(ink.opacity(0.75)).frame(width: 22, height: 3)
            Capsule().fill(Theme.color(forIndex: 1)).frame(width: 14, height: 4).padding(.top, 2)
            Capsule().fill(ink.opacity(0.75)).frame(width: 26, height: 3)
        }
        .frame(width: 46, height: 54)
        .background(theme.canvas ?? (dark ? .black : .white), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.15)))
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}

// MARK: - Support

/// Greenroom Supporter: what it unlocks, and the button to buy it (or a thank-you, once bought).
struct SupporterSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var supporter = model.supporter
        Form {
            Section {
                ForEach(Supporter.unlocks) { unlock in
                    HStack(spacing: 10) {
                        Image(systemName: unlock.symbol)
                            .foregroundStyle(.tint)
                            .frame(width: 24)
                        Text(unlock.title)
                        Spacer(minLength: 0)
                        if supporter.isSupporter {
                            Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                        }
                    }
                }
            } header: {
                Text(supporter.isSupporter ? "Unlocked — thank you!" : "Greenroom Supporter unlocks")
            } footer: {
                if !supporter.isSupporter {
                    Text(Supporter.everythingElseIsFree)
                }
            }
            if !supporter.isSupporter {
                Section {
                    LabeledContent {
                        Button {
                            Task { await supporter.buy() }
                        } label: {
                            if supporter.isPurchasing || supporter.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(supporter.product.map { "Unlock for \($0.displayPrice)" } ?? "Unlock")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(supporter.product == nil || supporter.isPurchasing)
                    } label: {
                        Text("Unlock Everything")
                        Text("One-time purchase")
                    }
                    if supporter.isUnavailable, !supporter.isLoading {
                        LabeledContent("The App Store didn't answer.") {
                            Button("Try Again") { Task { await supporter.load() } }
                        }
                    }
                    LabeledContent("Bought it already, on this Mac or another device?") {
                        Button("Restore Purchase") { Task { await supporter.restore() } }
                            .disabled(supporter.isPurchasing)
                    }
                } footer: {
                    if supporter.isUnavailable, !supporter.isLoading {
                        Text("The App Store can't be reached at the moment. Check your connection, then try again.")
                    } else {
                        Text("\(Supporter.oneTime) Pay once and it's yours for good, on your Mac, iPhone and Apple Watch.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await supporter.load() }
        .alert("Greenroom Supporter", isPresented: Binding(get: { supporter.problem != nil }, set: { if !$0 { supporter.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(supporter.problem ?? "")
        }
    }
}
