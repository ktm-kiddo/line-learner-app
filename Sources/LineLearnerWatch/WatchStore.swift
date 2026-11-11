import Foundation
import Observation
import LineLearnerCore

/// The scripts on this watch: copies of the ones on the iPhone.
///
/// They arrive one file at a time, whenever the phone can send them, and the phone's manifest
/// says which belong here, in what order, and who you're playing in each (see `WatchSync`).
/// A script's voices come separately, when you ask for them, in bundles (see `WatchAudio`);
/// this keeps count of them, and the rehearsal's library keeps the audio itself.
///
///     LineLearner/Scripts/<id>.linelearner    the script
///     LineLearner/index.json                  each script's digest, the library's order, and
///                                             how much of each script's audio is here
@Observable
final class WatchStore {
    private(set) var scripts: [Script] = []
    /// The phone has said what's in its library at least once (so an empty list means it's empty).
    private(set) var hasSynced = false
    /// Scripts the phone has that haven't arrived yet.
    private(set) var incoming = 0
    /// The audio asked for, by script.
    private(set) var audio: [String: Audio] = [:]

    /// A script's voices, as far as they've got here.
    struct Audio: Codable, Hashable {
        /// Which audio it is (nil until the phone says), and how many bundles it comes in.
        var version: String?
        var count = 0
        var received: Set<Int> = []

        var isComplete: Bool { version != nil && received.count >= count }
        var fraction: Double { count > 0 ? Double(received.count) / Double(count) : 0 }
    }

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let indexURL: URL
    @ObservationIgnored private var index = Index()

    private struct Index: Codable {
        var digests: [String: String] = [:]
        var order: [UUID] = []
        /// The digests the phone's manifest gave: what `digests` should come to match.
        var wanted: [String: String] = [:]
        /// Who you play in each, for scripts that arrive after the manifest that said so.
        var mine: [String: Set<UUID>] = [:]
        var hasSynced = false
        var audio: [String: Audio]?
    }

    init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner", isDirectory: true)
        directory = base.appendingPathComponent("Scripts", isDirectory: true)
        indexURL = base.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        index = WatchSync.decode(Index.self, from: try? Data(contentsOf: indexURL)) ?? Index()
        hasSynced = index.hasSynced
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        scripts = files.filter { $0.pathExtension == "linelearner" }.compactMap { try? WatchSync.script(from: Data(contentsOf: $0)) }
        audio = (index.audio ?? [:]).filter { id, _ in scripts.contains { $0.id.uuidString == id } }
        // A digest without its script (or the other way round) would never be put right.
        index.digests = index.digests.filter { id, _ in scripts.contains { $0.id.uuidString == id } }
        sort()
    }

    func script(_ id: UUID?) -> Script? {
        guard let id else { return nil }
        return scripts.first { $0.id == id }
    }

    /// What to tell the phone is here, so it sends the rest.
    var have: [String: String] { index.digests }

    /// Scripts the phone has that aren't here, or are newer there.
    var missing: [UUID] {
        index.order.filter { index.wanted[$0.uuidString] != nil && index.wanted[$0.uuidString] != index.digests[$0.uuidString] }
    }

    /// The digest the phone gave for a script: the copy to accept.
    func wantedDigest(_ id: UUID) -> String? { index.wanted[id.uuidString] }

    /// A script arrived from the phone: new, or a newer copy of one already here.
    @discardableResult
    func install(_ payload: Data, digest: String) -> Script? {
        guard var script = try? WatchSync.script(from: payload) else { return nil }
        // The payload doesn't say who you play: the manifest did, or you chose here.
        let mine = index.mine[script.id.uuidString] ?? self.script(script.id)?.myCharacterIDs ?? []
        script.myCharacterIDs = mine.intersection(script.characters.map(\.id))
        scripts.removeAll { $0.id == script.id }
        scripts.append(script)
        index.digests[script.id.uuidString] = digest
        if !index.order.contains(script.id) { index.order.insert(script.id, at: 0) }
        sort()
        save(script)
        saveIndex()
        return script
    }

    /// The phone's library changed: forget scripts deleted there, and take its order and casting.
    func apply(_ manifest: WatchSync.Manifest) {
        let wanted = Set(manifest.scripts.map(\.id))
        for script in scripts where !wanted.contains(script.id) {
            try? FileManager.default.removeItem(at: url(script.id))
            index.digests[script.id.uuidString] = nil
            audio[script.id.uuidString] = nil
        }
        scripts.removeAll { !wanted.contains($0.id) }
        index.mine = Dictionary(manifest.scripts.map { ($0.id.uuidString, Set($0.mine)) }) { first, _ in first }
        for entry in manifest.scripts {
            guard let i = scripts.firstIndex(where: { $0.id == entry.id }) else { continue }
            let mine = Set(entry.mine).intersection(scripts[i].characters.map(\.id))
            if scripts[i].myCharacterIDs != mine {
                scripts[i].myCharacterIDs = mine
                save(scripts[i])
            }
        }
        index.order = manifest.scripts.map(\.id)
        index.wanted = Dictionary(manifest.scripts.map { ($0.id.uuidString, $0.digest) }) { first, _ in first }
        index.hasSynced = true
        hasSynced = true
        sort()
        saveIndex()
    }

    /// Who you're playing, chosen on the watch. (The phone is told separately, and agrees.)
    func setMine(_ characters: Set<UUID>, in scriptID: UUID) {
        guard let i = scripts.firstIndex(where: { $0.id == scriptID }) else { return }
        scripts[i].myCharacterIDs = characters
        index.mine[scriptID.uuidString] = characters
        save(scripts[i])
        saveIndex()
    }

    // MARK: Voices

    /// You asked for a script's voices.
    func wantAudio(_ scriptID: UUID) {
        guard audio[scriptID.uuidString] == nil else { return }
        audio[scriptID.uuidString] = Audio()
        saveIndex()
    }

    /// The phone said which audio it's sending (or sent some). Returns whether what was here is
    /// of another version, and has to go.
    @discardableResult
    func audioBegan(_ scriptID: UUID, version: String, count: Int) -> Bool {
        guard let known = audio[scriptID.uuidString], known.version != version || known.count != count else { return false }
        audio[scriptID.uuidString] = Audio(version: version, count: count)
        saveIndex()
        return known.version != nil
    }

    func audioArrived(_ scriptID: UUID, bundle: Int) {
        guard audio[scriptID.uuidString]?.received.contains(bundle) == false else { return }
        audio[scriptID.uuidString]?.received.insert(bundle)
        saveIndex()
    }

    func removeAudio(_ scriptID: UUID) {
        audio[scriptID.uuidString] = nil
        saveIndex()
    }

    private func sort() {
        let place = Dictionary(index.order.enumerated().map { ($1, $0) }) { first, _ in first }
        scripts.sort { (place[$0.id] ?? -1, $0.title) < (place[$1.id] ?? -1, $1.title) }
        incoming = index.hasSynced ? index.order.count { script($0) == nil } : 0
    }

    private func save(_ script: Script) {
        try? WatchSync.encode(script).write(to: url(script.id), options: .atomic)
    }

    private func saveIndex() {
        index.audio = audio
        try? WatchSync.encode(index).write(to: indexURL, options: .atomic)
    }

    private func url(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).linelearner") }
}
