import Foundation
import Observation

/// How long you've rehearsed each script on this device: time a rehearsal was playing (Listen or
/// Perform), not time the script sat open. Kept beside the library rather than in the script,
/// since scripts travel to castmates and this is yours.
public struct PracticeLog: Codable, Equatable, Sendable {
    public private(set) var seconds: [UUID: TimeInterval] = [:]

    public init() {}

    public subscript(scriptID: UUID) -> TimeInterval { seconds[scriptID] ?? 0 }

    public mutating func add(_ time: TimeInterval, to scriptID: UUID) {
        guard time > 0 else { return }
        seconds[scriptID, default: 0] += time
    }

    public mutating func forget(_ scriptID: UUID) { seconds[scriptID] = nil }

    // Tolerant decoding: an unreadable entry is dropped, not the whole log.
    enum CodingKeys: String, CodingKey { case seconds }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seconds = (try? c.decodeIfPresent([UUID: TimeInterval].self, forKey: .seconds)) ?? [:]
    }

    /// "12 min", "1 hr 5 min", "3 hr"; nil under a minute, so a script you've barely tried
    /// doesn't show a time.
    public static func label(_ seconds: TimeInterval) -> String? {
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(minutes) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    /// The same, spelt out for VoiceOver.
    public static func spokenLabel(_ seconds: TimeInterval) -> String? {
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        let parts = [hours > 0 ? unit(hours, "hour") : nil, rest > 0 ? unit(rest, "minute") : nil]
        return "Rehearsed for " + parts.compactMap { $0 }.joined(separator: " ")
    }
}

/// Times the stretch being rehearsed now. Told what's playing whenever that changes, and every so
/// often while it plays; each call hands back the time to credit since the last one.
public struct PracticeTimer: Sendable {
    /// The most one call credits. Calls come every few seconds while playing, so a longer gap
    /// means the app was suspended or the device asleep: that time wasn't rehearsal.
    public static let longestStretch: TimeInterval = 60

    private var running: (scriptID: UUID, since: Date)?

    public init() {}

    /// `scriptID`: the script playing now, or nil when nothing is.
    public mutating func update(playing scriptID: UUID?, at now: Date = Date()) -> (scriptID: UUID, seconds: TimeInterval)? {
        var credit: (UUID, TimeInterval)?
        if let running {
            let elapsed = min(max(now.timeIntervalSince(running.since), 0), Self.longestStretch)
            if elapsed > 0 { credit = (running.scriptID, elapsed) }
        }
        running = scriptID.map { ($0, now) }
        return credit
    }
}

/// Keeps a `PracticeLog` up to date from a rehearsal: watches what's playing (through
/// Observation), credits it as it starts and stops and every few seconds between, and saves.
@MainActor @Observable
public final class PracticeTracker {
    public private(set) var log: PracticeLog
    @ObservationIgnored private var timer = PracticeTimer()
    @ObservationIgnored private let playing: @MainActor () -> UUID?
    @ObservationIgnored private let save: @MainActor (PracticeLog) -> Void
    @ObservationIgnored private var ticking: Task<Void, Never>?

    /// How often a playing rehearsal is credited (and saved), so little is lost if the app quits.
    public static let tick: Duration = .seconds(15)

    /// `playing`: the script being rehearsed now, or nil; read under observation, so it should
    /// read observable state (the engine's), and is re-read whenever that changes.
    public init(log: PracticeLog, playing: @escaping @MainActor () -> UUID?, save: @escaping @MainActor (PracticeLog) -> Void) {
        self.log = log
        self.playing = playing
        self.save = save
        observe()
    }

    public subscript(scriptID: UUID) -> TimeInterval { log[scriptID] }

    public func forget(_ scriptID: UUID) {
        log.forget(scriptID)
        save(log)
    }

    private func observe() {
        // Only `playing` is read under tracking: crediting writes the log, and reading that here
        // too would set this off again with every save.
        let now = withObservationTracking { playing() } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        credit(now)
    }

    private func credit(_ scriptID: UUID?) {
        if let (id, seconds) = timer.update(playing: scriptID) {
            log.add(seconds, to: id)
            save(log)
        }
        if scriptID == nil {
            ticking?.cancel()
            ticking = nil
        } else if ticking == nil {
            ticking = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.tick)
                    guard !Task.isCancelled, let self else { return }
                    self.credit(self.playing())
                }
            }
        }
    }
}
