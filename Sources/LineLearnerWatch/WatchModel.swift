import Foundation
import Observation
import LineLearnerCore
import LineLearnerMobile

/// Where the watch app can go.
enum Route: Hashable {
    case script(UUID)
    case scenes(UUID)
    /// One scene (`blocks`) of a script.
    case scene(UUID, blocks: Range<Int>, title: String)
    case part(UUID)
    /// Cue cards for a scene (`blocks`), or the whole play.
    case runLines(UUID, blocks: Range<Int>?)
    /// The rehearsal on this watch.
    case player
    /// The rehearsal on the iPhone.
    case remote
}

/// The watch app's object graph and the actions its screens share.
@Observable
final class WatchModel {
    let store: WatchStore
    /// The rehearsal on this watch: its speaker, its microphone, no phone needed.
    let local: LocalRehearsal
    var path: [Route] = []

    /// The rehearsal on the iPhone, as it last described it.
    var remote: RemoteState? {
        didSet { starting = nil }
    }
    /// The iPhone can be talked to right now.
    var isReachable = false {
        didSet { if !isReachable { starting = nil } }
    }
    /// A script the phone has been asked to play, until it says it is.
    private(set) var starting: UUID?

    /// How your line is hidden until you've said it (or, on a cue card, tried it).
    var memoryLevel: MemoryLevel {
        didSet { local.memoryLevel = memoryLevel }
    }

    /// What the phone last said about each script's audio it's sending.
    private(set) var sending: [UUID: WatchAudio.Status] = [:]
    /// When each script's audio was last asked for, so the phone isn't asked while it's at it.
    @ObservationIgnored private var askedForAudio: [UUID: Date] = [:]

    /// Greenroom Supporter, which unlocks this app, as this watch's App Store sees it.
    let supporter: Supporter
    /// Whether the phone last said it's been bought. Kept, so the app opens unlocked away from the phone.
    var phoneSaysSupporter: Bool {
        didSet { defaults.set(phoneSaysSupporter, forKey: "phoneSaysSupporter") }
    }
    /// Either is enough: the phone may have heard first, or be out of reach.
    var isUnlocked: Bool { supporter.isSupporter || phoneSaysSupporter }

