import Foundation
import Observation
import LineLearnerCore

/// The app's object graph and the actions views share.
@Observable
final class PhoneModel {
    let settings: Settings
    let library: Library
    let voices: Voices
    let engine: RehearsalEngine

    /// Navigation: the open script, if any.
    var path: [UUID] = [] {
        didSet { if path != oldValue { scriptChanged(from: oldValue.last) } }
    }
    var openScriptID: UUID? { path.last }
    var openScript: Script? { library.script(openScriptID) }

    /// Your lines you've peeked at in Perform mode.
    var revealed: Set<UUID> = []

    /// An import in progress, for the progress overlay.
    struct Importing: Equatable {
        var name: String
        var progress: Double = 0
    }
    private(set) var importing: Importing?

    /// Something to tell the user (an import problem, a package from an older Mac version).
    struct Notice: Identifiable {
        let id = UUID()
        var title: String
        var message: String
    }
    var notice: Notice?

    @ObservationIgnored private var interruptions: NSObjectProtocol?
    @ObservationIgnored private var nowPlaying: NowPlaying?

    init(root: URL? = nil, defaults: UserDefaults = .standard) {
        settings = Settings(defaults: defaults)
        library = Library(root: root)
        voices = Voices(library: library, settings: settings)
        engine = RehearsalEngine(library: library, voices: voices, settings: settings)
        engine.onCursorMove = { [settings] scriptID, blockID in settings.setLastLine(blockID, in: scriptID) }
        // A phone call or an alarm: pause, so the rehearsal doesn't carry on unheard.
        interruptions = AudioSession.onInterruption { [weak self] in self?.engine.pause() }
        nowPlaying = NowPlaying(model: self)
        // Testing in the Simulator: `SIMCTL_CHILD_LL_IMPORT=<file> xcrun simctl launch …` imports it at launch.
        if let file = ProcessInfo.processInfo.environment["LL_IMPORT"] { open(URL(fileURLWithPath: file)) }
    }

    private func scriptChanged(from old: UUID?) {
        if old != nil { engine.shutDown() }
        revealed = []
        if let id = openScriptID, let script = library.script(id) {
            // Reopen where you left off, ready to play.
            if let line = settings.lastLine(in: id), script.index(ofBlock: line) != nil {
                engine.jump(to: line, in: id)
            } else if let first = script.blocks.first {
                engine.jump(to: first.id, in: id)
            }
        }
    }

    // MARK: Importing

    /// Imports a package or script (opened from Files, AirDrop or Mail), then opens it.
    func open(_ url: URL) {
        guard importing == nil else { return }
        let name = url.deletingPathExtension().lastPathComponent
        importing = Importing(name: name)
        Task {
            defer {
                importing = nil
                // Files opened from other apps are copied into Documents/Inbox: don't keep a second copy.
                if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
            }
            do {
                let result = try await library.importFile(url) { fraction in
                    Task { @MainActor in self.importing?.progress = fraction }
                }
                if path == [result.script.id] {
                    // The open script was shared again: start over with the new version.
                    engine.shutDown()
                    scriptChanged(from: nil)
                } else {
                    path = [result.script.id]
                }
                if result.needsNewerPackage {
                    notice = Notice(title: "No voices in this package",
                                    message: "“\(result.script.title)” was shared from an older version of Line Learner, so its audio can't be matched to the lines. This iPhone's own voices will read it for now.\n\nTo bring the Mac's voices, update Line Learner on your Mac and choose Share Script with Audio again.")
                }
            } catch {
                notice = Notice(title: "Couldn't open “\(name)”", message: error.localizedDescription)
            }
        }
    }

    // MARK: Casting yourself

    func toggleMe(_ roleID: UUID, in scriptID: UUID) {
        library.update(scriptID) { script in
            if script.myCharacterIDs.contains(roleID) { script.myCharacterIDs.remove(roleID) } else { script.myCharacterIDs.insert(roleID) }
        }
        revealed = []
        engine.replan()
    }

    func playNobody(in scriptID: UUID) {
        library.update(scriptID) { $0.myCharacterIDs = [] }
        // Perform mode needs someone to play; with nobody, it's Listen.
        if engine.mode == .perform { engine.mode = .listen } else { engine.replan() }
    }

    func toggleRevealed(_ blockID: UUID) {
        if revealed.contains(blockID) { revealed.remove(blockID) } else { revealed.insert(blockID) }
    }

    func delete(_ scriptID: UUID) {
        if openScriptID == scriptID { path = [] }
        library.delete(scriptID)
    }
}
