#if !os(watchOS)
import Foundation
import MediaPlayer
import Observation
import SwiftUI
import LineLearnerCore

/// The lock screen, Control Center and headphone buttons control the rehearsal, like any audio
/// app's: play/pause, and next/previous line. Shows the play and who's speaking.
///
/// Claims the controls once a script is played, and keeps them while it's paused, as on the Mac.
final class NowPlaying {
    private unowned let model: PhoneModel
    private var claimed = false
    /// While ⏭ or ⏮ is held: the loop stepping line after line, and whether to play on afterwards.
    private var seekTask: Task<Void, Never>?
    private var resumeAfterSeek = false
    /// The last artwork drawn, and for whom, so it's only redrawn when the speaker changes.
    private var artwork: (key: String, art: MPMediaItemArtwork)?

    init(model: PhoneModel) {
        self.model = model
        let center = MPRemoteCommandCenter.shared()
        Self.add(center.togglePlayPauseCommand) { [weak model] in
            guard let model, let id = model.openScriptID else { return false }
            model.engine.togglePlayPause(for: id)
            return true
        }
        Self.add(center.playCommand) { [weak model] in
            guard let model, let id = model.openScriptID else { return false }
            if !model.engine.isActive { model.engine.resume(id) }
            return true
        }
        Self.add(center.pauseCommand) { [weak model] in
            guard let model else { return false }
            if model.engine.isActive { model.engine.pause() }
            return true
        }
        Self.add(center.nextTrackCommand) { [weak model] in
            guard let model, let id = model.openScriptID else { return false }
            model.engine.next(in: id)
            return true
        }
        Self.add(center.previousTrackCommand) { [weak model] in
            guard let model, let id = model.openScriptID else { return false }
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
        guard let id = model.openScriptID else { return }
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
            _ = model.openScriptID // re-run when the script changes, too
            return
        }
        claimed = true
        let info = MPNowPlayingInfoCenter.default()
        guard let script = model.openScript else {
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
        if let art = artwork(for: engine.speaker, in: script) { details[MPMediaItemPropertyArtwork] = art }
        info.nowPlayingInfo = details
        // iOS shows play or pause on the lock screen from this; left unset, it guesses from
        // whether any audio is running, and its button then sends the wrong command.
        info.playbackState = playing ? .playing : .paused
    }

    // MARK: Artwork

    /// The lock screen's square: who's speaking, in their colour (as in the script), or the
    /// play's masks between lines.
    private func artwork(for speaker: Speaker?, in script: Script) -> MPMediaItemArtwork? {
        let face: ArtworkFace
        switch speaker {
        case .character(let id):
            if let role = script.character(id) {
                face = .init(key: "c\(role.initials)-\(role.colorIndex)", color: Theme.color(forIndex: role.colorIndex), initials: role.initials, symbol: nil)
            } else {
                face = .masks
            }
        case .narrator: face = .init(key: "narrator", color: Color(white: 0.42), initials: nil, symbol: "book.fill")
        case nil: face = engine.isListening ? .init(key: "you", color: Theme.listening, initials: nil, symbol: "mic.fill") : .masks
        }
        if let artwork, artwork.key == face.key { return artwork.art }
        let renderer = ImageRenderer(content: ArtworkView(face: face).environment(\.colorScheme, .dark))
        renderer.scale = 1
        #if os(iOS)
        guard let image = renderer.uiImage else { return nil }
        #else
        guard let image = renderer.nsImage else { return nil }
        #endif
        let art = Self.makeArtwork(image)
        artwork = (face.key, art)
        return art
    }

    /// Built outside the main actor: the system asks for the image on a background thread, and a
    /// closure made on the main actor would trap there.
    #if os(iOS)
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
    #else
    private nonisolated static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        nonisolated(unsafe) let image = image
        return MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
    #endif

    private func speakerName(_ speaker: Speaker?, in script: Script) -> String? {
        switch speaker {
        case .narrator: "Narrator"
        case .character(let id): script.character(id)?.displayName
        case nil: engine.isListening ? "Your line" : nil
        }
    }

    private var engine: RehearsalEngine { model.engine }
}

private struct ArtworkFace {
    var key: String
    var color: Color
    var initials: String?
    var symbol: String?

    static let masks = ArtworkFace(key: "masks", color: Theme.color(forIndex: 0), initials: nil, symbol: "theatermasks.fill")
}

/// Full-bleed, since the system rounds the corners itself.
private struct ArtworkView: View {
    var face: ArtworkFace
    private let side: CGFloat = 600

    var body: some View {
        ZStack {
            Rectangle().fill(face.color.gradient)
            LinearGradient(colors: [.clear, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
            if let initials = face.initials {
                Text(initials)
                    .font(.system(size: side * 0.38, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(side * 0.1)
            } else if let symbol = face.symbol {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.36, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
        .frame(width: side, height: side)
    }
}
#endif
