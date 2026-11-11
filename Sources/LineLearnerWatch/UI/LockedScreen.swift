import SwiftUI
import LineLearnerCore
import LineLearnerMobile

/// What the watch shows until Greenroom Supporter is bought: what it is, what it unlocks, and a
/// way to buy it here or on the iPhone.
struct LockedScreen: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        @Bindable var supporter = model.supporter
        LockedFace(price: supporter.product?.displayPrice, isBusy: supporter.isPurchasing,
                   buy: { Task { await supporter.buy() } }, restore: { Task { await supporter.restore() } })
            .task { await supporter.load() }
            .alert("Greenroom Supporter", isPresented: Binding(get: { supporter.problem != nil }, set: { if !$0 { supporter.problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(supporter.problem ?? "")
            }
    }
}

/// The locked screen itself, apart from the App Store, for snapshots.
struct LockedFace: View {
    /// The local price, once the App Store has said; nil until then (or away from it).
    var price: String?
    var isBusy = false
    var buy: () -> Void = {}
    var restore: () -> Void = {}

    var body: some View {
        ScrollView { page }
            .tint(Theme.accent)
    }

    /// Everything on it, unscrolled.
    var page: some View {
        VStack(spacing: 10) {
            Image(systemName: "applewatch")
                .font(.title2)
                .foregroundStyle(Theme.accent)
            Text("Greenroom for Apple Watch")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Comes with Greenroom Supporter, which unlocks:")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Supporter.unlocks) { UnlockRow($0, iconWidth: 20).font(.footnote) }
            }
            .padding(.vertical, 2)
            Button(action: buy) {
                if isBusy {
                    ProgressView()
                } else {
                    Text(price.map { "Unlock for \($0)" } ?? "Unlock")
                        .fontWeight(.semibold)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(price == nil || isBusy)
            Text(Supporter.oneTime)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Restore Purchase", action: restore)
                .font(.footnote)
                .disabled(isBusy)
            Text("Or on your iPhone: Greenroom → Settings → Support Greenroom.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .tint(Theme.accent)
    }
}
