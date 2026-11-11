import Foundation
import Testing
@testable import LineLearnerCore

private func play() -> (script: Script, kid: Role, parent: Role) {
    let kid = Role(name: "KID", colorIndex: 0), parent = Role(name: "PARENT", colorIndex: 1)
    var script = Script(title: "The Box", author: "A. Writer", characters: [kid, parent], blocks: [
        Block(kind: .direction, text: "A kitchen, late."),
        Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
        Block(kind: .dialogue, text: "Just a second, sweetie.", characterID: parent.id),
        Block(kind: .direction, text: "Pause."),
        Block(kind: .dialogue, text: "It's about the box.", characterID: kid.id),
        Block(kind: .sceneHeading, text: "SCENE 2"),
        Block(kind: .dialogue, text: "What's in the box?", characterID: parent.id),
        Block(kind: .dialogue, text: "Letters.", characterID: kid.id),
    ], sourceText: "KID: Mom?\nPARENT: Just a second, sweetie.")
    script.myCharacterIDs = [kid.id]
    return (script, kid, parent)
}

/// What the iPhone and the Apple Watch say to each other.
@Suite("Watch sync")
struct WatchSyncTests {
    @Test func payloadCarriesTheWordsOnly() throws {
        let (script, _, _) = play()
        let received = try WatchSync.script(from: WatchSync.payload(for: script))
        #expect(received.id == script.id)
        #expect(received.title == "The Box")
        #expect(received.blocks == script.blocks)
        #expect(received.characters == script.characters)
        #expect(received.sourceText.isEmpty)
        #expect(received.myCharacterIDs.isEmpty)
    }

    @Test func digestChangesWithTheWordsNotTheCasting() {
        var (script, _, parent) = play()
        let digest = WatchSync.digest(WatchSync.payload(for: script))
        #expect(digest == WatchSync.digest(WatchSync.payload(for: script)))
        script.myCharacterIDs = [parent.id]
        #expect(digest == WatchSync.digest(WatchSync.payload(for: script)))
        script.blocks[1] = Block(id: script.blocks[1].id, kind: .dialogue, characterID: script.blocks[1].characterID, segments: [.spoken("Mum?")])
        #expect(digest != WatchSync.digest(WatchSync.payload(for: script)))
    }

    @Test func manifestSaysWhatTheWatchNeeds() {
        let a = UUID(), b = UUID(), c = UUID()
        let manifest = WatchSync.Manifest(scripts: [
            .init(id: a, digest: "1", mine: []), .init(id: b, digest: "2", mine: []), .init(id: c, digest: "3", mine: []),
        ])
        #expect(manifest.missing(from: [:]) == [a, b, c])
        #expect(manifest.missing(from: [a.uuidString: "1", b.uuidString: "old", UUID().uuidString: "9"]) == [b, c])
        let again = WatchSync.decode(WatchSync.Manifest.self, from: WatchSync.encode(manifest))
        #expect(again == manifest)
    }

    @Test func aScriptInPieces() throws {
        var (script, kid, _) = play()
        for i in 0..<400 { script.blocks.append(Block(kind: .dialogue, text: "Line \(i), which nobody has ever said before \(UUID()).", characterID: kid.id)) }
        let payload = WatchSync.payload(for: script)
        let parts = WatchSync.Parts.split(payload, size: 4_000)
        #expect(parts.count > 2)
        #expect(parts.allSatisfy { $0.count <= 4_000 })
        #expect(WatchSync.Parts.join(parts) == payload)
        #expect(WatchSync.Parts.join(Array(parts.dropLast())) == nil)
        #expect(WatchSync.Parts.join([]) == nil)
        #expect(WatchSync.Parts.split(payload).count == 1)
    }

