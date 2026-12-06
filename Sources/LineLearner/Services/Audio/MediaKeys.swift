import AVFoundation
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
        listenForHeadphoneMute()
        observe()
    }

    /// While the microphone is open (Perform mode, listening for your line), macOS treats a press
    /// of the AirPods' stem (or another headset's button) as "mute the microphone", as in a call,
    /// and never sends it as play/pause. Here it pauses (or plays) the rehearsal, as it would with
    /// any other app, and the microphone is left as it was.
    private func listenForHeadphoneMute() {
        try? AVAudioApplication.shared.setInputMuteStateChangeHandler(Self.muteHandler { [weak model] in
            if let model, let id = model.selectedScriptID { model.engine.togglePlayPause(for: id) }
            // Taken as play/pause, not a mute: the microphone stays live for the next line.
            try? AVAudioApplication.shared.setInputMuted(false)
        })
    }

    /// Built outside the main actor, like `add`: the system calls it on its own audio queue, and a
    /// closure made on the main actor traps there (it crashed the app on the first press).
    private nonisolated static func muteHandler(_ action: @escaping @MainActor @Sendable () -> Void) -> @Sendable (Bool) -> Bool {
        { _ in
            Task { @MainActor in action() }
            return true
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
