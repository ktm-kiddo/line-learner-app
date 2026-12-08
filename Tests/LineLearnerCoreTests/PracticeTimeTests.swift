import Foundation
import Observation
import Testing
@testable import LineLearnerCore

@Suite("Practice time")
struct PracticeTimeTests {
    let a = UUID(), b = UUID()
    let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func creditsTheScriptThatWasPlaying() {
        var timer = PracticeTimer()
        #expect(timer.update(playing: a, at: start) == nil)
        let first = timer.update(playing: a, at: start + 15)
        #expect(first?.scriptID == a && first?.seconds == 15)
        // Switching scripts credits the old one up to the switch.
        let second = timer.update(playing: b, at: start + 20)
        #expect(second?.scriptID == a && second?.seconds == 5)
        let third = timer.update(playing: nil, at: start + 30)
        #expect(third?.scriptID == b && third?.seconds == 10)
        // Nothing playing: nothing more to credit.
        #expect(timer.update(playing: nil, at: start + 500) == nil)
    }

    @Test func aLongGapIsNotRehearsal() {
        var timer = PracticeTimer()
        _ = timer.update(playing: a, at: start)
        // The device slept with a rehearsal "playing": only a stretch's worth counts.
        let credit = timer.update(playing: nil, at: start + 3600)
        #expect(credit?.seconds == PracticeTimer.longestStretch)
        // A clock that went backwards credits nothing.
        _ = timer.update(playing: a, at: start)
        #expect(timer.update(playing: a, at: start - 10) == nil)
    }

    @Test func logsAddUpAndForget() {
        var log = PracticeLog()
        log.add(90, to: a)
        log.add(30, to: a)
        log.add(-5, to: b)
        #expect(log[a] == 120 && log[b] == 0)
        log.forget(a)
        #expect(log[a] == 0)
    }

    @Test func labels() {
        #expect(PracticeLog.label(59) == nil)
        #expect(PracticeLog.label(60) == "1 min")
        #expect(PracticeLog.label(12 * 60 + 40) == "12 min")
        #expect(PracticeLog.label(3600) == "1 hr")
        #expect(PracticeLog.label(3600 + 5 * 60) == "1 hr 5 min")
        #expect(PracticeLog.spokenLabel(3600 + 60) == "Rehearsed for 1 hour 1 minute")
        #expect(PracticeLog.spokenLabel(2 * 3600) == "Rehearsed for 2 hours")
    }

    @Test func savedLogsReadBack() throws {
        var log = PracticeLog()
        log.add(300, to: a)
        let again = try JSONDecoder().decode(PracticeLog.self, from: JSONEncoder().encode(log))
        #expect(again == log)
        // Something unreadable is an empty log, not a failure.
        let odd = try JSONDecoder().decode(PracticeLog.self, from: Data(#"{"seconds": 7}"#.utf8))
        #expect(odd == PracticeLog())
    }

    @MainActor @Test func theTrackerFollowsWhatsPlaying() async throws {
        let player = FakePlayer()
        var saved: [PracticeLog] = []
        let tracker = PracticeTracker(log: PracticeLog(), playing: { player.playing }, save: { saved.append($0) })
        player.playing = a
        try await Task.sleep(for: .milliseconds(1100))
        player.playing = nil
        try await Task.sleep(for: .milliseconds(50))
        #expect(tracker[a] >= 1 && tracker[a] < 5)
        #expect(saved.last?[a] == tracker[a])
    }
}

@MainActor @Observable
private final class FakePlayer {
    var playing: UUID?
}
