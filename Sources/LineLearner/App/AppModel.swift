import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import LineLearnerCore

/// Root object graph. One instance, injected through the SwiftUI environment.
@Observable
final class AppModel {
    let settings: AppSettings
    let store: ScriptStore
    let voices: VoiceService
    let engine: RehearsalEngine
    /// How long you've rehearsed each script on this Mac, for the sidebar.
    let practice: PracticeTracker
    let preparer: AudioPreparer
    let previewPlayer = ClipPlayer()
    let localModels = LocalModels()
    let openRouter = OpenRouterAccount()
    /// The theme on screen.
    var theme: AppTheme { settings.theme }
    @ObservationIgnored private var mediaKeys: MediaKeys?

    var selectedScriptID: UUID? {
        didSet {
            guard oldValue != selectedScriptID else { return }
            engine.stop()
            revealed = []
            chosenSceneStart = nil
            flashBlockID = nil
            editingBlockID = nil
            places.lastScriptID = selectedScriptID
            savePlaces()
            restorePlace()
        }
    }
    var showImport = false
    var showExport = false
    var showPrepareAudio = false
    /// The script "Send Script with Audio" is packing, for its sheet.
    var sendingWithAudio: UUID?
    var showFind = false
    /// What Find Line is searching for. Kept here, not in the view that opens it: the search lives in a
    /// toolbar popover, which doesn't redraw when its parent's state changes (stale results).
    var findQuery = ""
    /// Settings opens on this tab next (e.g. Voices from the Cast panel).
    var settingsTab: Int?
    var recordingSession: RecordingSession?
    var showInspector = true
    var editingBlockID: UUID? {
        didSet {
            // A line added by hand and closed without typing anything is removed again. (Not one
            // with words still in its editor: they're saved as the editor closes, just after this.)
            let draft = editorDraft
            editorDraft = ""
            guard let old = oldValue, old != editingBlockID,
                  draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let script = store.scripts.first(where: { $0.index(ofBlock: old) != nil }),
                  let block = script.blocks.first(where: { $0.id == old }),
                  block.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            update(script.id) { $0.blocks.removeAll { $0.id == old } }
        }
    }
    /// The words in the open line editor, not yet saved.
    @ObservationIgnored var editorDraft = ""
    /// Bumped by Save and Add Next Line (⌘Return while a line is open): the open editor saves its
    /// line and opens a new one below it.
    var nextLineRequests = 0
    /// Block the reader should scroll to (scene navigation).
    var scrollTarget: UUID?
    /// Whether the rehearsal's current line is above (true) or below (false) the part of the
    /// script on screen; nil while it's in view. The rehearsal bar then offers a button back.
    var currentLineIsAbove: Bool?
    /// A block that briefly lights up so you can see where a jump landed.
    var flashBlockID: UUID?
    /// The bookmark whose name is being typed (just added, or Rename…).
    var renamingBookmark: BookmarkRename?
    /// The scene last chosen in the sidebar (used when there's no rehearsal cursor to follow).
    var chosenSceneStart: Int?
    /// Lines the actor tapped to peek at while hidden.
    var revealed: Set<UUID> = []
    var previewingVoice: VoiceSelection?
    var alert: String?
    /// A file to open in the import sheet (Finder, the File menu, a drop).
    var importRequest: URL?

    func requestImport(_ url: URL) {
        importRequest = url
    }

