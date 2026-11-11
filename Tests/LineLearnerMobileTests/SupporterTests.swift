import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

@Suite("Supporter themes") @MainActor
struct SupporterTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "ll-supporter-\(UUID().uuidString)")! }

    @Test func onlyTheStandardThemeIsFree() {
        #expect(AppTheme.allCases.filter(\.isFree) == [.standard])
        #expect(AppTheme.allCases.count == 4)
    }

    /// A supporter's theme chosen without the purchase (or kept after a refund) draws as the standard one.
    @Test func lockedThemesShowTheStandardOne() {
        for theme in AppTheme.allCases {
            #expect(AppTheme.shown(theme, isSupporter: true) == theme)
            #expect(AppTheme.shown(theme, isSupporter: false) == (theme.isFree ? theme : .standard))
        }
    }

    @Test func theChosenThemeIsRemembered() {
        let store = defaults()
        let settings = Settings(defaults: store)
        #expect(settings.theme == .standard)
        settings.theme = .ghostLight
        #expect(Settings(defaults: store).theme == .ghostLight)
    }

    @Test func aPurchaseUnlocksThemesFromTheFirstFrame() {
        let store = defaults()
        store.set(true, forKey: "isSupporter")
        let model = PhoneModel(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), defaults: store)
        model.settings.theme = .curtainUp
        #expect(model.supporter.isSupporter && model.theme == .curtainUp)
    }

    @Test func withoutThePurchaseTheStandardThemeShows() {
        let model = PhoneModel(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), defaults: defaults())
        model.settings.theme = .promptBook
        #expect(!model.supporter.isSupporter && model.theme == .standard)
    }
}
