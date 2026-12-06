import Foundation
import KokoroVoice
import Observation
import LineLearnerCore

extension VoiceService {
    /// Every clip a script can need in rehearsal: every character's lines (the actor's own too, for
    /// Listen mode and "replay my line"), plus narrated directions and headings when those are read.
    /// Built from the rehearsal planner, so it's exactly what playback will ask for. Deduplicated.
    func allRequests(for script: Script, readDirections: Bool, readHeadings: Bool, cueWords: Int? = nil) -> [SpeechRequest] {
        labelledRequests(for: script, readDirections: readDirections, readHeadings: readHeadings, cueWords: cueWords).map(\.request)
    }

    /// The same, with who each clip belongs to (a character's ID, or nil for the narrator).
    /// With `cueWords`, also the shortened cues Perform mode's cue drill speaks for your lines.
    func labelledRequests(for script: Script, readDirections: Bool, readHeadings: Bool, cueWords: Int? = nil,
                          dedupe: Bool = true) -> [(speaker: UUID?, blockID: UUID, request: SpeechRequest)] {
        var options = RehearsalOptions()
        options.mode = .listen
        options.myCharacters = []
        options.readStageDirections = readDirections
        options.readSceneHeadings = readHeadings
        var steps = RehearsalPlanner.steps(for: script, options: options)
        if let cueWords, cueWords > 0 { steps += cueDrillSteps(for: script, cueWords: cueWords) }
        var seen = Set<String>()
        return labelled(steps, in: script).filter { !dedupe || seen.insert($0.request.cacheKey).inserted }
    }

    /// The shortened cues Perform mode's cue drill speaks before your lines (none if you play nobody).
    private func cueDrillSteps(for script: Script, cueWords: Int) -> [RehearsalStep] {
        guard !script.myCharacterIDs.isEmpty else { return [] }
        var drill = RehearsalOptions()
        drill.mode = .perform
        drill.myCharacters = script.myCharacterIDs
        drill.cueStyle = .cuesOnly(lastWords: cueWords)
        return RehearsalPlanner.steps(for: script, options: drill)
    }

    private func labelled(_ steps: [RehearsalStep], in script: Script) -> [(speaker: UUID?, blockID: UUID, request: SpeechRequest)] {
        steps.flatMap { step -> [(speaker: UUID?, blockID: UUID, request: SpeechRequest)] in
            guard case .speak(let who, let text, let direction) = step.action else { return [] }
            let speaker: UUID? = if case .character(let id) = who { id } else { nil }
            return requests(for: who, text: text, direction: direction, in: script).map { (speaker, step.blockID, $0) }
        }
    }

    /// What a package's clip index lists: everything a rehearsal can say (narration and headings
    /// too, whether or not they're read here, and the cue drill's shortened cues), with the saved
    /// clips each plays. Steps missing any clip are left out: the phone uses its own voice for those.
    func clipIndex(for script: Script, cueWords: Int?) -> (index: ClipIndex, files: [URL]) {
        var options = RehearsalOptions()
        options.mode = .listen
        options.readStageDirections = true
        options.readSceneHeadings = true
        var steps = RehearsalPlanner.steps(for: script, options: options)
        if let cueWords, cueWords > 0 { steps += cueDrillSteps(for: script, cueWords: cueWords) }
        var seen = Set<[String]>()
        var entries: [ClipIndex.Entry] = []
        var files: [URL] = []
        for step in steps {
            guard case .speak(let who, let text, let direction) = step.action,
                  seen.insert([ClipIndex.speakerKey(who), text, direction ?? ""]).inserted else { continue }
            let requests = requests(for: who, text: text, direction: direction, in: script)
            let urls = requests.compactMap(cachedURL)
            guard !requests.isEmpty, urls.count == requests.count else { continue }
            let clips = urls.map { ClipIndex.Clip(file: $0.lastPathComponent) }
            entries.append(ClipIndex.Entry(speaker: ClipIndex.speakerKey(who), text: text, direction: direction, clips: clips))
            files += urls
        }
        return (ClipIndex(entries: entries), files)
    }