    init(storeDirectory: URL? = nil) {
        let settings = AppSettings()
        let store = ScriptStore(directory: storeDirectory)
        let voices = VoiceService(settings: settings)
        self.settings = settings
        self.store = store
        self.voices = voices
        let engine = RehearsalEngine(store: store, voices: voices, settings: settings)
        self.engine = engine
        // Beside the library (a test run's own library keeps its own).
        let practiceURL = store.directory.appendingPathComponent("practice.json")
        practice = PracticeTracker(
            log: (try? JSONDecoder().decode(PracticeLog.self, from: Data(contentsOf: practiceURL))) ?? PracticeLog(),
            playing: { [engine] in engine.isActive ? engine.scriptID : nil },
            save: { log in try? JSONEncoder().encode(log).write(to: practiceURL, options: .atomic) })
        self.preparer = AudioPreparer(voices: voices)
        openRouter.onChange = { [voices] in voices.signInChanged() }
        placesURL = store.directory.appendingPathComponent("places.json")
        places = (try? JSONDecoder().decode(Places.self, from: Data(contentsOf: placesURL))) ?? Places()
        selectedScriptID = store.script(places.lastScriptID)?.id ?? store.scripts.first?.id
        engine.onCursorMove = { [weak self] scriptID, blockID in
            self?.places.lines[scriptID] = blockID
            self?.savePlaces()
        }
        restorePlace()
        Task { await voices.loadVoices(AppleSpeechProvider.providerID) }
        // Only the app itself: test runs (given a library of their own) share this Mac's cache.
        if storeDirectory == nil {
            let coding = ScriptStore.syncCoding()
            store.sync = ScriptSync(library: .init(
                scripts: { [store] in store.scripts },
                take: { [store] in store.take($0) },
                delete: { [weak self] in self?.deleteScript($0) },
                encode: coding.encode, decode: coding.decode))
            voices.removeClippedSpeedCopies()
            voices.compressOldClips()
        }
        mediaKeys = MediaKeys(model: self)
        localModels.onChange = { [weak self] in
            Task {
                guard let self else { return }
                await self.voices.loadVoices(KokoroProvider.providerID, force: true)
                // Kokoro was downloaded from a script's Cast panel: that script gets its voices now.
                guard self.voices.provider(KokoroProvider.providerID).isReady else { return }
                let waiting = self.recastWhenKokoroArrives
                self.recastWhenKokoroArrives = []
                for id in waiting { await self.recast(id, providerID: KokoroProvider.providerID) }
            }
        }
    }

    var selectedScript: Script? { store.script(selectedScriptID) }

    // MARK: Picking up where you left off

    /// The line you were on in each script, and the script that was open, so reopening the app
    /// (or going back to a script) carries on from there. Kept beside the library it belongs to.
    private struct Places: Codable {
        var lastScriptID: UUID?
        var lines: [UUID: UUID] = [:]
    }
    @ObservationIgnored private var places = Places()
    @ObservationIgnored private var placesURL: URL

    private func savePlaces() {
        try? JSONEncoder().encode(places).write(to: placesURL, options: .atomic)
    }

    /// Puts the rehearsal cursor back on the selected script's last line (without playing).
    private func restorePlace() {
        guard let script = selectedScript, let line = places.lines[script.id], script.index(ofBlock: line) != nil,
              engine.mode == .listen || !script.myCharacterIDs.isEmpty else { return }
        engine.jump(to: line, in: script.id)
        engine.clearError() // a line with nothing left to rehearse after it just stays unplaced
    }

    /// Scripts to cast with Kokoro as soon as it's downloaded (see `VoicesBanner`).
    @ObservationIgnored var recastWhenKokoroArrives: Set<UUID> = []

    /// Whether everyone in a script is still read by Apple's built-in voices (or by nobody yet).
    func usesOnlyAppleVoices(_ script: Script) -> Bool {
        let cast = script.characters.filter(\.isIndividual).map(\.voice) + [script.narrator]
        return cast.allSatisfy { $0 == nil || $0?.providerID == AppleSpeechProvider.providerID }
    }

    /// Casts a whole script afresh with one kind of voice.
    func recast(_ id: UUID, providerID: String) async {
        guard var copy = store.script(id) else { return }
        await voices.autoCast(&copy, providerID: providerID)
        // Write only the voices, by character, into the script that was cast — even if
        // another script was selected or the cast was edited while voices loaded.
        let cast = Dictionary(uniqueKeysWithValues: copy.characters.map { ($0.id, $0.voice) })
        update(id) { s in
            for i in s.characters.indices { if let v = cast[s.characters[i].id] { s.characters[i].voice = v } }
            s.narrator = copy.narrator
        }
        if let error = voices.catalogErrors[providerID] { alert = error }
    }

    /// The default voice provider, or Apple's voices when it isn't set up (not signed in, model not downloaded), so a new
    /// script is never cast with voices that can't speak.
    var castingProviderID: String {
        voices.provider(settings.defaultProviderID).isReady ? settings.defaultProviderID : AppleSpeechProvider.providerID
    }

    // MARK: Creating scripts

    /// Creates a script from an analysis and immediately casts voices, so it's playable at once.
    @discardableResult
    func createScript(from result: ParseResult, title: String, author: String, source: String) async -> Script {
        var script = Script(title: title.isEmpty ? "Untitled Script" : title, author: author,
                            characters: result.characters, blocks: result.blocks, sourceText: source)
        await voices.autoCast(&script, providerID: castingProviderID)
        if script.characters.contains(where: { $0.voice == nil }) {
            await voices.autoCast(&script, providerID: AppleSpeechProvider.providerID, onlyUncast: true)
        }
        store.add(script)
        selectedScriptID = script.id
        return script
    }

