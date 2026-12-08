#if !os(watchOS)
import AVFoundation
import Foundation
import Observation
import KokoroVoice
import LineLearnerCore

/// The app's object graph and the actions views share.
@Observable
final class PhoneModel {
    let settings: Settings
    let library: Library
    let voices: Voices
    let engine: RehearsalEngine
    /// How long you've rehearsed each script on this iPhone, for the library.
    let practice: PracticeTracker
    /// Kokoro's voices: downloading them, and whether they're here.
    let kokoro: KokoroInstaller

    /// The theme on screen.
    var theme: AppTheme { settings.theme }

    /// Navigation: the open script, if any.
    var path: [UUID] = [] {
        didSet { if path != oldValue { scriptChanged(from: oldValue.last) } }
    }
    var openScriptID: UUID? { path.last }
    var openScript: Script? { library.script(openScriptID) }

    /// Your lines you've peeked at in Perform mode.
    var revealed: Set<UUID> = []
    /// A line the script view should scroll to now (a scene or bookmark jump), then clears.
    var scrollTarget: UUID?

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
        library = Library(root: root)
        voices = Voices(library: library, settings: settings)
        engine = RehearsalEngine(library: library, voices: voices, settings: settings)
        kokoro = KokoroInstaller(model: KokoroModel.installed ?? .recommended)
        kokoro.onChange = { [voices, engine] in
            voices.refreshKokoro()
            voices.clearCache()
            engine.replan()
        }
        engine.onCursorMove = { [settings] scriptID, blockID in settings.setLastLine(blockID, in: scriptID) }
        practice = PracticeTracker(log: settings.practiceLog,
                                   playing: { [engine] in engine.isActive ? engine.scriptID : nil },
                                   save: { [settings] in settings.practiceLog = $0 })
        // A phone call or an alarm: pause, so the rehearsal doesn't carry on unheard.
        interruptions = AudioSession.onInterruption { [weak self] in self?.engine.pause() }
        nowPlaying = NowPlaying(model: self)
        if connectsToWatch {
            #if !os(watchOS)
            let coding = Library.syncCoding()
            library.sync = ScriptSync(library: .init(
                scripts: { [library] in library.scripts },
                take: { [library] in library.take($0) },
                delete: { [weak self] in self?.delete($0) },
                encode: coding.encode, decode: coding.decode))
            #endif
            watch = WatchLink(model: self)
            voices.removeClippedSpeedCopies(defaults: defaults)
            compressOldClips(defaults: defaults)
        }
        #if targetEnvironment(simulator)
        // Testing in the Simulator: `SIMCTL_CHILD_LL_IMPORT=<file> xcrun simctl launch …` imports it at launch.
        if let file = ProcessInfo.processInfo.environment["LL_IMPORT"] { open(URL(fileURLWithPath: file)) }
        // And `SIMCTL_CHILD_LL_SHEET=settings` opens the first script, with that sheet over it.
        if ProcessInfo.processInfo.environment["LL_SHEET"] != nil, let first = library.scripts.first { path = [first.id] }
        // And `SIMCTL_CHILD_LL_ADD=<file>` opens Add Script reading that file.
        if let file = ProcessInfo.processInfo.environment["LL_ADD"] { adding = AddRequest(url: URL(fileURLWithPath: file)) }
        // And `SIMCTL_CHILD_LL_KOKORO_CHECK=1` reads a line of each character in the sample scene with
        // Kokoro, cast as a new script would be, into Documents/kokoro-check.txt.
        if ProcessInfo.processInfo.environment["LL_KOKORO_CHECK"] != nil { Task { await kokoroCheck() } }
        #endif
    }

    /// Clips kept before they were stored compressed (up to a gigabyte for a couple of plays),
    /// compressed in the background, once. They play as they are meanwhile.
    private func compressOldClips(defaults: UserDefaults) {
        #if canImport(KokoroVoice)
        let done = "compressedClips"
        guard !defaults.bool(forKey: done) else { return }
        let directories = [library.audioDirectory, voices.spokenDirectory, voices.speedDirectory]
        Task {
            _ = await Task.detached(priority: .utility) { ClipEncoding.compressAll(in: directories) }.value
            defaults.set(true, forKey: done)
        }
        #endif
    }

    #if targetEnvironment(simulator)
    private func kokoroCheck() async {
        var report = ["model: \(KokoroModel.installed?.folderName ?? "none") hasKokoro: \(voices.hasKokoro)"]
        let result = ScriptParser().parse(SampleScript.fountain)
        var script = Script(title: "Check", author: "", characters: result.characters, blocks: result.blocks, sourceText: SampleScript.fountain)
        cast(&script)
        for role in script.characters.filter(\.isIndividual) {
            guard let line = ScriptCasting.auditionLine(for: role.id, in: script) else { continue }
            let parts = voices.parts(for: .character(role.id), text: line, direction: nil, in: script)
            let start = Date()
            do {
                let url = try await voices.file(for: parts[0])
                let file = try AVAudioFile(forReading: url)
                report.append(String(format: "%@ → %@ (%@): %.1f s of audio in %.1f s", role.name, "\(parts[0].source)".prefix(60).description,
                                     role.voice?.voiceID ?? "-", Double(file.length) / file.processingFormat.sampleRate, Date().timeIntervalSince(start)))
            } catch {
                report.append("\(role.name): failed: \(error.localizedDescription)")
            }
        }
        // Preparing the whole scene: every line made and kept, then let go again.
        library.add(script)
        let options = engine.options(for: script)
        let start = Date()
        do {
            try await voices.prepare(script, options: options) { _, _ in }
            let count = voices.preparedCount(of: script, options: options)
            report.append(String(format: "prepared %d of %d lines in %.1f s, %d KB kept", count.done, count.total,
                                 Date().timeIntervalSince(start), Int(voices.preparedBytes / 1000)))
            let again = Date()
            try await voices.prepare(script, options: options) { _, _ in }
            report.append(String(format: "preparing again: %.2f s", Date().timeIntervalSince(again)))
            voices.removePrepared(script.id)
            report.append("after removing: \(voices.preparedCount(of: script, options: options).done) kept, \(voices.preparedBytes) bytes")
        } catch {
            report.append("prepare failed: \(error.localizedDescription)")
        }
        library.delete(script.id)
        let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("kokoro-check.txt")
        try? (report.joined(separator: "\n") + "\ndone\n").write(to: out, atomically: true, encoding: .utf8)
    }
    #endif

    /// Moves the rehearsal cursor to a line and scrolls the page there, even if you were reading elsewhere.
    func goTo(_ blockID: UUID, in scriptID: UUID) {
        engine.jump(to: blockID, in: scriptID)
        scrollTarget = blockID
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
        guard SharedFile.isShared(url) else {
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
                                    message: "“\(result.script.title)” was shared from an older version of Greenroom, so its audio can't be matched to the lines. This \(Screen.deviceName)'s voices will read it instead.")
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
        var script = Script(title: trimmed.isEmpty ? "Untitled Script" : trimmed, author: author.trimmingCharacters(in: .whitespacesAndNewlines),
                            characters: result.characters, blocks: result.blocks, sourceText: source)
        cast(&script)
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
        var script = Script(title: result.title ?? "The Box", author: result.author ?? "",
                            characters: result.characters, blocks: result.blocks, sourceText: SampleScript.fountain)
        cast(&script)
        library.add(script)
    }

    // MARK: Voices

    /// Gives every character without a Kokoro voice one that suits them (all of them, with `again`).
    private func cast(_ script: inout Script, again: Bool = false) {
        if !again {
            for i in script.characters.indices where !KokoroVoices.isKokoro(script.characters[i].voice) { script.characters[i].voice = nil }
        }
        let result = KokoroVoices.cast(script, onlyUncast: !again)
        for i in script.characters.indices {
            if let voice = result.voices[script.characters[i].id] { script.characters[i].voice = voice }
        }
        if again || !KokoroVoices.isKokoro(script.narrator) { script.narrator = result.narrator }
    }

    /// Casts the whole script afresh.
    func recast(_ scriptID: UUID) {
        library.update(scriptID) { cast(&$0, again: true) }
        // Lines shared from a Mac in the old voices would otherwise still play.
        if library.hasAudio(scriptID) { library.removeAudio(for: scriptID) }
        if openScriptID == scriptID { engine.replan() }
    }

    /// Gives a character (or, with no character, the narrator) a voice chosen in the cast sheet.
    func setVoice(_ voice: VoiceSelection, for roleID: UUID?, in scriptID: UUID) {
        library.update(scriptID) { script in
            if let roleID {
                if let i = script.characters.firstIndex(where: { $0.id == roleID }) { script.characters[i].voice = voice }
            } else {
                script.narrator = voice
            }
        }
        // Their lines shared from a Mac in the old voice would otherwise still play.
        library.removeAudio(for: roleID.map(Speaker.character) ?? .narrator, in: scriptID)
        if openScriptID == scriptID { engine.replan() }
    }

    /// The voices to try for a character: the one they have, and the best few others.
    func auditions(for roleID: UUID, in script: Script, count: Int = 4) -> [VoiceSelection] {
        ScriptCasting.auditions(for: roleID, in: script, voices: KokoroVoices.offered, providerID: KokoroVoices.providerID,
                                supportsPitch: true, count: count)
    }

    /// Plays a voice saying a line, for the cast sheet. Nil when nothing is being tried.
    private(set) var auditioning: VoiceSelection?
    @ObservationIgnored private var auditionTask: Task<Void, Never>?

    func audition(_ voice: VoiceSelection, saying text: String) {
        let stop = auditioning == voice
        stopAudition()
        guard !stop else { return }
        engine.pause()
        auditioning = voice
        auditionTask = Task {
            defer { if auditioning == voice { auditioning = nil } }
            let part = Voices.Part(source: .kokoro(text: SpeechText.forVoice(text), voiceID: voice.voiceID, pitch: voice.pitch))
            do {
                let url = try await voices.file(for: part)
                try Task.checkCancellation()
                try await auditionPlayer.play([url])
            } catch is CancellationError {
            } catch {
                notice = Notice(title: "Couldn't play that voice", message: error.localizedDescription)
            }
        }
    }

    func stopAudition() {
        auditionTask?.cancel()
        auditionTask = nil
        auditionPlayer.stop()
        auditioning = nil
    }

    @ObservationIgnored private let auditionPlayer = ClipPlayer()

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
        if preparing?.scriptID == scriptID { stopPreparing() }
        voices.removePrepared(scriptID)
        library.delete(scriptID)
        practice.forget(scriptID)
    }

    // MARK: Preparing a whole script

    /// A script's lines being made ahead, all of them, to keep.
    struct Preparing: Equatable {
        var scriptID: UUID
        var done = 0
        var total = 0
    }
    private(set) var preparing: Preparing?
    /// Bumped when prepared lines are added or removed, so what shows them redraws.
    private(set) var preparedVersion = 0
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    /// How much of a script is prepared, as things stand.
    func preparedCount(of scriptID: UUID) -> (done: Int, total: Int) {
        _ = preparedVersion
        guard let script = library.script(scriptID) else { return (0, 0) }
        return voices.preparedCount(of: script, options: engine.options(for: script))
    }

    /// Makes every line of a script now, one after another (after anything the rehearsal is
    /// waiting for), and keeps them: it then plays offline and never waits. One script at a time.
    func prepare(_ scriptID: UUID) {
        guard let script = library.script(scriptID), preparing == nil else { return }
        preparing = Preparing(scriptID: scriptID)
        Screen.keepAwake(true)
        prepareTask = Task {
            defer {
                preparing = nil
                prepareTask = nil
                preparedVersion += 1
                if !engine.isActive { Screen.keepAwake(false) }
            }
            do {
                try await voices.prepare(script, options: engine.options(for: script)) { done, total in
                    self.preparing?.done = done
                    self.preparing?.total = total
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                notice = Notice(title: "Couldn't prepare “\(script.title)”", message: error.localizedDescription)
            }
        }
    }

    func stopPreparing() {
        prepareTask?.cancel()
        voices.stopPreparing()
    }

    /// Lets go of a script's prepared lines. They're made again as you rehearse, as before.
    func removePrepared(_ scriptID: UUID) {
        if preparing?.scriptID == scriptID { stopPreparing() }
        voices.removePrepared(scriptID)
        preparedVersion += 1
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
                // Starts at the scene and plays on past its end, rather than stopping there.
                engine.start(scriptID: scriptID, from: first.id)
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
