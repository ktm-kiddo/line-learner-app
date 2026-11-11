#if os(watchOS)
import Foundation
import Observation
import WatchConnectivity
import LineLearnerCore

/// This watch's end of the connection to the iPhone app (see `WatchSync` for what the two say):
/// takes in the scripts and voices the phone sends, and carries the remote control's commands
/// and state.
final class PhoneLink: NSObject {
    private unowned let model: WatchModel
    private var session: WCSession { WCSession.default }
    /// Pieces of scripts being sent live, by script and digest.
    private var parts: [String: [Int: Data]] = [:]
    /// When each script was last asked for, so the phone isn't asked again while it's answering.
    private var asked: [UUID: Date] = [:]
    private var askTask: Task<Void, Never>?

    init(model: WatchModel) {
        self.model = model
        super.init()
        model.transmit = { [weak self] in self?.send($0) }
        session.delegate = self
        session.activate()
        observeSupporter()
    }

    /// Bought here on the watch (or refunded): tell the phone, which hears from its own App Store
    /// only later. Only this watch's own purchase, never what the phone said, so a refund can't
    /// be kept alive by each side repeating the other.
    private func observeSupporter() {
        withObservationTracking {
            _ = model.supporter.isSupporter
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeSupporter()
                self?.publishHave()
            }
        }
    }

    private func send(_ command: RemoteCommand) {
        guard session.activationState == .activated else { return }
        let message = [WatchSync.Key.command: WatchSync.encode(command)]
        if command.isLasting {
            // Now if it can be, and otherwise whenever the phone next wakes.
            guard session.isReachable else { return _ = session.transferUserInfo(message) }
            session.sendMessage(message, replyHandler: nil) { _ in
                Task { @MainActor in _ = self.session.transferUserInfo(message) }
            }
        } else if session.isReachable {
            session.sendMessage(message, replyHandler: nil) { _ in
                Task { @MainActor in self.reachabilityChanged() }
            }
        }
    }

    /// Tells the phone which scripts are here (it sends the ones that aren't), and whether
    /// Greenroom Supporter was bought on this watch.
    private func publishHave() {
        guard session.activationState == .activated else { return }
        try? session.updateApplicationContext([WatchSync.Key.have: model.store.have, WatchSync.Key.supporter: model.supporter.isSupporter])
    }

    private func apply(manifest data: Data?) {
        guard let manifest = WatchSync.decode(WatchSync.Manifest.self, from: data) else { return }
        model.store.apply(manifest)
        publishHave()
        askSoon()
    }

    /// Scripts come as files in the background, when the system gets to them. With the app open
    /// and the phone in reach, there's no need to wait: ask for what's still missing.
    private func askSoon() {
        askTask?.cancel()
        askTask = Task { [weak self] in
            // A file already on its way usually lands within a moment.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.ask()
        }
    }

    private func ask() {
        guard session.activationState == .activated, session.isReachable else { return }
        let now = Date.now
        let missing = model.store.missing.filter { now.timeIntervalSince(asked[$0] ?? .distantPast) > 20 }
        guard !missing.isEmpty else { return }
        for id in missing { asked[id] = now }
        session.sendMessage([WatchSync.Key.want: missing.map(\.uuidString)], replyHandler: nil, errorHandler: nil)
    }

    /// One piece of a script sent live: install it once they're all here.
    private func received(part: Data, index: Int, of count: Int, script: String, digest: String) {
        let key = script + digest
        parts[key, default: [:]][index] = part
        guard let pieces = parts[key], pieces.count == count else { return }
        parts[key] = nil
        guard let payload = WatchSync.Parts.join((0..<count).compactMap { pieces[$0] }) else { return }
        install(payload, digest: digest)
    }

    private func install(_ payload: Data, digest: String) {
        let script = model.store.install(payload, digest: digest)
        publishHave()
        // New words may need new voices: the phone knows.
        if let script { model.requestAudio(for: script.id, again: true) }
    }

    /// One piece of a bundle of audio sent live (as the Simulator has to).
    private func received(part: Data, index: Int, of count: Int, bundle: Int, of bundles: Int, script: UUID, version: String) {
        let key = "\(script.uuidString)\(version)#\(bundle)"
        parts[key, default: [:]][index] = part
        guard let pieces = parts[key], pieces.count == count else { return }
        parts[key] = nil
        guard let data = WatchSync.Parts.join((0..<count).compactMap { pieces[$0] }) else { return }
        model.received(audio: data, of: script, version: version, index: bundle, count: bundles)
    }

    /// Whether the phone says Greenroom Supporter, which unlocks this app, has been bought.
    /// (Phones from before it existed don't say.)
    private func heard(supporter: Bool?) {
        if let supporter, supporter != model.phoneSaysSupporter { model.phoneSaysSupporter = supporter }
    }

    private func reachabilityChanged() {
        model.isReachable = session.activationState == .activated && session.isReachable
        if model.isReachable {
            send(.state)
            askSoon()
            model.requestUnfinishedAudio()
        }
    }
}

