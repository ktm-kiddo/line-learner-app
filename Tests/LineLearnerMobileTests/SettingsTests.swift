import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

@Suite("Settings") @MainActor
struct SettingsTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "ll-settings-\(UUID().uuidString)")! }

    @Test func startOutAsMostPeopleWantThem() {
        let settings = Settings(defaults: defaults())
        #expect(settings.pacing == .normal && settings.mistakeHelp == .tryAgain)
        #expect(settings.promptWhenStuck && settings.playChime && settings.readStageDirections && !settings.readSceneHeadings)
        #expect(settings.silenceTimeout == Pacing.normal.silenceTimeout && settings.autoHintDelay == RehearsalDefaults.promptDelay)
    }

    @Test func pacingSetsTheTimingsAndIsRemembered() {
        let store = defaults()
        let settings = Settings(defaults: store)
        settings.pacing = .relaxed
        settings.mistakeHelp = .carryOn
        settings.promptWhenStuck = false
        #expect(settings.lineGap == Pacing.relaxed.lineGap && settings.pauseScale == Pacing.relaxed.pauseScale)
        #expect(settings.silenceTimeout == Pacing.relaxed.silenceTimeout && settings.autoHintDelay == 0)
        let again = Settings(defaults: store)
        #expect(again.pacing == .relaxed && again.mistakeHelp == .carryOn && !again.promptWhenStuck)
    }

    /// Choices made with the sliders and switches of earlier versions carry over.
    @Test func earlierVersionsChoicesCarryOver() {
        let store = defaults()
        store.set(0.05, forKey: "lineGap")
        store.set(true, forKey: "teachAfterMistake")
        store.set(false, forKey: "sayAgainAfterReplay")
        store.set(0.0, forKey: "autoHintDelay")
        let settings = Settings(defaults: store)
        #expect(settings.pacing == .snappy && settings.mistakeHelp == .hearIt && !settings.promptWhenStuck)
    }
}
