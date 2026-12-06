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
    let preparer: AudioPreparer
    let previewPlayer = ClipPlayer()
    let localModels = LocalModels()
    let openRouter = OpenRouterAccount()
    /// Greenroom Supporter, the one-time purchase that unlocks the themes (and the Apple Watch app).
    let supporter = Supporter(connectsToStore: true)
    /// The theme on screen: the one chosen, unless it's a supporter's theme and the purchase isn't
    /// (or is no longer) owned.
    var theme: AppTheme { AppTheme.shown(settings.theme, isSupporter: supporter.isSupporter) }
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
    /// Block the reader should scroll to (scene navigation).
    var scrollTarget: UUID?
    /// Whether the rehearsal's current line is above (true) or below (false) the part of the
    /// script on screen; nil while it's in view. The rehearsal bar then offers a button back.
    var currentLineIsAbove: Bool?
    /// A block that briefly lights up so you can see where a jump landed.
    var flashBlockID: UUID?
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
        self.engine = RehearsalEngine(store: store, voices: voices, settings: settings)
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
        if storeDirectory == nil { voices.compressOldClips() }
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

    /// A "Share Script with Audio" in progress (or just finished), shown on the progress screen.
    struct PackageExport: Identifiable {
        enum Stage { case gathering, compressing, done(lines: Int, of: Int, size: Int64), failed(String) }
        let id = UUID()
        var title: String
        var destination: URL
        var stage: Stage = .gathering
        var done: Int64 = 0
        var total: Int64 = 0
        var files = 0
        var isWorking: Bool {
            switch stage { case .gathering, .compressing: true; default: false }
        }
    }
    var packageExport: PackageExport? {
        didSet { if (oldValue == nil) != (packageExport == nil) { showPackageExport = packageExport != nil } }
    }
    /// Shows the progress sheet. Separate from `packageExport`, which changes with every progress step.
    var showPackageExport = false
    @ObservationIgnored private var packageTask: Task<Void, Never>?

    func exportPackage() {
        guard let script = selectedScript, packageTask == nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = script.title + "." + ScriptPackage.fileExtension
        panel.allowedContentTypes = [UTType(filenameExtension: ScriptPackage.fileExtension) ?? .zip]
        panel.message = "Includes the script and all its rendered audio, so nothing needs re-rendering on the other Mac."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        packageExport = PackageExport(title: script.title, destination: url)
        packageTask = Task {
            defer { packageTask = nil }
            do {
                let requests = audioRequests(for: script)
                let count = try await ScriptPackage.export(script, requests: requests, voices: voices, cueWords: RehearsalDefaults.cueWords, to: url) { p in
                    guard var export = self.packageExport, export.isWorking else { return }
                    export.stage = p.stage == .gathering ? .gathering : .compressing
                    (export.done, export.total, export.files) = (p.done, p.total, p.files)
                    self.packageExport = export
                }
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                packageExport?.stage = .done(lines: count, of: requests.count, size: size)
            } catch is CancellationError {
                packageExport = nil
            } catch {
                packageExport?.stage = Task.isCancelled ? .failed("Cancelled.") : .failed(error.localizedDescription)
            }
        }
    }

    func cancelPackageExport() {
        packageTask?.cancel()
    }

    /// Opens a `.linelearnerpack`: the audio goes into this Mac's cache, the script into the library.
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

    // MARK: Re-analysis

    private(set) var reanalyzing: Set<UUID> = []

    /// Re-reads a script's source with the current parser, keeping
    /// each character's voice, colour and notes, and progress on lines that didn't change.
    /// Asks before re-analysing: it rebuilds every line from the original text, so hand edits to
    /// lines are replaced (voices, notes and who you're playing are kept).
    var reanalysisRequest: UUID?

    func reanalyze(_ id: UUID) async {
        guard let script = store.script(id), !script.sourceText.isEmpty else {
            alert = "This script has no saved source text to re-analyse."
            return
        }
        guard !reanalyzing.contains(id) else { return }
        reanalyzing.insert(id)
        defer { reanalyzing.remove(id) }
        if engine.scriptID == id { engine.stop() }
        let source = script.sourceText
        let result = ScriptParser().parse(source)
        // Re-read after the wait: anything changed meanwhile (a voice, a rename) is kept.
        guard let current = store.script(id) else { return }
        var updated = Self.carryOver(from: current, into: result)
        await voices.autoCast(&updated, providerID: castingProviderID, onlyUncast: true)
        update(id) { s in
            s.characters = updated.characters
            s.blocks = updated.blocks
            s.myCharacterIDs = updated.myCharacterIDs
            if s.narrator == nil { s.narrator = updated.narrator }
        }
    }

    /// Maps a fresh analysis onto an existing script's cast. Each new character is matched to the
    /// existing one who speaks most of the same lines (so renames and merges survive), else by name
    /// or alias. Matched characters keep their voice, colour, casting note and "that's me".
    static func carryOver(from current: Script, into result: ParseResult) -> Script {
        var updated = current
        func key(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        var speakerByLine: [String: UUID] = [:]
        for b in current.blocks where b.kind == .dialogue { if let c = b.characterID { speakerByLine[key(b.plainText)] = c } }
        var byName: [String: Role] = [:]
        for role in current.characters {
            for name in [role.name] + role.aliases { byName[CharacterKey.make(name)] = byName[CharacterKey.make(name)] ?? role }
        }
        let oldByID = Dictionary(uniqueKeysWithValues: current.characters.map { ($0.id, $0) })

        var idMap: [UUID: UUID] = [:]
        var characters: [Role] = []
        for fresh in result.characters {
            var votes: [UUID: Int] = [:]
            for b in result.blocks where b.characterID == fresh.id {
                if let old = speakerByLine[key(b.plainText)] { votes[old, default: 0] += 1 }
            }
            let matched = votes.max { $0.value < $1.value }.map(\.key).flatMap { oldByID[$0] } ?? byName[CharacterKey.make(fresh.name)]
            guard var kept = matched else { characters.append(fresh); continue }
            idMap[fresh.id] = kept.id
            if characters.contains(where: { $0.id == kept.id }) { continue } // merged earlier: fold in
            kept.groupMemberIDs = fresh.groupMemberIDs
            kept.isChorus = fresh.isChorus
            characters.append(kept)
        }
        for i in characters.indices {
            characters[i].groupMemberIDs = characters[i].groupMemberIDs.map { idMap[$0] ?? $0 }.filter { $0 != characters[i].id }
        }
        updated.characters = characters
        updated.blocks = result.blocks.map { block in
            var b = block
            if let c = b.characterID { b.characterID = idMap[c] ?? c }
            return b
        }
        updated.myCharacterIDs = current.myCharacterIDs.filter { id in characters.contains { $0.id == id } }
        return updated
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

    // MARK: Adding lines

    /// Adds an empty line next to `blockID` (or at the end) and opens it for typing. Left empty,
    /// it's removed again when the editor closes.
    func insertLine(near blockID: UUID?, above: Bool = false, in scriptID: UUID) {
        var added: UUID?
        update(scriptID) { s in
            let index = blockID.flatMap { s.index(ofBlock: $0) }
            let at = index.map { above ? $0 : $0 + 1 } ?? s.blocks.count
            // Nobody says it yet: the editor asks who does, rather than guessing.
            let block = Block(kind: .dialogue, characterID: nil, segments: [], confidence: 1)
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
        let role = Role(name: name.uppercased(), colorIndex: (script.characters.map(\.colorIndex).max() ?? -1) + 1)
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
                let url = try await voices.playable(try await voices.clip(for: request), rate: request.playbackRate)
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

    func exportScriptFile(format: ScriptFileFormat) {
        guard let script = selectedScript else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = script.title + "." + format.fileExtension
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            switch format {
            case .lineLearner: try store.export(script.id, to: url)
            case .fountain: try FountainWriter.write(script).write(to: url, atomically: true, encoding: .utf8)
            case .sides: try FountainWriter.sides(script, for: script.myCharacterIDs).write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            alert = error.localizedDescription
        }
    }
}

enum ScriptFileFormat: CaseIterable {
    case lineLearner, fountain, sides
    var fileExtension: String {
        switch self {
        case .lineLearner: ScriptStore.fileExtension
        case .fountain: "fountain"
        case .sides: "txt"
        }
    }
    var title: String {
        switch self {
        case .lineLearner: "Greenroom File (share with your cast)…"
        case .fountain: "Fountain Screenplay…"
        case .sides: "Sides with My Lines Marked…"
        }
    }
}
