#if !os(watchOS)
import Foundation
import Observation

// MARK: - Deciding

/// What one sync does, worked out from when each copy of each script was last saved. Pure, so the
/// rules are tested on their own:
/// - a script only here goes up, one only in iCloud comes down;
/// - where both have it, the copy saved later wins (whole seconds: files keep no more);
/// - a deletion (a marker in iCloud with its time) removes the copies saved before it, and is
///   forgotten when a copy was saved after it, which then stays.
public enum CloudSyncPlan {
    public struct Steps: Equatable, Sendable {
        public var upload: Set<UUID> = []
        public var download: Set<UUID> = []
        public var deleteHere: Set<UUID> = []
        /// iCloud copies a deletion is for, left there by a device that hadn't caught up.
        public var deleteInCloud: Set<UUID> = []
        public var forgetDeletion: Set<UUID> = []
        public init() {}
        public var isEmpty: Bool { self == Steps() }
    }

    public static func steps(here: [UUID: Date], cloud: [UUID: Date], deleted: [UUID: Date]) -> Steps {
        var steps = Steps()
        for id in Set(here.keys).union(cloud.keys).union(deleted.keys) {
            var local = here[id].map(second), remote = cloud[id].map(second)
            if let deletion = deleted[id].map(second) {
                guard max(local ?? .min, remote ?? .min) > deletion else {
                    if local != nil { steps.deleteHere.insert(id) }
                    if remote != nil { steps.deleteInCloud.insert(id) }
                    continue
                }
                steps.forgetDeletion.insert(id)
                // A copy saved before the deletion is out of date: the later one replaces it.
                if let saved = local, saved <= deletion { local = nil }
                if let saved = remote, saved <= deletion { remote = nil }
            }
            switch (local, remote) {
            case let (local?, remote?): if local > remote { steps.upload.insert(id) } else if remote > local { steps.download.insert(id) }
            case (_?, nil): steps.upload.insert(id)
            case (nil, _?): steps.download.insert(id)
            case (nil, nil): break
            }
        }
        // A copy that's coming down replaces the one here, rather than deleting it.
        steps.deleteHere.subtract(steps.download)
        return steps
    }

    static func second(_ date: Date) -> Int64 { Int64(date.timeIntervalSinceReferenceDate.rounded(.down)) }
}

// MARK: - The folder in iCloud

/// Greenroom's folder in its iCloud container (hidden from the Files app: it's outside Documents):
///
///     Scripts/<id>.linelearner    each script, the same JSON as the library's own files
///     Deleted/<id>.json           when a script was deleted, so other devices delete it too
///
/// Every read and write is coordinated with iCloud's own, so nothing reads a half-written file.
/// It blocks, so it's used off the main thread. In tests it's any folder.
public struct CloudScriptFolder: Sendable {
    public static let containerID = "iCloud.org.linelearner.LineLearner"
    public let root: URL
    var scriptsFolder: URL { root.appendingPathComponent("Scripts", isDirectory: true) }
    var deletedFolder: URL { root.appendingPathComponent("Deleted", isDirectory: true) }

    public init(root: URL) { self.root = root }

    /// The app's iCloud container, or nil: no iCloud account, or a copy of the app not signed with
    /// iCloud (such as one built on this Mac). Can take a while the first time: not on the main thread.
    public static func locate() -> CloudScriptFolder? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerID).map(CloudScriptFolder.init)
    }

    public struct Listing: Sendable {
        /// When each script in iCloud was saved.
        public var scripts: [UUID: Date] = [:]
        public var deleted: [UUID: Date] = [:]
        /// Scripts still on their way down to this device: another sync follows when they arrive.
        public var downloading = 0
    }

    public func list() throws -> Listing {
        try make()
        var listing = Listing()
        for url in try contents(of: scriptsFolder) {
            if let name = Self.placeholderName(url) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: scriptsFolder.appendingPathComponent(name))
                listing.downloading += 1
                continue
            }
            guard url.pathExtension == "linelearner", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if let status, status != .current {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                listing.downloading += 1
                continue
            }
            if let stamp = try? Self.decoder.decode(Stamp.self, from: read(url)) { listing.scripts[id] = stamp.savedAt ?? stamp.updatedAt }
        }
        for url in try contents(of: deletedFolder) {
            let file = Self.placeholderName(url).map { deletedFolder.appendingPathComponent($0) } ?? url
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            if file != url { try? FileManager.default.startDownloadingUbiquitousItem(at: file); listing.downloading += 1; continue }
            if let deletion = try? Self.decoder.decode(Deletion.self, from: read(url)) { listing.deleted[id] = deletion.deletedAt }
        }
        return listing
    }

    public func script(_ id: UUID) throws -> Data { try read(scriptURL(id)) }

    public func save(_ data: Data, for id: UUID) throws {
        try make()
        try write(data, to: scriptURL(id))
    }

    /// Deletes the script here and leaves word for the other devices.
    public func markDeleted(_ id: UUID, at date: Date = .now) throws {
        try make()
        try write(Self.encoder.encode(Deletion(deletedAt: date)), to: deletionURL(id))
        try remove(scriptURL(id))
    }

    public func removeScript(_ id: UUID) throws { try remove(scriptURL(id)) }
    public func forgetDeletion(_ id: UUID) throws { try remove(deletionURL(id)) }

    // MARK: Files

    private struct Stamp: Decodable { var savedAt: Date?; var updatedAt: Date }
    private struct Deletion: Codable { var deletedAt: Date }

    private func scriptURL(_ id: UUID) -> URL { scriptsFolder.appendingPathComponent("\(id.uuidString).linelearner") }
    private func deletionURL(_ id: UUID) -> URL { deletedFolder.appendingPathComponent("\(id.uuidString).json") }

    /// "…/.<name>.icloud", how iOS lists a file it hasn't downloaded: its real name.
    private static func placeholderName(_ url: URL) -> String? {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    private func make() throws {
        for folder in [scriptsFolder, deletedFolder] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    private func contents(of folder: URL) throws -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey])) ?? []
    }

    private func read(_ url: URL) throws -> Data {
        try coordinate { coordinator, error, done in
            coordinator.coordinate(readingItemAt: url, options: [], error: error) { url in done(Result { try Data(contentsOf: url) }) }
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        try coordinate { coordinator, error, done in
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: error) { url in done(Result { try data.write(to: url, options: .atomic) }) }
        }
    }

    private func remove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinate { coordinator, error, done in
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: error) { url in
                done(Result {
                    guard FileManager.default.fileExists(atPath: url.path) else { return }
                    try FileManager.default.removeItem(at: url)
                })
            }
        }
    }

    /// Runs a coordinated access and returns what its accessor produced, or the coordinator's error.
    private func coordinate<T>(_ access: (NSFileCoordinator, NSErrorPointer, (Result<T, Error>) -> Void) -> Void) throws -> T {
        var outcome: Result<T, Error>?
        var error: NSError?
        access(NSFileCoordinator(filePresenter: nil), &error) { outcome = $0 }
        if let outcome { return try outcome.get() }
        throw error ?? CocoaError(.fileReadUnknown)
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}


