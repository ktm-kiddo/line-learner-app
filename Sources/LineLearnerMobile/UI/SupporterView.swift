#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// Greenroom Supporter on its own page, from Settings.
struct SupporterView: View {
    var body: some View {
        Form { SupporterSections() }
            .navigationTitle("Greenroom Supporter")
            .inlineTitle()
    }
}

/// What Greenroom Supporter unlocks, and the button to buy it (or a thank-you, once bought).
/// Sections for a Form, so the theme picker can show them under its themes.
struct SupporterSections: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        @Bindable var supporter = model.supporter
        Section {
            ForEach(Screen.supporterUnlocks) { UnlockRow($0, unlocked: supporter.isSupporter) }
        } header: {
            Text(supporter.isSupporter ? "Unlocked — thank you!" : "Greenroom Supporter unlocks")
        } footer: {
            if !supporter.isSupporter {
                Text(Supporter.everythingElseIsFree)
            }
        }
        .task { await supporter.load() }
        .alert("Greenroom Supporter", isPresented: Binding(get: { supporter.problem != nil }, set: { if !$0 { supporter.problem = nil } }),
               presenting: supporter.problem) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem)
        }

        if !supporter.isSupporter {
            Section {
                Button { Task { await supporter.buy() } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Unlock Everything").fontWeight(.semibold)
                            Text("One-time purchase").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if supporter.isPurchasing || supporter.isLoading {
                            ProgressView()
                        } else if let product = supporter.product {
                            Text(product.displayPrice)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(.tint.opacity(0.15)))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .disabled(supporter.product == nil || supporter.isPurchasing)
                if supporter.isUnavailable, !supporter.isLoading {
                    Button("Try Again") { Task { await supporter.load() } }
                }
                Button("Restore Purchase") { Task { await supporter.restore() } }
                    .disabled(supporter.isPurchasing)
            } footer: {
                if supporter.isUnavailable, !supporter.isLoading {
                    Text("The App Store can't be reached at the moment. Check your connection, then try again.")
                } else {
                    Text("\(Supporter.oneTime) Pay once and it's yours for good, on all your devices.")
                }
            }
        }
    }
}
#endif
