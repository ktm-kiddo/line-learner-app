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

    /// Only what it unlocks is listed (supporting development is said beside it, not in it), and
    /// an iPad, which can't pair with a watch, isn't offered the watch app.
    @Test func theListIsWhatItUnlocks() {
        #expect(Supporter.unlocks.first?.title == "The Apple Watch app")
        #expect(Supporter.unlocks.count == 4)
        #expect(!Supporter.unlocks.contains { $0.symbol == "heart.fill" })
        #expect(Supporter.unlocksWithoutWatch.map(\.title) == ["Ghost Light theme", "Prompt Book theme", "Curtain Up theme"])
    }
}