// MARK: - Syncing

/// Keeps a device's scripts in step with iCloud, when it's turned on (Settings). Only the scripts
/// travel, not their audio: that can be hundreds of megabytes, and is made again where it's needed.
///
/// The library tells it when a script is saved or deleted; it syncs a moment later, when the app
/// comes to the front, and when iCloud brings a change from another device.
@MainActor @Observable
public final class ScriptSync {
    public enum Status: Equatable, Sendable {
        case off
        case syncing
        case upToDate(Date)
        /// Scripts still coming down from iCloud.
        case downloading(Int)
        case noAccount
        /// This copy of the app isn't signed to use iCloud.
        case unavailable
        case failed(String)
    }

    public private(set) var status: Status = .off

    public var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: key)
            if isOn { start() } else { stop() }
        }
    }

    /// The library's side: its scripts; taking scripts from iCloud (as they are, keeping when they
    /// were saved); deleting one that was deleted on another device.
    public struct Library {
        public var scripts: () -> [Script]
        public var take: ([Script]) -> Void
        public var delete: (UUID) -> Void
        public var encode: @Sendable (Script) throws -> Data
        public var decode: @Sendable (Data) throws -> Script

        public init(scripts: @escaping () -> [Script], take: @escaping ([Script]) -> Void, delete: @escaping (UUID) -> Void,
                    encode: @escaping @Sendable (Script) throws -> Data, decode: @escaping @Sendable (Data) throws -> Script) {
            self.scripts = scripts; self.take = take; self.delete = delete; self.encode = encode; self.decode = decode
        }
    }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String
    /// A test's folder, in place of iCloud.
    @ObservationIgnored private let testFolder: CloudScriptFolder?
    @ObservationIgnored private var folder: CloudScriptFolder?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    /// Deleted on another device, so deleted here: nothing to tell iCloud.
    @ObservationIgnored private var deletingFromCloud: Set<UUID> = []
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    public init(library: Library, defaults: UserDefaults = .standard, key: String = "syncScriptsWithICloud",
                testFolder: CloudScriptFolder? = nil) {
        self.library = library
        self.defaults = defaults
        self.key = key
        self.testFolder = testFolder
        isOn = defaults.bool(forKey: key)
        if isOn { start() }
    }

    /// A script was saved here.
    public func scriptSaved() { schedule() }

    /// A script was deleted here: the other devices delete it too. Kept until a sync has told
    /// iCloud, even across launches, so a quick quit doesn't bring it back.
    public func scriptDeleted(_ id: UUID) {
        guard isOn, deletingFromCloud.remove(id) == nil else { return }
        pendingDeletions[id] = .now
        schedule()
    }

    /// Syncs now (or straight after the sync under way).
    public func syncNow() {
        guard isOn else { return }
        scheduled?.cancel()
        scheduled = nil
        guard running == nil else { again = true; return }
        running = Task { await sync() }
    }

    /// Runs what's waiting, and waits for it to finish. For tests.
    public func finished() async {
        if scheduled != nil { syncNow() }
        while let task = running { await task.value }
    }

    // MARK: Running

    private var pendingDeletions: [UUID: Date] {
        get {
            let saved = defaults.dictionary(forKey: key + ".deleted") as? [String: Double] ?? [:]
            return Dictionary(uniqueKeysWithValues: saved.compactMap { id, time in UUID(uuidString: id).map { ($0, Date(timeIntervalSinceReferenceDate: time)) } })
        }
        set {
            defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.uuidString, $1.timeIntervalSinceReferenceDate) }), forKey: key + ".deleted")
        }
    }

    private func schedule(after delay: Duration = .seconds(2)) {
        guard isOn else { return }
        scheduled?.cancel()
        scheduled = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            syncNow()
        }
    }

    private func start() {
        watch()
        syncNow()
    }

    private func stop() {
        scheduled?.cancel()
        scheduled = nil
        query?.stop()
        query = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        status = .off
    }

    private func sync() async {
        defer {
            running = nil
            if again, isOn { again = false; syncNow() }
        }
        guard isOn else { return }
        if case .upToDate = status {} else { status = .syncing }
        if folder == nil {
            if let testFolder {
                folder = testFolder
            } else {
                guard FileManager.default.ubiquityIdentityToken != nil else { status = .noAccount; return }
                folder = await Task.detached { CloudScriptFolder.locate() }.value
                guard folder != nil else { status = .unavailable; return }
            }
        }
        guard let folder, isOn else { return }

        let scripts = library.scripts()
        let here = Dictionary(scripts.map { ($0.id, $0.savedAt ?? $0.updatedAt) }, uniquingKeysWith: max)
        let byID = Dictionary(scripts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let deletions = pendingDeletions
        let encode = library.encode, decode = library.decode
        let outcome = await Task.detached { () -> Result<(CloudSyncPlan.Steps, [Script], Int), Error> in
            Result {
                for (id, date) in deletions { try folder.markDeleted(id, at: date) }
                let listing = try folder.list()
                let steps = CloudSyncPlan.steps(here: here, cloud: listing.scripts, deleted: listing.deleted)
                for id in steps.forgetDeletion { try folder.forgetDeletion(id) }
                for id in steps.deleteInCloud { try folder.removeScript(id) }
                for id in steps.upload { if let script = byID[id] { try folder.save(encode(script), for: id) } }
                let downloaded = steps.download.compactMap { id in try? decode(folder.script(id)) }
                return (steps, downloaded, listing.downloading)
            }
        }.value
        // Turned off meanwhile: leave the library as it is.
        guard isOn else { return }

        switch outcome {
        case .failure(let error):
            status = .failed(error.localizedDescription)
        case .success(let (steps, downloaded, downloading)):
            var waiting = pendingDeletions
            for id in deletions.keys where waiting[id] == deletions[id] { waiting[id] = nil }
            pendingDeletions = waiting
            // A script changed here while that ran keeps its change, which goes up next time.
            let now = Dictionary(library.scripts().map { ($0.id, $0.savedAt ?? $0.updatedAt) }, uniquingKeysWith: max)
            let unchanged = { (id: UUID) in now[id].map(CloudSyncPlan.second) == here[id].map(CloudSyncPlan.second) }
            let taken = downloaded.filter { unchanged($0.id) || now[$0.id] == nil }
            if !taken.isEmpty { library.take(taken) }
            for id in steps.deleteHere where now[id] != nil && unchanged(id) {
                deletingFromCloud.insert(id)
                library.delete(id)
            }
            status = downloading > 0 ? .downloading(downloading) : .upToDate(.now)
        }
    }

    /// Changes from other devices, the iCloud account changing, and the app coming to the front.
    private func watch() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            .NSUbiquityIdentityDidChange,
            // AppKit's and UIKit's, by name: this is Foundation-only.
            Notification.Name("NSApplicationDidBecomeActiveNotification"),
            Notification.Name("UIApplicationDidBecomeActiveNotification"),
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let accountChanged = notification.name == .NSUbiquityIdentityDidChange
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if accountChanged, self.testFolder == nil { self.folder = nil }
                    self.schedule(after: .milliseconds(500))
                }
            })
        }
        guard testFolder == nil else { return }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K LIKE '*.linelearner' OR %K LIKE '*.json'", NSMetadataItemFSNameKey, NSMetadataItemFSNameKey)
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(center.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule(after: .seconds(1)) }
            })
        }
        query.start()
        self.query = query
    }
}
extension ScriptSync.Status {
    /// What's happening, for under the switch in Settings (nil when it's off).
    public var summary: String? {
        switch self {
        case .off: nil
        case .syncing: "Syncing…"
        case .upToDate(let date): "Up to date (\(date.formatted(date: .omitted, time: .shortened)))."
        case .downloading(let count): "Bringing \(count == 1 ? "a script" : "\(count) scripts") down from iCloud…"
        #if os(macOS)
        case .noAccount: "Sign in to iCloud in System Settings to sync your scripts."
        #else
        case .noAccount: "Sign in to iCloud in the Settings app to sync your scripts."
        #endif
        case .unavailable: "This copy of Greenroom can't use iCloud. The App Store version can."
        case .failed(let reason): "Couldn't sync: \(reason)"
        }
    }
}
#endif
