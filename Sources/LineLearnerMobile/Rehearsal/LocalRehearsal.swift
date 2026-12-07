import Foundation
import Observation
import LineLearnerCore

/// A rehearsal on the Apple Watch itself, with no iPhone: the same engine the phone runs, playing
/// through the watch's speaker (or headphones) and listening with its microphone.
///
/// It speaks the language of the watch's remote control: `state` is what the phone would send,
/// `perform` takes what the phone would be sent. So one screen on the watch drives either.
///
/// The watch's store owns the scripts (they come from the phone) and hands them over with
/// `adopt`; the audio the phone makes for them arrives in bundles (see `WatchAudio`). Lines
/// with no audio yet are read by the watch's own voices.
@Observable
package final class LocalRehearsal {
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let voices: Voices
    private let engine: RehearsalEngine
    /// The script being rehearsed here, if any.
    package private(set) var scriptID: UUID?
    @ObservationIgnored private var interruptions: NSObjectProtocol?

    /// `root`: where the watch's store keeps its scripts (the audio goes beside them).
    package init(root: URL? = nil, defaults: UserDefaults = .standard, cacheDirectory: URL? = nil) {
        settings = Settings(defaults: defaults)
        library = Library(root: root)
        voices = Voices(library: library, settings: settings, cacheDirectory: cacheDirectory)
        engine = RehearsalEngine(library: library, voices: voices, settings: settings)
        engine.onCursorMove = { [settings] scriptID, blockID in settings.setLastLine(blockID, in: scriptID) }
        // A call or an alarm: pause, so the rehearsal doesn't carry on unheard.
        interruptions = AudioSession.onInterruption { [weak self] in self?.engine.pause() }
        #if targetEnvironment(simulator)
        // Testing in the Simulator, where the speaker and microphone are the Mac's:
        // `SIMCTL_CHILD_LL_MUTED=1 SIMCTL_CHILD_LL_NO_MIC=1 xcrun simctl launch …`.
        let environment = ProcessInfo.processInfo.environment
        if environment["LL_MUTED"] != nil { isMuted = true }
        if environment["LL_NO_MIC"] != nil { usesMicrophone = false }
        #endif
    }

    /// Plays in silence (self-test only).
    package var isMuted = false {
        didSet {
            engine.player.muted = isMuted
            Chime.muted = isMuted
        }
    }

    /// Off, your lines end only when you tap ✓ (self-test only).
    package var usesMicrophone: Bool {
        get { engine.listener.usesMicrophone }
        set { engine.listener.usesMicrophone = newValue }
    }

    // MARK: Scripts

    /// The scripts as the watch's store now has them. A rehearsal of one that changed picks
    /// the changes up; of one that's gone, stops.
    package func adopt(_ scripts: [Script]) {
        let before = library.script(scriptID)
        library.adopt(scripts)
        guard let scriptID, let before else { return }
        guard let now = library.script(scriptID) else { return stop() }
        guard now != before else { return }
        if now.myCharacterIDs.isEmpty, engine.mode == .perform { engine.mode = .listen } else { engine.replan() }
    }

    /// A bundle of a script's audio arrived from the phone (`WatchAudio.Bundle`). False if it
    /// can't be read.
    @discardableResult
    package func addAudio(_ bundle: Data, to scriptID: UUID) -> Bool {
        guard var files = WatchAudio.Bundle.unpack(bundle), let i = files.firstIndex(where: { $0.name == WatchAudio.indexName }),
              let entries = try? Library.decoder.decode([ClipIndex.Entry].self, from: files[i].data) else { return false }
        files.remove(at: i)
        library.addClips(files, for: entries, to: scriptID)
        return true
    }

    package func removeAudio(for scriptID: UUID) {
        library.removeAudio(for: scriptID)
    }

    /// Whether a line would play in a voice from the phone, rather than be read by the watch.
    package func hasAudio(_ scriptID: UUID) -> Bool {
        library.hasAudio(scriptID)
    }

    // MARK: Rehearsing

    /// The rehearsal, as the remote control's screen shows it.
    package var state: RemoteState {
        engine.remoteState(open: scriptID, memory: settings.memoryLevel)
    }

    /// 0...1: how loud the voice speaking is, or yours while it's your line.
    package var level: Double {
        engine.isListening ? engine.listener.level : engine.player.level
    }

    /// How your lines are hidden while you say them.
    package var memoryLevel: MemoryLevel {
        get { settings.memoryLevel }
        set { settings.memoryLevel = newValue }
    }

    /// Does what a button asked. Returns why not, when it can't.
    @discardableResult
    package func perform(_ command: RemoteCommand) -> String? {
        switch command {
        case .state, .setMine, .download, .cancelDownload:
            break
        case .play(let id, let mode, let blocks):
            guard let script = library.script(id) else { return "That script isn't on this watch any more." }
            guard mode != .perform || !script.myCharacterIDs.isEmpty else { return "Choose the character you're playing first." }
            open(script)
            engine.mode = mode
            if let blocks, blocks.clamped(to: script.blocks.indices) == blocks, let first = script.blocks[blocks].first {
                // Starts at the scene and plays on past its end, rather than stopping there.
                engine.start(scriptID: id, from: first.id)
            } else if !engine.isActive {
                engine.resume(id)
            }
        case .playPause:
            guard let scriptID else { return "Choose a script first." }
            engine.togglePlayPause(for: scriptID)
        case .next:
            if let scriptID { engine.next(in: scriptID) }
        case .previous:
            if let scriptID { engine.previous(in: scriptID) }
        case .setMode(let mode):
            guard mode != .perform || library.script(scriptID)?.myCharacterIDs.isEmpty == false else { return "Choose the character you're playing first." }
            engine.mode = mode
        case .hint:
            engine.requestHint()
        case .done:
            engine.finishLine()
        case .skip:
            engine.skipLine()
        }
        return engine.errorMessage
    }

    /// Makes a script the one being rehearsed, at the line it was left on.
    private func open(_ script: Script) {
        guard scriptID != script.id else { return }
        engine.stop()
        scriptID = script.id
        if let line = settings.lastLine(in: script.id), script.index(ofBlock: line) != nil {
            engine.jump(to: line, in: script.id)
        } else if let first = script.blocks.first {
            engine.jump(to: first.id, in: script.id)
        }
    }

    /// Pauses, and gives the speaker and microphone back: the rehearsal's screen was left.
    /// It can be picked up where it was.
    package func rest() {
        engine.pause()
        engine.player.shutDown()
        AudioSession.deactivate()
    }

    /// Ends the rehearsal.
    package func stop() {
        engine.shutDown()
        scriptID = nil
    }
}