    /// The tutorial: shown the first time, and from the Help menu.
    var showTutorial = false

    /// On a Mac with Siri's expressive voices, new scripts are cast with them (through the Apple
    /// voices, where they rank first). Done once, the first time they're found: a default chosen
    /// in Settings after that is kept. Scripts you already have keep their voices.
    func preferExpressiveSiriVoices() async {
        let key = "switchedToExpressiveSiri"
        guard !UserDefaults.standard.bool(forKey: key), await SiriAssistantVoices.hasExpressiveVoices() else { return }
        UserDefaults.standard.set(true, forKey: key)
        settings.defaultProviderID = AppleSpeechProvider.providerID
    }

    /// The first time the app opens, it comes with a short scene to try, and the tutorial.
    func welcomeIfFresh() async {
        guard !settings.hasWelcomed else { return }
        settings.hasWelcomed = true
        if store.scripts.isEmpty { await loadSample() }
        showTutorial = true
    }

    func loadSample() async {
        let text = SampleScript.fountain
        let result = ScriptParser().parse(text)
        await createScript(from: result, title: result.title ?? "The Box", author: result.author ?? "", source: text)
    }

    /// Deletes a script (to the Trash): stops its rehearsal and any audio being rendered for it,
    /// and selects the next script rather than dropping back to the welcome screen.
    func deleteScript(_ id: UUID) {
        if preparer.job?.scriptID == id { preparer.cancel(); preparer.dismiss() }
        if selectedScriptID == id {
            let scripts = store.scripts
            let index = scripts.firstIndex { $0.id == id } ?? 0
            let next = scripts.indices.contains(index + 1) ? scripts[index + 1] : index > 0 ? scripts[index - 1] : nil
            selectedScriptID = next?.id
        }
        store.delete(id)
        practice.forget(id)
        places.lines[id] = nil
        savePlaces()
    }

    /// Sidebar scene click: scroll there, flash its heading, and put the rehearsal cursor on its
    /// first line so ▶ starts from there (a run in progress carries on from the new scene).
    func goToScene(_ scene: SceneRange, in script: Script) {
        guard script.blocks.indices.contains(scene.range.lowerBound) else { return }
        chosenSceneStart = scene.range.lowerBound
        goToBlock(scene.headingID ?? script.blocks[scene.range.lowerBound].id, in: script)
    }

