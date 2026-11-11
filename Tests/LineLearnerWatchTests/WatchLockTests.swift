import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerWatch
import LineLearnerMobile

/// The watch app comes with Greenroom Supporter.
@Suite("Watch lock") @MainActor
struct WatchLockTests {
    private func model(_ defaults: UserDefaults) -> WatchModel {
        WatchModel(root: FileManager.default.temporaryDirectory.appendingPathComponent("ll-watchlock-\(UUID().uuidString)"), defaults: defaults)
    }
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "ll-watchlock-\(UUID().uuidString)")! }

    @Test func lockedUntilBought() {
        #expect(!model(defaults()).isUnlocked)
    }

    /// The phone said so, and it's remembered for opening away from the phone.
    @Test func unlockedByThePhoneAndRemembered() {
        let store = defaults()
        model(store).phoneSaysSupporter = true
        #expect(model(store).isUnlocked)
    }

    /// Bought on the watch itself (as its App Store last said).
    @Test func unlockedByItsOwnPurchase() {
        let store = defaults()
        store.set(true, forKey: "isSupporter")
        #expect(model(store).isUnlocked)
    }

    @Test func theListEndsWithAHeart() throws {
        let last = try #require(Supporter.unlocks.last)
        #expect(last.title == "Support ongoing development")
        #expect(last.symbol == "heart.fill")
        #expect(Supporter.unlocks.first?.title == "The Apple Watch app")
    }
}