    /// Sends a command to the phone. Set by `PhoneLink`; nil in tests and previews.
    @ObservationIgnored var transmit: ((RemoteCommand) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var link: AnyObject?

    /// The app's one model, connected to the iPhone. Made at launch, so scripts the phone sent
    /// while the app was closed are taken in even if it's woken in the background.
    static let shared: WatchModel = {
        let model = WatchModel(connectsToStore: true)
        #if os(watchOS)
        model.link = PhoneLink(model: model)
        #endif
        return model
    }()

    /// `connectsToStore`: only the app's own model asks the App Store; tests don't.
    init(root: URL? = nil, defaults: UserDefaults = .standard, connectsToStore: Bool = false) {
        store = WatchStore(root: root)
        local = LocalRehearsal(root: root, defaults: defaults, cacheDirectory: root?.appendingPathComponent("Caches"))
        self.defaults = defaults
        supporter = Supporter(defaults: defaults, connectsToStore: connectsToStore)
        phoneSaysSupporter = defaults.bool(forKey: "phoneSaysSupporter")
        memoryLevel = local.memoryLevel
        followStore()
    }

    /// The rehearsal plays the store's scripts: hand them over whenever they change.
    private func followStore() {
        local.adopt(store.scripts)
        withObservationTracking {
            _ = store.scripts
        } onChange: { [weak self] in
            Task { @MainActor in self?.followStore() }
        }
    }

    // MARK: Rehearsing here

    /// Rehearses a script on this watch, and shows it.
    func rehearse(_ scriptID: UUID, mode: RehearsalMode, blocks: Range<Int>? = nil) {
        local.adopt(store.scripts)
        local.perform(.play(script: scriptID, mode: mode, blocks: blocks))
        if path.last != .player { path.append(.player) }
        requestAudio(for: scriptID)
    }

    /// The script being rehearsed on this watch (perhaps paused), if it's still here.
    var rehearsingHere: Script? {
        store.script(local.scriptID)
    }

    // MARK: Voices

    /// How far a script's voices have got.
    enum Voices: Equatable {
        /// Not asked for: the watch reads the lines itself.
        case none
        /// Asked for; the phone hasn't answered.
        case waiting
        /// Coming: how much is here, 0...1.
        case downloading(Double)
        case ready
    }

    func voices(for scriptID: UUID) -> Voices {
        guard let audio = store.audio[scriptID.uuidString] else { return .none }
        if audio.isComplete { return .ready }
        return audio.version == nil ? .waiting : .downloading(audio.fraction)
    }

    /// Why the phone can't send a script's voices, if it said so.
    func voicesProblem(for scriptID: UUID) -> String? {
        sending[scriptID]?.error
    }

    func downloadVoices(for scriptID: UUID) {
        store.wantAudio(scriptID)
        requestAudio(for: scriptID, again: true)
    }

    func removeVoices(for scriptID: UUID) {
        store.removeAudio(scriptID)
        sending[scriptID] = nil
        askedForAudio[scriptID] = nil
        local.removeAudio(for: scriptID)
        send(.cancelDownload(script: scriptID))
    }

    /// Asks the phone for the rest of a script's voices, if you wanted them. It's asked when
    /// there's a reason to (the script changed, the phone's back in reach, you're about to
    /// rehearse), but, unless `again`, not twice in a minute: it may well be making them.
    func requestAudio(for scriptID: UUID, again: Bool = false) {
        guard let audio = store.audio[scriptID.uuidString], again || !audio.isComplete else { return }
        guard again || Date.now.timeIntervalSince(askedForAudio[scriptID] ?? .distantPast) > 60 else { return }
        askedForAudio[scriptID] = .now
        send(.download(script: scriptID, version: audio.version, have: audio.received.sorted()))
    }

    /// Asks for every download that isn't finished.
    func requestUnfinishedAudio() {
        for script in store.scripts { requestAudio(for: script.id) }
    }

    /// The phone said how a download is going.
    func heard(_ status: WatchAudio.Status) {
        sending[status.script] = status
        guard status.error == nil else { return }
        audioBegan(status.script, version: status.version, count: status.count)
    }

    /// A bundle of a script's audio arrived.
    func received(audio bundle: Data, of scriptID: UUID, version: String, index: Int, count: Int) {
        guard store.audio[scriptID.uuidString] != nil, store.script(scriptID) != nil else { return }
        audioBegan(scriptID, version: version, count: count)
        guard local.addAudio(bundle, to: scriptID) else { return }
        store.audioArrived(scriptID, bundle: index)
    }

    private func audioBegan(_ scriptID: UUID, version: String, count: Int) {
        if store.audioBegan(scriptID, version: version, count: count) { local.removeAudio(for: scriptID) }
    }

    // MARK: The iPhone

    func send(_ command: RemoteCommand) {
        transmit?(command)
    }

    /// Rehearses a script on the phone, and shows its controls here.
    func play(_ scriptID: UUID, mode: RehearsalMode, blocks: Range<Int>? = nil) {
        local.rest()
        starting = scriptID
        send(.play(script: scriptID, mode: mode, blocks: blocks))
        if path.last != .remote { path.append(.remote) }
    }

    /// A rehearsal is under way on the phone, of a script that's also here.
    var nowRehearsing: Script? {
        guard isReachable, let remote, remote.isActive || remote.isYourLine else { return nil }
        return store.script(remote.scriptID)
    }

    // MARK: Your part

    func toggleMe(_ roleID: UUID, in scriptID: UUID) {
        guard var mine = store.script(scriptID)?.myCharacterIDs else { return }
        if mine.contains(roleID) { mine.remove(roleID) } else { mine.insert(roleID) }
        setMine(mine, in: scriptID)
    }

    func setMine(_ mine: Set<UUID>, in scriptID: UUID) {
        store.setMine(mine, in: scriptID)
        setCard(0, in: scriptID)
        send(.setMine(script: scriptID, characters: mine.sorted { $0.uuidString < $1.uuidString }))
    }

    #if targetEnvironment(simulator)
    /// Testing in the Simulator: `SIMCTL_CHILD_LL_OPEN=perform xcrun simctl launch …` goes
    /// straight to a screen of the first script (script, scenes, part, run, listen, perform,
    /// voices, remote), once the phone has had a moment to send it.
    func openForTesting() async {
        guard let want = ProcessInfo.processInfo.environment["LL_OPEN"] else { return }
        try? await Task.sleep(for: .seconds(6))
        guard let id = store.scripts.first?.id else { return }
        path = [.script(id)]
        switch want {
        case "scenes": path.append(.scenes(id))
        case "part": path.append(.part(id))
        case "run": path.append(.runLines(id, blocks: nil))
        case "listen": rehearse(id, mode: .listen)
        case "perform": rehearse(id, mode: .perform)
        case "voices": downloadVoices(for: id)
        case "remote": play(id, mode: .listen)
        default: break
        }
    }
    #endif

    // MARK: Where you left off

    /// The cue card each script was last on, so running lines carries on from there.
    func card(in scriptID: UUID) -> Int {
        (defaults.dictionary(forKey: "card")?[scriptID.uuidString] as? Int) ?? 0
    }

    func setCard(_ index: Int, in scriptID: UUID) {
        var all = defaults.dictionary(forKey: "card") ?? [:]
        all[scriptID.uuidString] = index
        defaults.set(all, forKey: "card")
    }
}

/// One go through a deck of cue cards: try each line, look, and say whether you had it.
struct CueRun: Equatable {
    let cards: [CueCard]
    private(set) var index: Int
    /// The current card's line is showing.
    private(set) var isRevealed = false
    /// Lines you didn't have, to go over again.
    private(set) var missed: [CueCard] = []

    init(cards: [CueCard], startingAt index: Int = 0) {
        self.cards = cards
        self.index = cards.indices.contains(index) ? index : 0
    }

    var current: CueCard? { cards.indices.contains(index) ? cards[index] : nil }
    var isFinished: Bool { index >= cards.count }
    var canGoBack: Bool { index > 0 }

    mutating func reveal() { isRevealed = true }

    /// On to the next card. `gotIt`: you said the line right.
    mutating func advance(gotIt: Bool) {
        guard let card = current else { return }
        missed.removeAll { $0 == card }
        if !gotIt { missed.append(card) }
        index += 1
        isRevealed = false
    }

    mutating func back() {
        guard canGoBack else { return }
        index -= 1
        isRevealed = false
    }
}
