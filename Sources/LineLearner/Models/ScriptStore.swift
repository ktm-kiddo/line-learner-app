import Foundation
import Observation
import LineLearnerCore

/// The library. Each script is one human-readable JSON file:
/// `~/Library/Application Support/LineLearner/Scripts/<id>.linelearner`
///
/// Writes are debounced and atomic so rapid edits (and progress stats recorded mid-rehearsal)
/// never block the UI or risk a half-written file.
@Observable
final class ScriptStore {
    private(set) var scripts: [Script] = []
    var loadError: String?

    @ObservationIgnored private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    /// Deleted this session: a save already on its way to disk must not bring one back.
    @ObservationIgnored private var deleted: Set<UUID> = []
    @ObservationIgnored let directory: URL
    /// iCloud sync, in the app itself (not test runs): told about every save and deletion.
    @ObservationIgnored var sync: ScriptSync?

    nonisolated static let fileExtension = "linelearner"

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner/Scripts", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var unreadable: [String] = []
        scripts = files.filter { $0.pathExtension == Self.fileExtension }.compactMap { url in
            do {
                return try Self.decoder.decode(Script.self, from: Data(contentsOf: url))
            } catch {
                unreadable.append(url.lastPathComponent)
                return nil
            }
        }
        .sorted { $0.updatedAt > $1.updatedAt }
        if !unreadable.isEmpty {
            loadError = "\(unreadable.count == 1 ? "A script" : "\(unreadable.count) scripts") in your library couldn't be read and \(unreadable.count == 1 ? "isn't" : "aren't") shown. The files are still in \(directory.path) (\(unreadable.joined(separator: ", ")))."
        }
    }

    func script(_ id: UUID?) -> Script? {
        guard let id else { return nil }
        return scripts.first { $0.id == id }
    }

    @discardableResult
    func add(_ script: Script) -> Script {
        var script = script
        script.savedAt = .now
        scripts.insert(script, at: 0)
        scheduleSave(script, delay: .zero)
        return script
    }

    /// Mutates a script in place and persists it (debounced).
    func update(_ id: UUID, touch: Bool = true, _ change: (inout Script) -> Void) {
        guard let i = scripts.firstIndex(where: { $0.id == id }) else { return }
        change(&scripts[i])
        if touch { scripts[i].updatedAt = .now }
        scripts[i].savedAt = .now
        scheduleSave(scripts[i])
    }

    /// Moves the script's file to the Trash (recoverable), rather than deleting it outright.
    func delete(_ id: UUID) {
        scripts.removeAll { $0.id == id }
        deleted.insert(id)
        pendingSaves[id]?.cancel()
        let file = url(for: id)
        if (try? FileManager.default.trashItem(at: file, resultingItemURL: nil)) == nil { try? FileManager.default.removeItem(at: file) }
        sync?.scriptDeleted(id)
    }

    /// Scripts from iCloud, newer than the copies here (or new here), saved as they are: they keep
    /// when they were saved, so they don't go straight back up.
    func take(_ incoming: [Script]) {
        for script in incoming {
            deleted.remove(script.id)
            pendingSaves[script.id]?.cancel()
            if let i = scripts.firstIndex(where: { $0.id == script.id }) {
                scripts[i] = script
            } else {
                scripts.insert(script, at: scripts.firstIndex { $0.updatedAt < script.updatedAt } ?? scripts.endIndex)
            }
            if let data = try? Self.encoder.encode(script) { try? data.write(to: url(for: script.id), options: .atomic) }
        }
    }

    /// Encoding and decoding for iCloud sync, which runs them off the main thread: made here,
    /// outside the main actor, so they aren't isolated to it.
    nonisolated static func syncCoding() -> (encode: @Sendable (Script) throws -> Data, decode: @Sendable (Data) throws -> Script) {
        ({ try encoder.encode($0) }, { try decoder.decode(Script.self, from: $0) })
    }

    func duplicate(_ id: UUID) {
        guard var copy = script(id) else { return }
        copy.id = UUID()
        // Fresh line IDs too, so the copy never shares rehearsal feedback or highlights with the original.
        copy.renewBlockIDs()
        copy.title += " copy"
        copy.createdAt = .now
        copy.updatedAt = .now
        add(copy)
    }

    // MARK: Files

    func url(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).\(Self.fileExtension)")
    }

    private func scheduleSave(_ script: Script, delay: Duration = .milliseconds(600)) {
        pendingSaves[script.id]?.cancel()
        let url = url(for: script.id)
        pendingSaves[script.id] = Task { [script] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, !deleted.contains(script.id) else { return }
            await Self.write(script, to: url)
            // Deleted while that write was in flight: take the file away again.
            if deleted.contains(script.id) { try? FileManager.default.removeItem(at: url) } else { sync?.scriptSaved() }
        }
    }

    /// Flush on quit.
    func saveAllNow() {
        for script in scripts where !deleted.contains(script.id) {
            if let data = try? Self.encoder.encode(script) { try? data.write(to: url(for: script.id), options: .atomic) }
        }
    }

    @concurrent
    nonisolated private static func write(_ script: Script, to url: URL) async {
        do {
            try encoder.encode(script).write(to: url, options: .atomic)
        } catch {
            NSLog("LineLearner: failed to save \(url.lastPathComponent): \(error)")
        }
    }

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

    // MARK: Sharing

    func export(_ id: UUID, to url: URL) throws {
        guard let script = script(id) else { return }
        try Self.encoder.encode(script).write(to: url, options: .atomic)
    }

    /// Imports a script shared by a castmate (`.greenroom`, or `.linelearner` from before). Gets a fresh ID so it never clobbers.
    @discardableResult
    func importShared(from url: URL) throws -> Script {
        var script = try Self.decoder.decode(Script.self, from: Data(contentsOf: url))
        script.id = UUID()
        script.updatedAt = .now
        return add(script)
    }
}