// Called by the system on its own queue: each hops to the main actor with plain values.
extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let manifest = session.receivedApplicationContext[WatchSync.Key.manifest] as? Data
        let supporter = session.receivedApplicationContext[WatchSync.Key.supporter] as? Bool
        Task { @MainActor in
            self.heard(supporter: supporter)
            self.apply(manifest: manifest)
            self.publishHave()
            self.reachabilityChanged()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.reachabilityChanged() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let manifest = applicationContext[WatchSync.Key.manifest] as? Data
        let supporter = applicationContext[WatchSync.Key.supporter] as? Bool
        Task { @MainActor in
            self.heard(supporter: supporter)
            self.apply(manifest: manifest)
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The system deletes the file when this returns: read it now.
        guard let payload = try? Data(contentsOf: file.fileURL) else { return }
        if let bundle = file.metadata?[WatchSync.Key.bundle] as? Int {
            guard let script = (file.metadata?[WatchSync.Key.script] as? String).flatMap(UUID.init), let version = file.metadata?[WatchSync.Key.version] as? String,
                  let bundles = file.metadata?[WatchSync.Key.bundles] as? Int else { return }
            Task { @MainActor in self.model.received(audio: payload, of: script, version: version, index: bundle, count: bundles) }
        } else if let digest = file.metadata?[WatchSync.Key.digest] as? String {
            Task { @MainActor in self.install(payload, digest: digest) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let data = message[WatchSync.Key.state] as? Data {
            let manifest = message[WatchSync.Key.manifest] as? Data
            let supporter = message[WatchSync.Key.supporter] as? Bool
            Task { @MainActor in
                self.heard(supporter: supporter)
                if let state = WatchSync.decode(RemoteState.self, from: data) { self.model.remote = state }
                self.apply(manifest: manifest)
            }
        } else if let data = message[WatchSync.Key.audio] as? Data {
            Task { @MainActor in
                if let status = WatchSync.decode(WatchAudio.Status.self, from: data) { self.model.heard(status) }
            }
        } else if let part = message[WatchSync.Key.part] as? Data, let index = message[WatchSync.Key.index] as? Int,
                  let count = message[WatchSync.Key.count] as? Int, let script = message[WatchSync.Key.script] as? String {
            if let digest = message[WatchSync.Key.digest] as? String {
                Task { @MainActor in self.received(part: part, index: index, of: count, script: script, digest: digest) }
            } else if let bundle = message[WatchSync.Key.bundle] as? Int, let bundles = message[WatchSync.Key.bundles] as? Int,
                      let version = message[WatchSync.Key.version] as? String, let id = UUID(uuidString: script) {
                Task { @MainActor in self.received(part: part, index: index, of: count, bundle: bundle, of: bundles, script: id, version: version) }
            }
        }
    }
}
#endif
