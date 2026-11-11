import Foundation
import Observation
import StoreKit

/// The one thing there is to buy: Greenroom Supporter, a one-time purchase that unlocks the Apple
/// Watch app and the extra themes. Bought once, it's yours on every device with the same Apple
/// Account: the Mac, iPhone and Apple Watch apps share it. (The watch app checks, and can buy, it
/// itself, as well as hearing from the phone.)
@Observable @MainActor
public final class Supporter {
    /// What it unlocks, as the purchase screens list it.
    public struct Unlock: Identifiable, Sendable {
        /// An SF Symbol, drawn in the theme's tint.
        public let symbol: String
        public let title: String
        public var id: String { title }
    }

    public static let watchApp = Unlock(symbol: "applewatch", title: "The Apple Watch app")

    public static let unlocks: [Unlock] = [
        watchApp,
        Unlock(symbol: "lightbulb.max", title: "Ghost Light theme"),
        Unlock(symbol: "book.closed", title: "Prompt Book theme"),
        Unlock(symbol: "theatermasks", title: "Curtain Up theme"),
    ]

    /// What it unlocks on an iPad, which can't pair with an Apple Watch: the themes alone.
    public static let unlocksWithoutWatch = unlocks.filter { $0.id != watchApp.id }

    /// Said wherever the price is, so nobody takes it for a subscription.
    public static let oneTime = "One-time purchase. No subscription."

    /// Said under what it unlocks, before it's bought: it isn't content, so it isn't in the list.
    public static let everythingElseIsFree = "Everything else in Greenroom is free. Buying it also supports Greenroom's ongoing development."

    /// The non-consumable in-app purchase, as set up in App Store Connect (and, for running from
    /// Xcode, in Mobile/Supporter.storekit).
    static let productID = "org.linelearner.LineLearner.supporter"

    /// Whether the purchase is owned. Remembered between launches so a theme is there from the
    /// first frame, then checked with the App Store, which has the last word (a refund takes it away).
    public private(set) var isSupporter: Bool
    /// The purchase and its price in the local currency, once the App Store has answered.
    public private(set) var product: Product?
    public private(set) var isLoading = false
    /// The App Store didn't answer when asked for the purchase (offline, say): `load()` asks again.
    public private(set) var isUnavailable = false
    public private(set) var isPurchasing = false
    /// Why a purchase or restore didn't go through, to show.
    public var problem: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let connectsToStore: Bool
    /// Decided by `LL_SUPPORTER` for testing: the App Store isn't asked whether it's owned.
    @ObservationIgnored private var isForced = false
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Only the app's own model talks to the App Store; tests don't.
    public init(defaults: UserDefaults = .standard, connectsToStore: Bool = false) {
        self.defaults = defaults
        self.connectsToStore = connectsToStore
        isSupporter = defaults.bool(forKey: "isSupporter")
        #if targetEnvironment(simulator) || (os(macOS) && DEBUG)
        // Testing in the Simulator (`SIMCTL_CHILD_LL_SUPPORTER=1`, or 0), or a debug build of the Mac
        // app (`LL_SUPPORTER=1 swift run`): decides it, without the App Store.
        if let forced = ProcessInfo.processInfo.environment["LL_SUPPORTER"] {
            isSupporter = forced == "1"
            isForced = true
            return
        }
        #endif
        guard connectsToStore else { return }
        // Purchases made elsewhere, approved later (Ask to Buy) or refunded arrive here.
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    /// Fetches the purchase and its price, if they haven't been yet (or asks again, after the
    /// App Store couldn't be reached).
    public func load() async {
        guard connectsToStore, product == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        product = try? await Product.products(for: [Self.productID]).first
        isUnavailable = product == nil
    }

    public func buy() async {
        guard let product, !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                set(true)
            case .success(.unverified):
                problem = "The App Store couldn't confirm that purchase. If you were charged, choose Restore Purchase."
            case .pending:
                problem = "Your purchase is waiting for approval. Everything unlocks as soon as it’s approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// For a new phone, or after reinstalling: asks the App Store what this Apple Account has bought.
    public func restore() async {
        guard connectsToStore, !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            try await AppStore.sync()
            await refresh()
            if !isSupporter { problem = "There's no Greenroom purchase on this Apple Account yet." }
        } catch StoreKitError.userCancelled {
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Asks the App Store what's owned, as the app comes back on screen: a purchase made on
    /// another device (the watch, say) or a refund shows without waiting to be told.
    public func refresh() async {
        guard connectsToStore, !isForced else { return }
        var owned = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == Self.productID, transaction.revocationDate == nil {
                owned = true
            }
        }
        set(owned)
    }

    private func set(_ owned: Bool) {
        if isSupporter != owned { isSupporter = owned }
        defaults.set(owned, forKey: "isSupporter")
    }
}
