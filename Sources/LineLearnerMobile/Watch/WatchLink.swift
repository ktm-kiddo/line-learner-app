#if !os(watchOS)
import Foundation
import Observation
import LineLearnerCore
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// This iPhone's end of the Apple Watch app (see `WatchSync` for what the two say).
///
/// - Scripts: whenever the library changes, the watch is told what's in it and sent the scripts
///   it doesn't have yet. The system delivers them when it can, with either app closed.
/// - Remote control: while the watch app is on screen, it's kept up to date with the rehearsal
///   (whose line it is, how far through), and its buttons do what the phone's do.
/// - Voices: when the watch asks for a script's audio, to rehearse without the phone, it's made
///   and sent a bundle at a time (see `WatchAudio`).
///
/// (On macOS, where the phone app is built for tests, there's no watch and this does nothing.)
final class WatchLink: NSObject {
    private unowned let model: PhoneModel
    /// Digests of the scripts sent since the watch last said what it has, so nothing goes twice.
    private var sent: [String: String] = [:]
    /// Payloads and digests of scripts as last encoded: who you play and where you're up to
    /// change often, the words rarely.
    private var encoded: [UUID: (script: Script, payload: Data, digest: String)] = [:]
    private var syncTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?
    private var lastState: RemoteState?
    private let outbox: URL
    private let audio: WatchAudioMaker
    /// Scripts whose audio is being made and sent.
    private var downloads: [UUID: Task<Void, Never>] = [:]

    init(model: PhoneModel) {
        self.model = model
        audio = WatchAudioMaker(voices: model.voices)
        outbox = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LineLearner/WatchOutbox", isDirectory: true)
        super.init()
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        try? FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
        WCSession.default.delegate = self
        WCSession.default.activate()
        observeLibrary()
        observeRehearsal()
        observeSupporter()
        #endif
    }

    /// The watch app comes with Greenroom Supporter: until it's bought, the watch hears only that.
    /// Bought on the watch counts too: this phone's App Store may not have heard yet.
    private var isUnlocked: Bool { model.supporter.isSupporter || watchSaysSupporter }

    /// Whether the watch's own App Store says Greenroom Supporter was bought.
    private var watchSaysSupporter = false {
        didSet {
            guard watchSaysSupporter != oldValue else { return }
            #if canImport(WatchConnectivity)
            sync()
            sendState(force: true)
            #endif
            // And ask this phone's App Store, so the themes here unlock too.
            if watchSaysSupporter { Task { await model.supporter.refresh() } }
        }
    }

    /// The manifest of a library, and each script's payload, reusing what's already encoded.
    func manifest(of scripts: [Script]) -> WatchSync.Manifest {
        var known: [UUID: (script: Script, payload: Data, digest: String)] = [:]
        let entries = scripts.map { script -> WatchSync.Manifest.Entry in
            var words = script
            words.myCharacterIDs = []
            let entry: (script: Script, payload: Data, digest: String)
            if let last = encoded[script.id], last.script == words {
                entry = last
            } else {
                let payload = WatchSync.payload(for: script)
                entry = (words, payload, WatchSync.digest(payload))
            }
            known[script.id] = entry
            // Sorted, so the same cast always makes the same manifest.
            return .init(id: script.id, digest: entry.digest, mine: script.myCharacterIDs.sorted { $0.uuidString < $1.uuidString })
        }
        encoded = known
        return WatchSync.Manifest(scripts: entries)
    }

    // MARK: Voices

    /// The watch asked for a script's audio. `have`: the bundles of `version` it already has.
    func download(_ scriptID: UUID, version: String?, have: Set<Int>) {
        #if canImport(WatchConnectivity)
        guard isUnlocked else { return }
        downloads[scriptID]?.cancel()
        downloads[scriptID] = Task { [weak self] in
            await self?.sendAudio(of: scriptID, version: version, have: have)
        }
        #endif
    }

    func cancelDownload(_ scriptID: UUID) {
        downloads[scriptID]?.cancel()
        downloads[scriptID] = nil
        #if canImport(WatchConnectivity)
        for transfer in session.outstandingFileTransfers where transfer.file.metadata?[WatchSync.Key.bundle] != nil
            && transfer.file.metadata?[WatchSync.Key.script] as? String == scriptID.uuidString {
            transfer.cancel()
        }
        #endif
    }

    #if canImport(WatchConnectivity)
    private var session: WCSession { WCSession.default }

