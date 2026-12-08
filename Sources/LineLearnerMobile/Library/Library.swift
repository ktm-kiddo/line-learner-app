import Foundation
import Observation
import LineLearnerCore
#if canImport(KokoroVoice)
import KokoroVoice
#endif

/// The scripts on this phone, with the audio that came with them.
///
/// Scripts are made on the Mac and arrive as `.greenroom` files, a script with its audio or a plain
/// script (`SharedFile`; earlier versions sent `.linelearnerpack` and `.linelearner`). Everything lives in Application Support, not Caches: unlike on the Mac,
/// audio can't be rendered again here, so the system must never clear it to free space.
///
///     LineLearner/Scripts/<id>.linelearner    the script (the Mac's JSON format)
///     LineLearner/Scripts/<id>.clips.json     which audio file plays for each line
///     LineLearner/Audio/<hash>.<ext>          clips, shared between scripts
@Observable
final class Library {
    private(set) var scripts: [Script] = []
    /// Bumped when a script's audio changes, so views showing it redraw.
    private(set) var audioVersion = 0

    @ObservationIgnored let scriptsDirectory: URL
    @ObservationIgnored let audioDirectory: URL
    @ObservationIgnored private var lookups: [UUID: ClipIndex.Lookup] = [:]
    @ObservationIgnored private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    #if !os(watchOS)
    /// iCloud sync, in the iPhone and iPad app (not tests, not the watch): told about every save and deletion.
    @ObservationIgnored var sync: ScriptSync?
    #endif

    nonisolated static let scriptExtension = "linelearner"
    nonisolated static let packageExtension = "linelearnerpack"