    /// The clips one line needs (several for an ensemble line), including repeats of identical lines.
    func requests(forBlock blockID: UUID, in script: Script, readDirections: Bool, readHeadings: Bool) -> [SpeechRequest] {
        labelledRequests(for: script, readDirections: readDirections, readHeadings: readHeadings, dedupe: false)
            .filter { $0.blockID == blockID }.map(\.request)
    }

    func size(of urls: [URL]) -> Int64 {
        urls.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Deletes rendered clips, and their sped-up copies, so they're re-rendered next time.
    /// Recordings are kept: they can't be re-rendered (remove one with `deleteRecording`).
    func deleteAudio(for requests: [SpeechRequest]) {
        let urls = requests.filter { $0.voice.providerID != RecordingProvider.providerID }.compactMap(cachedURL)
        let stems = Set(urls.map { $0.deletingPathExtension().lastPathComponent })
        for url in urls { try? FileManager.default.removeItem(at: url) }
        let copies = (try? FileManager.default.contentsOfDirectory(at: speedDirectory, includingPropertiesForKeys: nil)) ?? []
        for copy in copies where stems.contains(String(copy.lastPathComponent.prefix { $0 != "@" })) {
            try? FileManager.default.removeItem(at: copy)
        }
        refreshCacheSize()
    }

    /// Clips no script uses any more: left behind by recasting, edited lines, or deleted scripts.
    ///
    /// Compares file names against one listing of the folder rather than checking each clip on disk,
    /// and plans each script once (plus only the cue drills per length): the Voices settings tab
    /// runs this every time it opens.
    func unusedAudio(keeping scripts: [Script]) -> [URL] {
        var keys = Set<String>()
        var needed: [SpeechRequest] = []
        func need(_ r: SpeechRequest) { if keys.insert(r.cacheKey).inserted { needed.append(r) } }
        for script in scripts {
            // Narration counts as used even when it's switched off, so toggling it never costs a re-render.
            allRequests(for: script, readDirections: true, readHeadings: true).forEach(need)
            // Every cue-drill length counts as used, so changing the setting never costs a re-render.
            for n in 1...20 { labelled(cueDrillSteps(for: script, cueWords: n), in: script).forEach { need($0.request) } }
        }
        // Old-style names count too: they're adopted (renamed) the next time the line plays.
        var used = Set<String>()
        for r in needed {
            used.insert(fileURL(for: r).lastPathComponent)
            used.insert(fileURL(for: r, legacy: true).lastPathComponent)
            // A Breeze line saved before its clips were compressed (it's compressed as it's next used).
            if r.voice.providerID == BreezeProvider.providerID {
                used.insert(fileURL(for: r).deletingPathExtension().appendingPathExtension(BreezeProvider.legacyFileExtension).lastPathComponent)
            }
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { !used.contains($0.lastPathComponent) }
    }
}

/// Renders a whole script's audio up front, so rehearsals start instantly, work offline, and
/// cloud voices are paid for once. Already-rendered lines are skipped, so re-running is free.
@Observable
final class AudioPreparer {
    struct Job: Equatable {
        var id = UUID()
        var scriptID: UUID
        var total: Int
        var done: Int
        var failed: Int
        var firstError: String?
        var finished: Bool
    }

    private(set) var job: Job?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let voices: VoiceService

    init(voices: VoiceService) {
        self.voices = voices
    }

    var isRunning: Bool { job.map { !$0.finished } ?? false }

    struct Summary {
        var total: Int
        var cached: Int
        var missing: [SpeechRequest]
        var all: [SpeechRequest]
        /// USD, for cloud voices only; nil when everything left is free.
        var estimatedCost: Double?
        var providers: [String]
        var bytesOnDisk: Int64
        var bySpeaker: [SpeakerAudio]
        var isComplete: Bool { missing.isEmpty }
    }

    struct SpeakerAudio: Identifiable {
        var id: UUID?
        var total: Int
        var ready: Int
        var voices: [String]
    }

    func summary(for script: Script, settings: AppSettings) -> Summary {
        let labelled = voices.labelledRequests(for: script, readDirections: settings.readStageDirections, readHeadings: settings.readSceneHeadings,
                                               cueWords: RehearsalDefaults.cueWords)
        let all = labelled.map(\.request)
        let cachedURLs = all.map { voices.cachedURL(for: $0) }
        let missing = zip(all, cachedURLs).filter { $0.1 == nil }.map(\.0)
        var speakers: [UUID?: SpeakerAudio] = [:]
        var order: [UUID?] = []
        for (item, url) in zip(labelled, cachedURLs) {
            if speakers[item.speaker] == nil { order.append(item.speaker); speakers[item.speaker] = SpeakerAudio(id: item.speaker, total: 0, ready: 0, voices: []) }
            speakers[item.speaker]!.total += 1
            if url != nil { speakers[item.speaker]!.ready += 1 }
            let name = item.request.voice.displayName
            if !speakers[item.speaker]!.voices.contains(name) { speakers[item.speaker]!.voices.append(name) }
        }
        var byProvider: [String: Int] = [:]
        for r in missing { byProvider[r.voice.providerID, default: 0] += r.text.count }
        let costs = byProvider.compactMap { voices.estimatedCost(characters: $0.value, providerID: $0.key) }
        return Summary(
            total: all.count,
            cached: all.count - missing.count,
            missing: missing,
            all: all,
            estimatedCost: costs.isEmpty ? nil : costs.reduce(0, +),
            providers: Set(missing.map { voices.provider($0.voice.providerID).displayName }).sorted(),
            bytesOnDisk: voices.size(of: cachedURLs.compactMap { $0 }),
            bySpeaker: order.compactMap { speakers[$0] }.sorted { ($0.id == nil ? 1 : 0, -$0.total) < ($1.id == nil ? 1 : 0, -$1.total) }
        )
    }

    func start(_ requests: [SpeechRequest], scriptID: UUID) {
        cancel()
        let job = Job(scriptID: scriptID, total: requests.count, done: 0, failed: 0, firstError: nil, finished: requests.isEmpty)
        self.job = job
        guard !requests.isEmpty else { return }
        let voices = voices
        let jobID = job.id
        task = Task { [weak self] in
            // Cloud APIs handle parallel requests well; on-device synthesis is CPU-bound.
            let cloud = requests.contains { !$0.isOnDevice }
            let width = cloud ? 4 : 2
            await withTaskGroup(of: String?.self) { group in
                var pending = requests.makeIterator()
                for _ in 0..<width {
                    if let request = pending.next() { group.addTask { await Self.render(request, with: voices) } }
                }
                for await error in group {
                    // A stopped job's renders still in flight must never count toward a newer job.
                    guard let self, !Task.isCancelled, self.job?.id == jobID else { group.cancelAll(); return }
                    self.job?.done += 1
                    if let error {
                        self.job?.failed += 1
                        if self.job?.firstError == nil { self.job?.firstError = error }
                    }
                    if let request = pending.next() { group.addTask { await Self.render(request, with: voices) } }
                }
            }
            if let self, !Task.isCancelled, self.job?.id == jobID { self.job?.finished = true }
        }
    }

    /// Renders one clip; returns an error message, or nil on success.
    private static func render(_ request: SpeechRequest, with voices: VoiceService) async -> String? {
        do {
            _ = try await voices.clip(for: request)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if job?.finished == false { job?.finished = true }
    }

    func dismiss() {
        if !isRunning { job = nil }
    }
}

/// A single-file bundle of a script and all its rendered audio, for moving to another Mac or
/// sharing with a castmate: the audio comes along, so nothing is re-rendered or paid for twice.
///
/// Format: a zip archive (made with the system `ditto`, stored without compression: rendered
/// audio barely shrinks, ~6%, and deflating it took 20× longer than just writing it) containing
/// `manifest.json`, `script.linelearner` and `audio/<content-hash>.<ext>`. Audio files keep their
/// cache names, which are hashes of voice and text, so importing just drops them into the cache.
/// `clips.json` (a `ClipIndex`) says which files play for each line, for the phone app, which
/// can't work those hashes out.
enum ScriptPackage {
    /// Saved as `.greenroom`, like a plain script (see `SharedFile`); `.linelearnerpack` still opens.
    static let fileExtension = SharedFile.fileExtension

    struct Manifest: Codable {
        var format = 1
        var title: String
        var createdAt = Date()
        var audioFiles: Int
    }

    /// How far an export has got, for the progress screen.
    struct ExportProgress: Sendable {
        enum Stage: Sendable { case gathering, compressing }
        var stage: Stage
        var done: Int64
        var total: Int64
        var files: Int
    }

    /// Writes the package, with every already-rendered clip the script uses. Returns how many of
    /// `requests` have audio in it.
    static func export(_ script: Script, requests: [SpeechRequest], voices: VoiceService, cueWords: Int? = nil, to destination: URL,
                       progress: (@MainActor (ExportProgress) -> Void)? = nil) async throws -> Int {
        let withAudio = requests.compactMap { voices.cachedURL(for: $0) }
        let clips = voices.clipIndex(for: script, cueWords: cueWords)
        // Identical lines share a file: pack each once, but count every line that has audio.
        let files = Array(Set(withAudio + clips.files))
        let bytes = files.map { Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let total = bytes.reduce(0, +)
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("llpack-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workspace) }
        // The app's old name: it's the folder inside every package, and phones look for it.
        let root = workspace.appendingPathComponent("Line Learner Script")
        let audio = root.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)

        try ScriptStore.encoder.encode(script).write(to: root.appendingPathComponent("script.\(ScriptStore.fileExtension)"))
        try ScriptStore.encoder.encode(Manifest(title: script.title, audioFiles: files.count)).write(to: root.appendingPathComponent("manifest.json"))
        try ScriptStore.encoder.encode(clips.index).write(to: root.appendingPathComponent(ClipIndex.fileName))
        // Gathering, off the main thread (on APFS each copy is a near-instant clone).
        progress?(ExportProgress(stage: .gathering, done: 0, total: total, files: files.count))
        let copier = Task.detached {
            var done: Int64 = 0
            var throttle = ProgressThrottle()
            for (file, size) in zip(files, bytes) {
                try Task.checkCancellation()
                let packed = audio.appendingPathComponent(file.lastPathComponent)
                // Clips made before they were kept compressed, and recordings (kept here at full
                // quality), go compressed: a tenth of the size to send, and to keep on the phone.
                let encoded = file.pathExtension.lowercased() == "caf" && ClipEncoding.isUncompressed(file)
                    && (try? ClipEncoding.encode(file, to: packed)) != nil
                if !encoded { try FileManager.default.copyItem(at: file, to: packed) }
                done += size
                let snapshot = done
                if let progress, throttle.due() { await progress(ExportProgress(stage: .gathering, done: snapshot, total: total, files: files.count)) }
            }
            let finished = done
            if let progress { await progress(ExportProgress(stage: .gathering, done: finished, total: total, files: files.count)) }
        }
        // Detached work isn't cancelled with its caller: pass Cancel on.
        try await withTaskCancellationHandler { try await copier.value } onCancel: { copier.cancel() }
        // Zip beside the destination, then swap it in: a failure never destroys the file being replaced.
        let zipped = workspace.appendingPathComponent("package.zip")
        progress?(ExportProgress(stage: .compressing, done: 0, total: total, files: files.count))
        try await ditto(["-c", "-k", "-V", "--zlibCompressionLevel", "0", "--sequesterRsrc", root.path, zipped.path],
                        failure: "Couldn't create the package") { done in
            if let progress { Task { @MainActor in progress(ExportProgress(stage: .compressing, done: min(done, total), total: total, files: files.count)) } }
        }
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: zipped)
        } else {
            try FileManager.default.moveItem(at: zipped, to: destination)
        }
        return withAudio.count
    }

    /// Unpacks a package: audio goes into this Mac's cache, the script is returned for adding to the library.
    static func unpack(_ package: URL, cacheDirectory: URL) async throws -> (script: Script, audioFiles: Int) {
        let accessing = package.startAccessingSecurityScopedResource()
        defer { if accessing { package.stopAccessingSecurityScopedResource() } }
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("llunpack-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workspace) }
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try await ditto(["-x", "-k", package.path, workspace.path], failure: "That package couldn't be opened")

        let enumerator = FileManager.default.enumerator(at: workspace, includingPropertiesForKeys: nil)
        var scriptURL: URL?
        var audioFiles: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == ScriptStore.fileExtension { scriptURL = url }
            // Plain files only: an archive could carry symlinks pointing anywhere on disk.
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if url.deletingLastPathComponent().lastPathComponent == "audio", values?.isRegularFile == true, values?.isSymbolicLink != true {
                audioFiles.append(url)
            }
        }
        guard let scriptURL else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "That file isn't a Greenroom script package."])
        }
        let script = try ScriptStore.decoder.decode(Script.self, from: Data(contentsOf: scriptURL))

        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        var copied = 0
        for file in audioFiles {
            // Cache names are content hashes; only accept that shape, never paths from the archive.
            let name = file.lastPathComponent
            guard name.wholeMatch(of: #/[0-9a-f]{40}\.(caf|mp3|m4a|aiff|wav)/#) != nil else { continue }
            let target = cacheDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            try FileManager.default.copyItem(at: file, to: target)
            copied += 1
        }
        return (script, copied)
    }