    private func sendAudio(of scriptID: UUID, version: String?, have: Set<Int>) async {
        guard session.activationState == .activated else { return }
        guard let script = model.library.script(scriptID) else {
            return report(.init(script: scriptID, version: version ?? "", count: 0, sent: 0, error: "That script isn't on your iPhone any more."))
        }
        let plan = audio.plan(for: script)
        // Bundles still waiting for the watch count as sent; ones of an older version are dropped.
        var done = version == plan.version ? have : []
        for transfer in session.outstandingFileTransfers {
            guard let bundle = transfer.file.metadata?[WatchSync.Key.bundle] as? Int,
                  transfer.file.metadata?[WatchSync.Key.script] as? String == scriptID.uuidString else { continue }
            if transfer.file.metadata?[WatchSync.Key.version] as? String == plan.version { done.insert(bundle) } else { transfer.cancel() }
        }
        var status = WatchAudio.Status(script: scriptID, version: plan.version, count: plan.bundles.count, sent: done.count)
        report(status)
        for index in plan.bundles.indices where !done.contains(index) {
            do {
                let bundle = try await audio.bundle(index, of: plan, for: script)
                try Task.checkCancellation()
                send(bundle, index: index, of: plan, for: scriptID)
            } catch is CancellationError {
                return
            } catch {
                status.error = error.localizedDescription
                return report(status)
            }
            status.sent += 1
            report(status)
        }
        downloads[scriptID] = nil
    }

    private func send(_ bundle: Data, index: Int, of plan: WatchAudioMaker.Plan, for scriptID: UUID) {
        let about: [String: Any] = [WatchSync.Key.script: scriptID.uuidString, WatchSync.Key.version: plan.version,
                                    WatchSync.Key.bundle: index, WatchSync.Key.bundles: plan.bundles.count]
        #if targetEnvironment(simulator)
        // The Simulator never delivers files: send it live, in pieces, as scripts are.
        let parts = WatchSync.Parts.split(bundle)
        for (i, part) in parts.enumerated() {
            session.sendMessage(about.merging([WatchSync.Key.part: part, WatchSync.Key.index: i, WatchSync.Key.count: parts.count]) { $1 },
                                replyHandler: nil, errorHandler: nil)
        }
        #else
        let file = outbox.appendingPathComponent("\(scriptID.uuidString)-\(plan.version)-\(index).audio")
        guard (try? bundle.write(to: file, options: .atomic)) != nil else { return }
        session.transferFile(file, metadata: about)
        #endif
    }

    /// Tells the watch how its download is going, if it's there to hear.
    private func report(_ status: WatchAudio.Status) {
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([WatchSync.Key.audio: WatchSync.encode(status)], replyHandler: nil, errorHandler: nil)
    }

    // MARK: Scripts

