import Foundation
import MediaPlayer
import Observation
import LineLearnerCore

/// The keyboard's ⏯ ⏮ ⏭ keys (and headphone buttons) control the rehearsal, like any media player.
///
/// macOS sends those keys to the app that last reported itself as playing, so this keeps the
/// system's Now Playing info in step with the engine: Greenroom takes the keys once you play a
/// script, and keeps them while it's paused.
final class MediaKeys {
    private unowned let model: AppModel
    private var claimed = false
    /// While ⏭ or ⏮ is held: the loop stepping line after line, and whether to play on afterwards.
    private var seekTask: Task<Void, Never>?
    private var resumeAfterSeek = false

    init(model: AppModel) {
        self.model = model
        let center = MPRemoteCommandCenter.shared()
        Self.add(center.togglePlayPauseCommand) { [weak model] in
            guard let model, let id = model.selectedScriptID else { return false }
            model.engine.togglePlayPause(for: id)
            return true
        }
        Self.add(center.playCommand) { [weak model] in
            guard let model, let id = model.selectedScriptID else { return false }
            if !model.engine.isActive { model.engine.resume(id) }
            return true
        }
        Self.add(center.pauseCommand) { [weak model] in
            guard let model else { return false }
            if model.engine.isActive { model.engine.pause() }
            return true
        }
        Self.add(center.nextTrackCommand) { [weak model] in
            guard let model, let id = model.selectedScriptID else { return false }
            model.engine.next(in: id)
            return true
        }
        Self.add(center.previousTrackCommand) { [weak model] in
            guard let model, let id = model.selectedScriptID else { return false }
            model.engine.previous(in: id)
            return true
        }
        // Holding ⏭/⏮ (or a headphone button) sends "seek" instead of repeated next/previous:
        // run through the lines, quietly, until it's let go.
        Self.addSeek(center.seekForwardCommand) { [weak self] begin in self?.seek(by: 1, begin: begin) }
        Self.addSeek(center.seekBackwardCommand) { [weak self] begin in self?.seek(by: -1, begin: begin) }
        observe()
    }

    private func seek(by delta: Int, begin: Bool) {
        seekTask?.cancel()
        seekTask = nil
        guard let id = model.selectedScriptID else { return }
        guard begin else {
            if resumeAfterSeek { model.engine.resume(id) }
            resumeAfterSeek = false
            return
        }
        resumeAfterSeek = resumeAfterSeek || model.engine.isActive
        model.engine.pause() // paused, each step only moves the cursor instead of starting to speak
        seekTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                if delta > 0 { self.model.engine.next(in: id) } else { self.model.engine.previous(in: id) }
                try? await Task.sleep(for: .milliseconds(220))
            }
        }
    }

    /// Built outside the main actor: the system may call handlers from any thread, so each one
    /// hops to the main actor rather than assuming it's already there.
    private nonisolated static func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable () -> Bool) {
        command.isEnabled = true
        command.addTarget { _ in
            if Thread.isMainThread {
                return MainActor.assumeIsolated { action() } ? .success : .noActionableNowPlayingItem
            }
            Task { @MainActor in _ = action() }
            return .success
        }
    }

    /// Like `add`, for a seek command: tells the action whether seeking began (or ended).
    private nonisolated static func addSeek(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Bool) -> Void) {
        command.isEnabled = true
        command.addTarget { event in
            let begin = (event as? MPSeekCommandEvent)?.type == .beginSeeking
            Task { @MainActor in action(begin) }
            return .success
        }
    }

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        let engine = model.engine
        let playing = engine.isActive
        guard claimed || playing else {
            _ = model.selectedScriptID // re-run when the script changes, too
            return
        }
        claimed = true
        let info = MPNowPlayingInfoCenter.default()
        guard let script = model.selectedScript else {
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return
        }
        var details: [String: Any] = [
            MPMediaItemPropertyTitle: script.title,
            MPMediaItemPropertyArtist: speakerName(engine.speaker, in: script) ?? "Greenroom",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            // A rehearsal has no running time, so show it as a live stream, like a radio station:
            // the lock screen draws a "LIVE" bar instead of an empty scrubber with no times.
            MPNowPlayingInfoPropertyIsLiveStream: true,
        ]
        let progress = engine.progress
        if progress.total > 0 {
            details[MPNowPlayingInfoPropertyPlaybackQueueIndex] = progress.done
            details[MPNowPlayingInfoPropertyPlaybackQueueCount] = progress.total
        }
        info.nowPlayingInfo = details
        info.playbackState = playing ? .playing : .paused
    }

    private func speakerName(_ speaker: Speaker?, in script: Script) -> String? {
        switch speaker {
        case .narrator: "Narrator"
        case .character(let id): script.character(id)?.displayName
        case nil: nil
        }
    }
}