    /// Runs ditto; cancelling the task stops it. With `-V`, ditto reports each file it has added
    /// ("12345 bytes for ./audio/x.caf"), which `progress` receives as a running byte count.
    @concurrent
    nonisolated private static func ditto(_ arguments: [String], failure: String,
                                          progress: (@Sendable (Int64) -> Void)? = nil) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        let log = ErrorLog()
        // Told when it exits, rather than `waitUntilExit()`: called from a concurrency thread, that
        // can miss an exit that has already happened and wait forever (an export that never ends).
        let (exited, exit) = AsyncStream<Void>.makeStream(bufferingPolicy: .unbounded)
        process.terminationHandler = { @Sendable _ in exit.yield(); exit.finish() }
        try await withTaskCancellationHandler {
            try process.run()
            var done: Int64 = 0
            var throttle = ProgressThrottle()
            for try await line in errors.fileHandleForReading.bytes.lines {
                if let bytes = line.split(separator: " ").first.flatMap({ Int64($0) }), line.contains(" bytes for ") {
                    done += bytes
                    if throttle.due() { progress?(done) }
                } else if !line.hasPrefix(">>>"), !line.hasPrefix("copying file") {
                    log.append(line)
                }
            }
            if done > 0 { progress?(done) } // the last files, which the throttle may have held back
            for await _ in exited {}
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "\(failure): \(log.text)"])
        }
    }

    /// Progress at most ten times a second: a package holds thousands of small clips, and a screen
    /// update per clip keeps the main thread too busy to draw any of them.
    nonisolated private struct ProgressThrottle {
        private var last = ContinuousClock.now - .seconds(1)
        mutating func due() -> Bool {
            let now = ContinuousClock.now
            guard now - last >= .milliseconds(100) else { return false }
            last = now
            return true
        }
    }

    nonisolated private final class ErrorLog: @unchecked Sendable {
        private var lines: [String] = []
        private let lock = NSLock()
        func append(_ line: String) { lock.withLock { lines.append(line) } }
        var text: String { lock.withLock { lines.suffix(3).joined(separator: " ") } }
    }
}
