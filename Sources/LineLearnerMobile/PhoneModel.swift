#if !os(watchOS)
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
    let supporter: Supporter

    /// The theme on screen: the one chosen, unless it's a supporter's theme and the purchase isn't
    /// (or is no longer) owned.
    var theme: AppTheme { AppTheme.shown(settings.theme, isSupporter: supporter.isSupporter) }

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

    /// A file to add as a new script (a PDF, say, opened in Greenroom from another app): shows Add Script.
    var adding: AddRequest?
    struct AddRequest: Identifiable {
        let id = UUID()
        var url: URL?
    }
    /// A script just added here: its page asks who you're playing as it opens.
    var askPartFor: UUID?

    @ObservationIgnored private var interruptions: NSObjectProtocol?
    @ObservationIgnored private var nowPlaying: NowPlaying?
    /// The Apple Watch app, if this iPhone has one: its scripts and its remote control.
    @ObservationIgnored private(set) var watch: WatchLink?

    /// The app's one model. Made at launch rather than with the first screen: the watch can
    /// wake the app in the background, where no screen is ever shown.
    static let shared = PhoneModel(connectsToWatch: true)

    init(root: URL? = nil, defaults: UserDefaults = .standard, connectsToWatch: Bool = false) {
        settings = Settings(defaults: defaults)
        // Only the app itself (the one model that talks to the watch) talks to the App Store.
        supporter = Supporter(defaults: defaults, connectsToStore: connectsToWatch)
        library = Library(root: root)
        voices = Voices(library: library, settings: settings)
        engine = RehearsalEngine(library: library, voices: voices, settings: settings)
        engine.onCursorMove = { [settings] scriptID, blockID in settings.setLastLine(blockID, in: scriptID) }
        // A phone call or an alarm: pause, so the rehearsal doesn't carry on unheard.
        interruptions = AudioSession.onInterruption { [weak self] in self?.engine.pause() }
        nowPlaying = NowPlaying(model: self)
        if connectsToWatch { watch = WatchLink(model: self) }
        #if targetEnvironment(simulator)
        // Testing in the Simulator: `SIMCTL_CHILD_LL_IMPORT=<file> xcrun simctl launch …` imports it at launch.
        if let file = ProcessInfo.processInfo.environment["LL_IMPORT"] { open(URL(fileURLWithPath: file)) }
        // And `SIMCTL_CHILD_LL_SHEET=settings` opens the first script, with that sheet over it.
        if ProcessInfo.processInfo.environment["LL_SHEET"] != nil, let first = library.scripts.first { path = [first.id] }
        // And `SIMCTL_CHILD_LL_ADD=<file>` opens Add Script reading that file.
        if let file = ProcessInfo.processInfo.environment["LL_ADD"] { adding = AddRequest(url: URL(fileURLWithPath: file)) }
        #endif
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

    /// Imports a package or script (opened from Files, AirDrop or Mail), then opens it. Any
    /// other file (a PDF, a Final Draft script) is read and laid out in Add Script.
    func open(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ext == Library.scriptExtension || ext == Library.packageExtension else {
            adding = AddRequest(url: url)
            return
        }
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
                                    message: "“\(result.script.title)” was shared from an older version of Greenroom, so its audio can't be matched to the lines. This \(Screen.deviceName)'s own voices will read it for now.\n\nTo bring the Mac's voices, update Greenroom on your Mac and choose Share Script with Audio again.")
                }
            } catch {
                notice = Notice(title: "Couldn't open “\(name)”", message: error.localizedDescription)
            }
        }
    }

    // MARK: Adding scripts

    /// A script read on this phone: added, opened, and asking who you're playing.
    func add(_ result: ParseResult, title: String, author: String, source: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let script = Script(title: trimmed.isEmpty ? "Untitled Script" : trimmed, author: author.trimmingCharacters(in: .whitespacesAndNewlines),
                            characters: result.characters, blocks: result.blocks, sourceText: source)
        library.add(script)
        askPartFor = script.id
        path = [script.id]
    }

    /// The first time the app opens, it comes with a short scene to try (and the tutorial).
    func welcomeIfFresh() {
        #if targetEnvironment(simulator)
        // UI tests: `LL_SKIP_WELCOME=1` starts as if it's been opened before.
        if ProcessInfo.processInfo.environment["LL_SKIP_WELCOME"] != nil { return }
        #endif
        guard !settings.hasWelcomed else { return }
        settings.hasWelcomed = true
        if library.scripts.isEmpty { addSample() }
        showTutorial = true
    }

    /// The tutorial: shown the first time, and from Settings.
    var showTutorial = false

    func addSample() {
        let result = ScriptParser().parse(SampleScript.fountain)
        let script = Script(title: result.title ?? "The Box", author: result.author ?? "",
                            characters: result.characters, blocks: result.blocks, sourceText: SampleScript.fountain)
        library.add(script)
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

    // MARK: Apple Watch

    /// The rehearsal as the watch shows it.
    var remoteState: RemoteState {
        engine.remoteState(open: openScriptID, memory: settings.memoryLevel)
    }

    /// Does what the watch asked. Returns why not, when it can't.
    @discardableResult
    func perform(_ command: RemoteCommand) -> String? {
        switch command {
        case .state:
            break
        case .play(let scriptID, let mode, let blocks):
            guard let script = library.script(scriptID) else { return "That script isn't on your iPhone any more." }
            if mode == .perform {
                guard !script.myCharacterIDs.isEmpty else { return "Choose the character you're playing first." }
                // iOS doesn't let an app in the background turn the microphone on, only keep it on.
                guard !Screen.isInBackground || engine.listener.isMicrophoneOpen else { return "Open Greenroom on your iPhone to perform." }
            }
            if openScriptID != scriptID { path = [scriptID] }
            engine.mode = mode
            if let blocks, blocks.clamped(to: script.blocks.indices) == blocks, let first = script.blocks[blocks].first {
                engine.start(scriptID: scriptID, from: first.id, range: blocks)
            } else if !engine.isActive {
                engine.resume(scriptID)
            }
        case .playPause:
            guard let id = openScriptID else { return "Open a script first." }
            engine.togglePlayPause(for: id)
        case .next:
            if let id = openScriptID { engine.next(in: id) }
        case .previous:
            if let id = openScriptID { engine.previous(in: id) }
        case .setMode(let mode):
            guard mode != .perform || openScript?.myCharacterIDs.isEmpty == false else { return "Choose the character you're playing first." }
            engine.mode = mode
        case .hint:
            engine.requestHint()
        case .done:
            engine.finishLine()
        case .skip:
            engine.skipLine()
        case .setMine(let scriptID, let characters):
            guard let script = library.script(scriptID) else { break }
            let mine = Set(characters).intersection(script.characters.map(\.id))
            guard mine != script.myCharacterIDs else { break }
            library.update(scriptID) { $0.myCharacterIDs = mine }
            if openScriptID == scriptID {
                revealed = []
                if mine.isEmpty, engine.mode == .perform { engine.mode = .listen } else { engine.replan() }
            }
        case .download(let scriptID, let version, let have):
            watch?.download(scriptID, version: version, have: Set(have))
        case .cancelDownload(let scriptID):
            watch?.cancelDownload(scriptID)
        }
        return engine.errorMessage
    }
}
#endif