    private func observeLibrary() {
        withObservationTracking {
            _ = model.library.scripts
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeLibrary()
                self?.syncSoon()
            }
        }
    }

    /// Syncs once things settle: choosing a part changes the library several times in a row.
    private func syncSoon() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.sync()
        }
    }

    private func sync() {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        guard isUnlocked else {
            // No manifest, so the watch keeps what it has (in case the purchase is only being re-checked).
            try? session.updateApplicationContext([WatchSync.Key.supporter: false])
            return
        }
        let manifest = manifest(of: model.library.scripts)
        try? session.updateApplicationContext([WatchSync.Key.manifest: WatchSync.encode(manifest), WatchSync.Key.supporter: true])

        // Transfers still waiting for the watch: drop those for scripts since deleted or changed.
        var waiting: [String: String] = [:]
        let current = Dictionary(uniqueKeysWithValues: manifest.scripts.map { ($0.id.uuidString, $0.digest) })
        for transfer in session.outstandingFileTransfers {
            guard let id = transfer.file.metadata?[WatchSync.Key.script] as? String,
                  let digest = transfer.file.metadata?[WatchSync.Key.digest] as? String else { continue }
            if current[id] == digest { waiting[id] = digest } else { transfer.cancel() }
        }
        let have = sent.merging(waiting) { _, new in new }
        for id in manifest.missing(from: have) {
            guard let entry = encoded[id] else { continue }
            let file = outbox.appendingPathComponent("\(id.uuidString)-\(entry.digest).json")
            guard (try? entry.payload.write(to: file, options: .atomic)) != nil else { continue }
            session.transferFile(file, metadata: [WatchSync.Key.script: id.uuidString, WatchSync.Key.digest: entry.digest])
            sent[id.uuidString] = entry.digest
        }
    }

    /// The watch said which scripts it has (as it does after each one arrives, and when it's set up).
    private func watchHas(_ have: [String: String]) {
        sent = have
        sync()
    }

    /// The watch app is open and asked for scripts outright, rather than wait for their files.
    private func watchWants(_ ids: [String]) {
        guard isUnlocked, session.activationState == .activated, session.isReachable else { return }
        _ = manifest(of: model.library.scripts)
        for id in ids {
            guard let uuid = UUID(uuidString: id), let entry = encoded[uuid] else { continue }
            let parts = WatchSync.Parts.split(entry.payload)
            for (index, part) in parts.enumerated() {
                session.sendMessage([WatchSync.Key.script: id, WatchSync.Key.digest: entry.digest, WatchSync.Key.part: part,
                                     WatchSync.Key.index: index, WatchSync.Key.count: parts.count], replyHandler: nil, errorHandler: nil)
            }
        }
    }

    // MARK: Remote control

    private func observeRehearsal() {
        withObservationTracking {
            _ = model.remoteState
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeRehearsal()
                self?.sendStateSoon()
            }
        }
    }

    /// At most a few a second: your words arrive faster than the watch needs to hear about them.
    private func sendStateSoon() {
        guard stateTask == nil, session.activationState == .activated, session.isReachable else { return }
        stateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.stateTask = nil
            self?.sendState()
        }
    }

    /// `problem`: why the watch's last request couldn't be done. `withManifest`: say what's in
    /// the library too, for a watch app that's just opened (a newly installed one has heard nothing).
    private func sendState(force: Bool = false, problem: String? = nil, withManifest: Bool = false) {
        guard session.activationState == .activated, session.isReachable else { return }
        var state = model.remoteState
        if let problem { state.error = problem }
        guard force || state != lastState else { return }
        lastState = state
        var message: [String: Any] = [WatchSync.Key.state: WatchSync.encode(state), WatchSync.Key.supporter: isUnlocked]
        if withManifest, isUnlocked { message[WatchSync.Key.manifest] = WatchSync.encode(manifest(of: model.library.scripts)) }
        session.sendMessage(message, replyHandler: nil, errorHandler: nil)
    }

    private func received(_ data: Data) {
        guard let command = WatchSync.decode(RemoteCommand.self, from: data) else { return }
        guard isUnlocked || command == .state else {
            return sendState(force: true, problem: "Unlock the Apple Watch app with Greenroom Supporter, in Settings on your iPhone.")
        }
        let problem = model.perform(command)
        sendState(force: true, problem: problem, withManifest: command == .state)
    }

    /// Bought (or refunded): tell the watch, and send it the scripts.
    private func observeSupporter() {
        withObservationTracking {
            _ = model.supporter.isSupporter
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeSupporter()
                self?.sync()
                self?.sendState(force: true)
            }
        }
    }
    #endif
}

#if canImport(WatchConnectivity)
// Called by the system on its own queue: each hops to the main actor with plain values.
extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let have = session.receivedApplicationContext[WatchSync.Key.have] as? [String: String]
        let supporter = session.receivedApplicationContext[WatchSync.Key.supporter] as? Bool
        Task { @MainActor in
            if let have { self.sent = have }
            self.watchSaysSupporter = supporter ?? false
            self.sync()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Switched to another watch: start over with that one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
        Task { @MainActor in self.sent = [:] }
    }

    /// A watch was paired, or the watch app installed.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.sync() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.sendState(force: true) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let have = applicationContext[WatchSync.Key.have] as? [String: String] else { return }
        let supporter = applicationContext[WatchSync.Key.supporter] as? Bool
        Task { @MainActor in
            self.watchSaysSupporter = supporter ?? false
            self.watchHas(have)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let data = message[WatchSync.Key.command] as? Data {
            Task { @MainActor in self.received(data) }
        } else if let ids = message[WatchSync.Key.want] as? [String] {
            Task { @MainActor in self.watchWants(ids) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchSync.Key.command] as? Data else { return }
        Task { @MainActor in self.received(data) }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let file = fileTransfer.file.fileURL
        let id = fileTransfer.file.metadata?[WatchSync.Key.script] as? String
        let digest = fileTransfer.file.metadata?[WatchSync.Key.digest] as? String
        try? FileManager.default.removeItem(at: file)
        // It never got there: forget it was sent, so the next sync tries again.
        guard error != nil, let id else { return }
        Task { @MainActor in if self.sent[id] == digest { self.sent[id] = nil } }
    }
}
#endif
#endif