    init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner", isDirectory: true)
        scriptsDirectory = base.appendingPathComponent("Scripts", isDirectory: true)
        audioDirectory = base.appendingPathComponent("Audio", isDirectory: true)
        for directory in [scriptsDirectory, audioDirectory] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // Audio can be hundreds of megabytes a play, and it's on the Mac anyway: keep it out of
        // iCloud backups. (Scripts are small, and are backed up.)
        var audio = audioDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? audio.setResourceValues(values)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: scriptsDirectory, includingPropertiesForKeys: nil)) ?? []
        scripts = files.filter { $0.pathExtension == Self.scriptExtension }
            .compactMap { try? Self.decoder.decode(Script.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
        lookups = [:]
    }

    func script(_ id: UUID?) -> Script? {
        guard let id else { return nil }
        return scripts.first { $0.id == id }
    }

    /// Changes a script (who you're playing) and saves it shortly after.
    func update(_ id: UUID, _ change: (inout Script) -> Void) {
        guard let i = scripts.firstIndex(where: { $0.id == id }) else { return }
        change(&scripts[i])
        scripts[i].savedAt = .now
        let script = scripts[i]
        let url = scriptURL(id)
        pendingSaves[id]?.cancel()
        pendingSaves[id] = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? Self.encoder.encode(script).write(to: url, options: .atomic)
            savedHere()
        }
    }

    func delete(_ id: UUID) {
        pendingSaves[id]?.cancel()
        scripts.removeAll { $0.id == id }
        lookups[id] = nil
        try? FileManager.default.removeItem(at: scriptURL(id))
        try? FileManager.default.removeItem(at: indexURL(id))
        removeUnusedAudio()
        #if !os(watchOS)
        sync?.scriptDeleted(id)
        #endif
    }

    private func savedHere() {
        #if !os(watchOS)
        sync?.scriptSaved()
        #endif
    }

    #if !os(watchOS)
    /// Scripts from iCloud, newer than the copies here (or new here), saved as they are: they keep
    /// when they were saved, so they don't go straight back up. A script's audio stays with it.
    func take(_ incoming: [Script]) {
        for script in incoming {
            pendingSaves[script.id]?.cancel()
            try? Self.encoder.encode(script).write(to: scriptURL(script.id), options: .atomic)
            if let i = scripts.firstIndex(where: { $0.id == script.id }) {
                scripts[i] = script
            } else {
                scripts.insert(script, at: scripts.firstIndex { $0.updatedAt < script.updatedAt } ?? scripts.endIndex)
            }
        }
    }

    /// Encoding and decoding for iCloud sync, which runs them off the main thread: made here,
    /// outside the main actor, so they aren't isolated to it.
    nonisolated static func syncCoding() -> (encode: @Sendable (Script) throws -> Data, decode: @Sendable (Data) throws -> Script) {
        ({ try encoder.encode($0) }, { try decoder.decode(Script.self, from: $0) })
    }
    #endif

    // MARK: Audio

    /// The saved clips for a spoken step, or nil when the package had none for it.
    func clips(for speaker: Speaker, text: String, direction: String?, in scriptID: UUID) -> [(url: URL, rate: Double)]? {
        guard let clips = lookup(scriptID).clips(for: speaker, text: text, direction: direction) else { return nil }
        let found = clips.map { (url: audioDirectory.appendingPathComponent($0.file), rate: $0.rate) }
        // Every voice of an ensemble line, or none: a partial chorus would sound like a mistake.
        return found.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) } ? found : nil
    }

    /// Whether the script came with any audio.
    func hasAudio(_ scriptID: UUID) -> Bool {
        _ = audioVersion
        return !lookup(scriptID).isEmpty
    }

    private func lookup(_ id: UUID) -> ClipIndex.Lookup {
        if let known = lookups[id] { return known }
        let index = (try? Data(contentsOf: indexURL(id))).flatMap { try? Self.decoder.decode(ClipIndex.self, from: $0) } ?? ClipIndex()
        let lookup = ClipIndex.Lookup(index)
        lookups[id] = lookup
        return lookup
    }

    /// Bytes of audio on this phone.
    var audioBytes: Int64 {
        // Measured once per change of the audio, not each time the library redraws.
        if let measured = measuredAudio, measured.version == audioVersion { return measured.bytes }
        let files = (try? FileManager.default.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        measuredAudio = (audioVersion, bytes)
        return bytes
    }
    @ObservationIgnored private var measuredAudio: (version: Int, bytes: Int64)?

    /// Room taken by everything here: the audio, and the scripts with their clip lists (small,
    /// and few, so measured each time).
    var storageBytes: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: scriptsDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return audioBytes + files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Deletes clips no script refers to any more: left by a deleted script, or by an older copy
    /// of one that was shared again.
    func removeUnusedAudio() {
        var used = Set<String>()
        for script in scripts {
            if let index = (try? Data(contentsOf: indexURL(script.id))).flatMap({ try? Self.decoder.decode(ClipIndex.self, from: $0) }) {
                used.formUnion(index.files)
            }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: audioDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where !used.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
        audioVersion += 1
    }

    // MARK: On Apple Watch

    /// Takes the scripts as they now are, from the watch's own store (which keeps their files:
    /// see `LocalRehearsal`), and forgets the audio of any that have gone.
    func adopt(_ scripts: [Script]) {
        let gone = Set(self.scripts.map(\.id)).subtracting(scripts.map(\.id))
        self.scripts = scripts
        guard !gone.isEmpty else { return }
        for id in gone {
            lookups[id] = nil
            try? FileManager.default.removeItem(at: indexURL(id))
        }
        removeUnusedAudio()
    }

    /// Adds clips to a script's audio, a few lines' worth at a time: the files (under their
    /// content-hash names only) and which line each is for.
    func addClips(_ files: [(name: String, data: Data)], for entries: [ClipIndex.Entry], to scriptID: UUID) {
        for file in files where file.name.wholeMatch(of: #/[0-9a-f]{40}\.(caf|mp3|m4a|aiff|wav)/#) != nil {
            try? file.data.write(to: audioDirectory.appendingPathComponent(file.name), options: .atomic)
        }
        var index = (try? Data(contentsOf: indexURL(scriptID))).flatMap { try? Self.decoder.decode(ClipIndex.self, from: $0) } ?? ClipIndex()
        let replaced = Set(entries.map { [$0.speaker, $0.text, $0.direction ?? ""] })
        index.entries.removeAll { replaced.contains([$0.speaker, $0.text, $0.direction ?? ""]) }
        index.entries += entries
        try? Self.encoder.encode(index).write(to: indexURL(scriptID), options: .atomic)
        lookups[scriptID] = nil
        audioVersion += 1
    }

    /// Forgets the audio of one speaker's lines (they've been given another voice).
    func removeAudio(for speaker: Speaker, in scriptID: UUID) {
        guard var index = (try? Data(contentsOf: indexURL(scriptID))).flatMap({ try? Self.decoder.decode(ClipIndex.self, from: $0) }) else { return }
        let who = ClipIndex.speakerKey(speaker)
        index.entries.removeAll { $0.speaker == who }
        try? Self.encoder.encode(index).write(to: indexURL(scriptID), options: .atomic)
        lookups[scriptID] = nil
        removeUnusedAudio()
    }

    /// Forgets a script's audio, and deletes the clips nothing else uses.
    func removeAudio(for scriptID: UUID) {
        lookups[scriptID] = nil
        try? FileManager.default.removeItem(at: indexURL(scriptID))
        removeUnusedAudio()
    }

    // MARK: Adding

    /// A script made on this phone (from a PDF, a scan or pasted text), at the top of the list.
    func add(_ script: Script) {
        var script = script
        script.updatedAt = .now
        script.savedAt = .now
        try? Self.encoder.encode(script).write(to: scriptURL(script.id), options: .atomic)
        scripts.removeAll { $0.id == script.id }
        scripts.insert(script, at: 0)
        savedHere()
    }

    // MARK: Importing

    struct ImportResult {
        var script: Script
        /// It replaced an earlier copy of the same script (shared again from the Mac).
        var replaced: Bool
        var audioFiles: Int
        /// The package came with audio but no index: made by an older Mac version.
        var needsNewerPackage: Bool
    }

    /// Imports a package or a plain script. Sharing a script again from the Mac updates the copy
    /// here (same script ID), keeping who you're playing, rather than adding a duplicate.
    func importFile(_ url: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws -> ImportResult {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let unpacked: Unpacked
        if SharedFile.kind(of: url) == .script {
            let script = try Self.decoder.decode(Script.self, from: Data(contentsOf: url))
            unpacked = Unpacked(script: script, index: nil, audioFiles: 0, hadAudio: false)
        } else {
            unpacked = try await Self.unpack(url, audioDirectory: audioDirectory, progress: progress)
        }

        var script = unpacked.script
        let existing = self.script(script.id)
        if let existing {
            // Keep the part you chose here, if that character is still in the script.
            let ids = Set(script.characters.map(\.id))
            let mine = existing.myCharacterIDs.intersection(ids)
            if !mine.isEmpty || script.myCharacterIDs.isEmpty { script.myCharacterIDs = mine }
            // And the bookmarks made here, when the copy coming in has none of its own.
            if script.bookmarks.isEmpty { script.bookmarks = existing.bookmarks }
        }
        script.updatedAt = .now
        script.savedAt = .now
        pendingSaves[script.id]?.cancel()
        try Self.encoder.encode(script).write(to: scriptURL(script.id), options: .atomic)
        savedHere()
        // A plain script keeps the audio an earlier package brought: unchanged lines still match it.
        if let index = unpacked.index {
            try Self.encoder.encode(index).write(to: indexURL(script.id), options: .atomic)
        }
        lookups[script.id] = nil
        scripts.removeAll { $0.id == script.id }
        scripts.insert(script, at: 0)
        if existing != nil { removeUnusedAudio() } else { audioVersion += 1 }
        return ImportResult(script: script, replaced: existing != nil, audioFiles: unpacked.audioFiles,
                            needsNewerPackage: unpacked.hadAudio && unpacked.index == nil)
    }

    private struct Unpacked: Sendable {
        var script: Script
        var index: ClipIndex?
        var audioFiles: Int
        var hadAudio: Bool
    }

    /// Reads a package off the main thread: the script, its clip index, and its audio (only the
    /// files the index uses, and only under content-hash names, never paths from the archive).
    @concurrent
    nonisolated private static func unpack(_ url: URL, audioDirectory: URL, progress: (@Sendable (Double) -> Void)?) async throws -> Unpacked {
        let archive = try ZipArchive(url: url)
        let files = archive.entries.filter { !$0.isDirectory && !$0.isMetadata }
        guard let scriptEntry = files.first(where: { $0.path.hasSuffix("." + scriptExtension) }) else {
            throw ZipArchive.ZipError.notAZip
        }
        let script = try decoder.decode(Script.self, from: archive.data(of: scriptEntry))
        let index = try files.first { $0.name == ClipIndex.fileName }.map { try decoder.decode(ClipIndex.self, from: archive.data(of: $0)) }

        let audio = files.filter { entry in
            let folder = entry.path.split(separator: "/").dropLast().last
            return folder == "audio" && entry.name.wholeMatch(of: #/[0-9a-f]{40}\.(caf|mp3|m4a|aiff|wav)/#) != nil
        }
        let wanted = index?.files
        let toCopy = audio.filter { entry in
            (wanted?.contains(entry.name) ?? false) && !FileManager.default.fileExists(atPath: audioDirectory.appendingPathComponent(entry.name).path)
        }
        let total = max(1, toCopy.reduce(0) { $0 + $1.compressedSize })
        var done: UInt64 = 0
        var lastReport = 0.0
        for entry in toCopy {
            try Task.checkCancellation()
            let file = audioDirectory.appendingPathComponent(entry.name)
            try archive.extract(entry, to: file) { bytes in
                done += UInt64(bytes)
                let fraction = Double(done) / Double(total)
                if fraction - lastReport >= 0.01 { lastReport = fraction; progress?(fraction) }
            }
            #if canImport(KokoroVoice)
            // From a Mac that sends clips uncompressed: kept compressed here (see `ClipEncoding`).
            _ = try? ClipEncoding.compress(file)
            #endif
        }
        progress?(1)
        return Unpacked(script: script, index: index, audioFiles: toCopy.count, hadAudio: !audio.isEmpty)
    }

    // MARK: Files

    private func scriptURL(_ id: UUID) -> URL { scriptsDirectory.appendingPathComponent("\(id.uuidString).\(Self.scriptExtension)") }
    private func indexURL(_ id: UUID) -> URL { scriptsDirectory.appendingPathComponent("\(id.uuidString).clips.json") }

    nonisolated static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    nonisolated static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