    @Test func commandsAndStateSurviveTheTrip() {
        let commands: [RemoteCommand] = [
            .state, .play(script: UUID(), mode: .perform, blocks: 3..<9), .play(script: UUID(), mode: .listen, blocks: nil),
            .playPause, .next, .previous, .setMode(.perform), .hint, .done, .skip, .setMine(script: UUID(), characters: [UUID()]),
        ]
        for command in commands {
            #expect(WatchSync.decode(RemoteCommand.self, from: WatchSync.encode(command)) == command)
        }
        #expect(commands.filter(\.isLasting).count == 1)

        var state = RemoteState()
        state.scriptID = UUID()
        state.phase = .listening
        state.reached = 3
        state.hintRange = 3..<6
        state.memory = .blurred
        #expect(WatchSync.decode(RemoteState.self, from: WatchSync.encode(state)) == state)
        #expect(state.isYourLine)
        #expect(WatchSync.decode(RemoteState.self, from: nil) == nil)
        #expect(WatchSync.decode(RemoteState.self, from: Data("junk".utf8)) == nil)
    }
}

@Suite("Cue cards")
struct CueCardTests {
    @Test func eachLineHasWhatComesBeforeIt() {
        let (script, kid, _) = play()
        let cards = CueDeck.cards(for: script, mine: [kid.id])
        #expect(cards.map(\.lineID) == [script.blocks[1].id, script.blocks[4].id, script.blocks[7].id])
        // The first line of the play follows the opening direction; "Pause." is never a cue.
        #expect(cards.map(\.cueID) == [script.blocks[0].id, script.blocks[2].id, script.blocks[6].id])
        #expect(cards.map(\.scene) == ["Opening", "Opening", "SCENE 2"])
    }

    @Test func aSceneOnItsOwnAndSpeakingFirst() {
        let (script, kid, parent) = play()
        let second = script.scenes[1].range
        #expect(CueDeck.cards(for: script, mine: [kid.id], in: second).map(\.lineID) == [script.blocks[7].id])
        // Nothing is said before the first line of scene 2: the cue doesn't reach back a scene.
        let opening = CueDeck.cards(for: script, mine: [parent.id], in: second)
        #expect(opening.map(\.lineID) == [script.blocks[6].id])
        #expect(opening[0].cueID == nil)
        #expect(CueDeck.cards(for: script, mine: []).isEmpty)
    }
}

/// A script's voices on their way to the watch.
@Suite("Watch audio")
struct WatchAudioTests {
    @Test func everyLineOnceInScriptOrder() {
        var (script, kid, parent) = play()
        script.blocks.append(Block(kind: .dialogue, text: "Mom?", characterID: kid.id))
        let lines = WatchAudio.lines(for: script)
        // Yours too (Listen reads them), directions and headings, and a repeated line just once.
        #expect(lines.contains { $0.speaker == .character(kid.id) && $0.text == "Mom?" })
        #expect(lines.contains { $0.speaker == .character(parent.id) && $0.text == "Just a second, sweetie." })
        #expect(lines.contains { $0.speaker == .narrator && $0.text.contains("kitchen") })
        #expect(lines.count { $0.text == "Mom?" } == 1)
        #expect(lines.first { $0.speaker != .narrator }?.text == "Mom?")
    }

    @Test func bundlesCoverEveryLineOnce() {
        let lines = (0..<10).map { WatchAudio.Line(speaker: .narrator, text: String(repeating: "a", count: 40 * ($0 + 1))) }
        let bundles = WatchAudio.bundles(of: lines, size: 300)
        #expect(bundles.first?.lowerBound == 0 && bundles.last?.upperBound == lines.count)
        #expect(zip(bundles, bundles.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(bundles.count > 1 && bundles.allSatisfy { !$0.isEmpty })
        #expect(WatchAudio.bundles(of: []).isEmpty)
    }

    @Test func bundlesPackAndUnpack() throws {
        let files = [(name: "clips.json", data: Data("[]".utf8)), (name: "é.m4a", data: Data((0..<70_000).map { UInt8($0 % 251) })), (name: "empty", data: Data())]
        let packed = WatchAudio.Bundle.pack(files)
        let unpacked = try #require(WatchAudio.Bundle.unpack(packed))
        #expect(unpacked.map(\.name) == files.map(\.name))
        #expect(unpacked.map(\.data) == files.map(\.data))
        // Cut short: not a bundle.
        #expect(WatchAudio.Bundle.unpack(packed.prefix(packed.count - 1)) == nil)
        #expect(WatchAudio.Bundle.unpack(Data())?.isEmpty == true)
    }
}
