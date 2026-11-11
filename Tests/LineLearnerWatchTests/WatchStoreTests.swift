import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerWatch

private func play(_ title: String = "The Box") -> Script {
    let kid = Role(name: "KID", colorIndex: 0), parent = Role(name: "PARENT", colorIndex: 1)
    return Script(title: title, author: "A. Writer", characters: [kid, parent], blocks: [
        Block(kind: .sceneHeading, text: "INT. KITCHEN - NIGHT"),
        Block(kind: .direction, text: "The room is dimly lit."),
        Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
        Block(kind: .dialogue, characterID: parent.id, segments: [.parenthetical("without looking up"), .spoken("Just a second, sweetie. Let me finish this email.")]),
        Block(kind: .dialogue, text: "It's not about the email. It's about the box I found in the garage this morning.", characterID: kid.id),
        Block(kind: .dialogue, text: "Okay. What's in the box?", characterID: parent.id),
    ])
}

private func entry(_ script: Script, mine: [UUID] = []) -> WatchSync.Manifest.Entry {
    .init(id: script.id, digest: WatchSync.digest(WatchSync.payload(for: script)), mine: mine)
}

/// The watch's copy of the phone's library.
@Suite("Watch store") @MainActor
struct WatchStoreTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("ll-watchstore-\(UUID().uuidString)")

    @Test func scriptsArriveAndStay() throws {
        let store = WatchStore(root: root)
        #expect(store.scripts.isEmpty && !store.hasSynced)

        let a = play("The Box"), b = play("Another Play")
        store.apply(.init(scripts: [entry(a, mine: [a.characters[0].id]), entry(b)]))
        #expect(store.hasSynced)
        #expect(store.incoming == 2)
        #expect(store.missing == [a.id, b.id])
        #expect(store.have.isEmpty)

        // The file can land after the manifest that names it, or before.
        store.install(WatchSync.payload(for: b), digest: entry(b).digest)
        #expect(store.incoming == 1)
        store.install(WatchSync.payload(for: a), digest: entry(a).digest)
        // Who you play came with the manifest, before the script did.
        #expect(store.script(a.id)?.myCharacterIDs == [a.characters[0].id])
        store.apply(.init(scripts: [entry(a, mine: [a.characters[0].id]), entry(b)]))
        #expect(store.scripts.map(\.title) == ["The Box", "Another Play"])
        #expect(store.script(a.id)?.myCharacterIDs == [a.characters[0].id])
        #expect(store.have == [a.id.uuidString: entry(a).digest, b.id.uuidString: entry(b).digest])
        #expect(store.incoming == 0)
        #expect(store.missing.isEmpty)

        let reopened = WatchStore(root: root)
        #expect(reopened.scripts.map(\.title) == ["The Box", "Another Play"])
        #expect(reopened.script(a.id)?.myCharacterIDs == [a.characters[0].id])
        #expect(reopened.have == store.have)
        #expect(reopened.hasSynced)
    }

    @Test func aNewerCopyKeepsYourPartAndDeletedScriptsGo() throws {
        let store = WatchStore(root: root)
        var a = play()
        let b = play("Another Play")
        store.install(WatchSync.payload(for: a), digest: entry(a).digest)
        store.install(WatchSync.payload(for: b), digest: entry(b).digest)
        store.apply(.init(scripts: [entry(a, mine: [a.characters[1].id]), entry(b)]))

        a.title = "The Box, Revised"
        store.install(WatchSync.payload(for: a), digest: entry(a).digest)
        #expect(store.scripts.count == 2)
        #expect(store.script(a.id)?.title == "The Box, Revised")
        #expect(store.script(a.id)?.myCharacterIDs == [a.characters[1].id])
        #expect(store.have[a.id.uuidString] == entry(a).digest)

        // Edited on the phone: the copy here is out of date until the new one lands.
        var newer = a
        newer.title = "The Box, Final"
        store.apply(.init(scripts: [entry(newer), entry(b)]))
        #expect(store.missing == [a.id] && store.incoming == 0)

        store.apply(.init(scripts: [entry(a)]))
        #expect(store.missing.isEmpty)
        #expect(store.scripts.map(\.id) == [a.id])
        #expect(store.script(a.id)?.myCharacterIDs.isEmpty == true)
        #expect(store.have.keys.sorted() == [a.id.uuidString])
        #expect(WatchStore(root: root).scripts.map(\.id) == [a.id])

        #expect(store.install(Data("not a script".utf8), digest: "x") == nil)
    }

    @Test func choosingYourPartTellsThePhone() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = WatchModel(root: root, defaults: defaults)
        let script = play()
        model.store.install(WatchSync.payload(for: script), digest: "d")
        var sent: [RemoteCommand] = []
        model.transmit = { sent.append($0) }

        model.setCard(3, in: script.id)
        model.toggleMe(script.characters[0].id, in: script.id)
        #expect(model.store.script(script.id)?.myCharacterIDs == [script.characters[0].id])
        #expect(sent == [.setMine(script: script.id, characters: [script.characters[0].id])])
        // A different part is a different deck: start from its top.
        #expect(model.card(in: script.id) == 0)

        model.memoryLevel = .hidden
        #expect(WatchModel(root: root, defaults: defaults).memoryLevel == .hidden)

        model.isReachable = true
        model.play(script.id, mode: .listen)
        #expect(model.path == [.remote])
        #expect(model.starting == script.id)
        var state = RemoteState()
        state.scriptID = script.id
        state.isActive = true
        model.remote = state
        #expect(model.starting == nil)
        #expect(model.nowRehearsing?.id == script.id)
    }

    @Test func voicesComeInBundles() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = WatchModel(root: root, defaults: defaults)
        let script = play()
        model.store.install(WatchSync.payload(for: script), digest: "d")
        var sent: [RemoteCommand] = []
        model.transmit = { sent.append($0) }
        #expect(model.voices(for: script.id) == .none)
        // Nothing asked for: nothing to finish.
        model.requestUnfinishedAudio()
        #expect(sent.isEmpty)

        model.downloadVoices(for: script.id)
        #expect(model.voices(for: script.id) == .waiting)
        #expect(sent == [.download(script: script.id, version: nil, have: [])])
        // Not again so soon: the phone's at it.
        model.requestAudio(for: script.id)
        #expect(sent.count == 1)

        model.heard(.init(script: script.id, version: "v1", count: 2, sent: 0))
        #expect(model.voices(for: script.id) == .downloading(0))
        let entry = ClipIndex.Entry(speaker: script.characters[1].id.uuidString, text: "Okay. What's in the box?", direction: nil, clips: [.init(file: "a.m4a")])
        let bundle = WatchAudio.Bundle.pack([(WatchAudio.indexName, try JSONEncoder().encode([entry])), ("a.m4a", Data([1, 2, 3]))])
        model.received(audio: bundle, of: script.id, version: "v1", index: 1, count: 2)
        #expect(model.voices(for: script.id) == .downloading(0.5))
        #expect(model.local.hasAudio(script.id))
        // It survives the app closing, and asks for only what's missing.
        let reopened = WatchModel(root: root, defaults: defaults)
        var asked: [RemoteCommand] = []
        reopened.transmit = { asked.append($0) }
        reopened.requestUnfinishedAudio()
        #expect(asked == [.download(script: script.id, version: "v1", have: [1])])

        model.received(audio: bundle, of: script.id, version: "v1", index: 0, count: 2)
        #expect(model.voices(for: script.id) == .ready)

        // The words changed on the phone: new audio, and the old goes.
        model.heard(.init(script: script.id, version: "v2", count: 1, sent: 0))
        #expect(model.voices(for: script.id) == .downloading(0))
        #expect(!model.local.hasAudio(script.id))

        model.heard(.init(script: script.id, version: "v2", count: 1, sent: 0, error: "No voices."))
        #expect(model.voicesProblem(for: script.id) == "No voices.")
        model.removeVoices(for: script.id)
        #expect(model.voices(for: script.id) == .none)
        #expect(sent.last == .cancelDownload(script: script.id))
        // Voices that weren't asked for are turned away.
        model.received(audio: bundle, of: script.id, version: "v2", index: 0, count: 1)
        #expect(!model.local.hasAudio(script.id))
    }

    @Test func rehearsingOnTheWatch() throws {
        let model = WatchModel(root: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        model.local.isMuted = true
        model.local.usesMicrophone = false
        var script = play()
        script.myCharacterIDs = [script.characters[0].id]
        model.store.install(WatchSync.payload(for: script), digest: "d")
        model.store.setMine(Set(script.myCharacterIDs), in: script.id)
        model.path = [.script(script.id)]

        model.rehearse(script.id, mode: .listen)
        #expect(model.path == [.script(script.id), .player])
        #expect(model.rehearsingHere?.id == script.id)
        #expect(model.local.state.scriptID == script.id)
        #expect(model.local.state.mode == .listen)
        #expect(model.local.state.total > 0)
        model.local.rest()
        #expect(!model.local.state.isActive)
        model.local.stop()
    }

    @Test func runningLines() {
        let script = play()
        let cards = CueDeck.cards(for: script, mine: [script.characters[0].id])
        var run = CueRun(cards: cards, startingAt: 7)
        #expect(run.index == 0 && !run.canGoBack)
        run.reveal()
        run.advance(gotIt: false)
        #expect(!run.isRevealed && run.index == 1)
        run.back()
        run.advance(gotIt: true)
        #expect(run.missed.isEmpty)
        run.advance(gotIt: false)
        #expect(run.isFinished && run.current == nil)
        #expect(run.missed == [cards[1]])
    }
}