    /// Scrolls to a line, lights it up, and moves the rehearsal cursor there so Play starts from it.
    func goToBlock(_ target: UUID, in script: Script) {
        scrollTarget = target
        flashBlockID = target
        // In Perform mode with no character chosen there's nothing to cue up; don't pop an error.
        if engine.mode == .listen || !script.myCharacterIDs.isEmpty {
            engine.jump(to: target, in: script.id)
        }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if flashBlockID == target { flashBlockID = nil }
        }
    }

    // MARK: Bookmarks

    /// Bookmarks a line under a suggested name, then asks for a better one (Cancel keeps it).
    func addBookmark(onBlock blockID: UUID, in script: Script) {
        var added: Bookmark?
        update(script.id) { added = $0.addBookmark(onBlock: blockID) }
        if let added { renamingBookmark = BookmarkRename(scriptID: script.id, bookmark: added) }
    }

    /// Bookmarks the line the rehearsal is on (Rehearse ▸ Bookmark Current Line).
    func bookmarkCurrentLine() {
        guard let script = selectedScript, engine.scriptID == script.id, let id = engine.currentBlockID else { return }
        if script.bookmark(onBlock: id) == nil { addBookmark(onBlock: id, in: script) }
    }

    /// The next (or previous) bookmark from where the rehearsal is, for the menu's shortcuts.
    func goToBookmark(after: Bool) {
        guard let script = selectedScript else { return }
        let marks = script.orderedBookmarks
        let here = engine.scriptID == script.id ? engine.currentBlockID.flatMap(script.index(ofBlock:)) : nil
        let target = after ? marks.first { $0.index > here ?? -1 } : marks.last { $0.index < here ?? Int.max }
        if let target { goToBlock(target.bookmark.blockID, in: script) }
    }

    /// The scene the rehearsal cursor is in (or the one last chosen), for the sidebar highlight.
    func activeScene(in script: Script) -> SceneRange? {
        let scenes = script.scenes
        if engine.scriptID == script.id, let id = engine.currentBlockID, let index = script.index(ofBlock: id) {
            return scenes.first { $0.range.contains(index) }
        }
        return chosenSceneStart.flatMap { start in scenes.first { $0.range.lowerBound == start } }
    }

    /// Pre-renders the first lines of a script so pressing play starts immediately.
    func warmUp(_ script: Script) {
        let requests = RehearsalPlanner.steps(for: script, options: engine.options(for: script)).prefix(6).flatMap { step -> [SpeechRequest] in
            guard case .speak(let who, let text, let direction) = step.action else { return [] }
            return voices.requests(for: who, text: text, direction: direction, in: script)
        }
        voices.prefetch(requests, speed: settings.playbackRate)
    }

    // MARK: Packages (script + audio)

    /// Every clip this script uses in rehearsal, given current reading settings.
    func audioRequests(for script: Script) -> [SpeechRequest] {
        voices.allRequests(for: script, readDirections: settings.readStageDirections, readHeadings: settings.readSceneHeadings,
                           cueWords: RehearsalDefaults.cueWords)
    }

    /// Opens a script with audio (`.greenroom`, or `.linelearnerpack` from before): the audio goes into this Mac's cache, the script into the library.
    /// Throws, so the caller shows the error where the user is looking (e.g. inside the import sheet).
    @discardableResult
    func importPackage(_ url: URL) async throws -> Script {
        let (script, copied) = try await ScriptPackage.unpack(url, cacheDirectory: voices.cacheDirectory)
        var imported = script
        imported.id = UUID()
        imported.updatedAt = .now
        // Voices unavailable on this Mac (e.g. no key) still play from the included audio.
        store.add(imported)
        selectedScriptID = imported.id
        voices.refreshCacheSize()
        let missing = audioRequests(for: imported).filter { voices.cachedURL(for: $0) == nil }.count
        if missing > 0 { alert = "Imported “\(imported.title)” with \(copied) audio files. \(missing) lines have no audio yet and will be rendered when played." }
        return imported
    }

    // MARK: Editing helpers

    /// Changes a script — the selected one unless `id` is given. Pass the id for anything that
    /// finishes after an `await`, so a script switched to meanwhile is never written to.
    /// Edits to lines or the cast re-plan a rehearsal of that script, so it never speaks stale text.
    func update(_ id: UUID? = nil, _ change: (inout Script) -> Void) {
        guard let id = id ?? selectedScriptID, let before = store.script(id) else { return }
        store.update(id, change)
        guard engine.scriptID == id, let after = store.script(id),
              before.blocks != after.blocks || before.characters.map(\.id) != after.characters.map(\.id) else { return }
        engine.replan()
    }

    // MARK: Deleting lines

    /// Deletes a block, undoably (Edit ▸ Undo / ⌘Z puts it back where it was; ⌘⇧Z deletes it again).
    func deleteBlock(_ blockID: UUID, in scriptID: UUID, undoManager: UndoManager?) {
        guard let script = store.script(scriptID), let i = script.index(ofBlock: blockID) else { return }
        let removed = script.blocks[i]
        // The page it started now starts with the block after it.
        let handsPageOn = removed.page != nil && i + 1 < script.blocks.count && script.blocks[i + 1].page == nil
        let nextID = handsPageOn ? script.blocks[i + 1].id : nil
        update(scriptID) { s in
            guard let i = s.index(ofBlock: blockID) else { return }
            if let nextID, let n = s.index(ofBlock: nextID) { s.blocks[n].page = removed.page }
            s.blocks.remove(at: i)
        }
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.restoreBlock(removed, at: i, takingPageFrom: nextID, in: scriptID, undoManager: undoManager)
            }
        }
        undoManager.setActionName("Delete Block")
    }

    private func restoreBlock(_ block: Block, at index: Int, takingPageFrom nextID: UUID?, in scriptID: UUID, undoManager: UndoManager) {
        update(scriptID) { s in
            guard s.index(ofBlock: block.id) == nil else { return }
            if let nextID, let n = s.index(ofBlock: nextID) { s.blocks[n].page = nil }
            s.blocks.insert(block, at: min(index, s.blocks.count))
        }
        if selectedScriptID == scriptID { scrollTarget = block.id }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.deleteBlock(block.id, in: scriptID, undoManager: undoManager)
            }
        }
        undoManager.setActionName("Delete Block")
    }

    // MARK: Adding lines

    /// Adds an empty line next to `blockID` (or at the end) and opens it for typing. Left empty,
    /// it's removed again when the editor closes. `speaker` is chosen already (the next line of a
    /// run typed with ⌘Return); otherwise nobody says it yet, and the editor asks who does.
    func insertLine(near blockID: UUID?, above: Bool = false, in scriptID: UUID, speaker: UUID? = nil) {
        var added: UUID?
        update(scriptID) { s in
            let index = blockID.flatMap { s.index(ofBlock: $0) }
            let at = index.map { above ? $0 : $0 + 1 } ?? s.blocks.count
            let block = Block(kind: .dialogue, characterID: speaker, segments: [], confidence: 1)
            s.blocks.insert(block, at: at)
            added = block.id
        }
        guard let added else { return }
        scrollTarget = added
        editingBlockID = added
    }

    /// Who probably speaks a line inserted at `index`: in a conversation, the person who spoke
    /// before the previous speaker ("A, B, … A").
    static func likelySpeaker(at index: Int, in script: Script) -> UUID? {
        let before = script.blocks[..<min(index, script.blocks.count)].reversed().filter { $0.kind == .dialogue }.compactMap(\.characterID)
        guard let last = before.first else { return script.characters.first(where: \.isIndividual)?.id }
        return before.first { $0 != last } ?? script.characters.first { $0.id != last && $0.isIndividual }?.id ?? last
    }

    /// A character typed into the line editor: an existing one with that name, or a new one who
    /// gets a voice straight away.
    func character(named raw: String, in scriptID: UUID) -> UUID? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let script = store.script(scriptID) else { return nil }
        let key = CharacterKey.make(name)
        if let existing = script.characters.first(where: { CharacterKey.make($0.name) == key || $0.aliases.contains { CharacterKey.make($0) == key } }) {
            return existing.id
        }
        // "MARY & JOHN": the two of them in unison, each their own character, not a new one.
        let parts = CharacterKey.groupParts(key)
        if parts.count >= 2, !CharacterKey.chorusNames.contains(key), parts.allSatisfy(CharacterKey.looksLikeName) {
            let members = parts.compactMap { character(named: $0, in: scriptID) }
            var speaker: UUID?
            update(scriptID) { speaker = $0.speaker(saying: members) }
            return speaker
        }
        var role = Role(name: name.uppercased(), colorIndex: (script.characters.map(\.colorIndex).max() ?? -1) + 1)
        role.isChorus = CharacterKey.chorusNames.contains(key)
        update(scriptID) { $0.characters.append(role) }
        Task {
            guard var copy = store.script(scriptID) else { return }
            await voices.autoCast(&copy, providerID: castingProviderID, onlyUncast: true)
            guard let voice = copy.character(role.id)?.voice else { return }
            update(scriptID) { s in if let i = s.characters.firstIndex(where: { $0.id == role.id }), s.characters[i].voice == nil { s.characters[i].voice = voice } }
        }
        return role.id
    }

    /// Peeks at (or hides again) one of the actor's masked lines.
    func toggleRevealed(_ blockID: UUID) {
        if revealed.contains(blockID) { revealed.remove(blockID) } else { revealed.insert(blockID) }
    }

    func toggleMe(_ roleID: UUID) {
        update { script in
            if script.myCharacterIDs.contains(roleID) { script.myCharacterIDs.remove(roleID) } else { script.myCharacterIDs.insert(roleID) }
        }
        engine.replan()
    }

    func preview(_ voice: VoiceSelection, role: Role?) {
        let text = sampleLine(for: role)
        previewingVoice = voice
        Task {
            defer { previewingVoice = nil }
            do {
                let request = SpeechRequest(text: SpeechText.forVoice(text), voice: BreezeProvider.personal(voice, owner: role?.id.uuidString ?? "sample"),
                                            direction: nil, persona: role.map { VoiceCasting.persona(for: $0, voice: voice) })
                let url = try await voices.playable(try await voices.clip(for: request), rate: 1)
                try await previewPlayer.play([url])
            } catch is CancellationError {
            } catch {
                alert = error.localizedDescription
            }
        }
    }

    /// One of the character's own lines, so the voice is heard saying what it will say.
    private func sampleLine(for role: Role?) -> String {
        guard let role, let script = selectedScript, let line = ScriptCasting.auditionLine(for: role.id, in: script), line.count > 12
        else { return "Hello! This is how I'll sound in your rehearsal." }
        return line
    }

    // MARK: Files

    func openFilePanel() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ScriptImporter.supportedTypes
        panel.allowsMultipleSelection = false
        panel.message = "Choose a script — PDF, Word, Final Draft, Fountain, text, or a photo of a page."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// A bookmark being named, and the script it's in.
struct BookmarkRename: Identifiable {
    let scriptID: UUID
    let bookmark: Bookmark
    var id: UUID { bookmark.id }
}
