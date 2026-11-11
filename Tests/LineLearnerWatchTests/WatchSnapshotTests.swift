import AppKit
import SwiftUI
import Testing
import LineLearnerCore
@testable import LineLearnerWatch

/// `LL_SNAPSHOT=<folder> ./scripts/test.sh --filter WatchSnapshot`: renders the watch's cue card
/// and remote at watch width, off-screen, to check the layout. (Lists and navigation bars are
/// the system's, and only draw on a watch.)
@Suite("WatchSnapshots", .enabled(if: ProcessInfo.processInfo.environment["LL_SNAPSHOT"] != nil)) @MainActor
struct WatchSnapshotTests {
    private let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LL_SNAPSHOT"] ?? "/dev/null")

    private func script() -> Script {
        let kid = Role(name: "KID", colorIndex: 0), parent = Role(name: "PARENT", colorIndex: 1)
        var script = Script(title: "The Box", author: "A. Writer", characters: [kid, parent], blocks: [
            Block(kind: .sceneHeading, text: "INT. KITCHEN - NIGHT"),
            Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
            Block(kind: .dialogue, characterID: parent.id, segments: [.parenthetical("without looking up"), .spoken("Just a second, sweetie. Let me finish this email.")]),
            Block(kind: .dialogue, text: "It's not about the email. It's about the box I found in the garage this morning.", characterID: kid.id),
        ])
        script.myCharacterIDs = [kid.id]
        return script
    }

    private func save(_ view: some View, as name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let face = view
            .padding(8)
            .frame(width: 198)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: face)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("watch-\(name).png"))
    }

    @Test func cueCards() throws {
        let script = script()
        let card = try #require(CueDeck.cards(for: script, mine: script.myCharacterIDs).last)
        for level in MemoryLevel.allCases {
            try save(CueCardFace(script: script, card: card, isRevealed: false, level: level), as: "card-\(level.label)")
        }
        try save(CueCardFace(script: script, card: card, isRevealed: true, level: .hidden), as: "card-revealed")
    }

    @Test func remote() throws {
        let script = script()
        var state = RemoteState()
        state.scriptID = script.id
        state.blockID = script.blocks[2].id
        state.phase = .speaking
        state.isActive = true
        state.done = 2
        state.total = 4
        var face = RemoteFace(script: script, remote: state, send: { _ in })
        try save(VStack(spacing: 12) { face.page; face.controls }, as: "remote-listen")

        state.mode = .perform
        state.blockID = script.blocks[3].id
        state.phase = .listening
        state.reached = 7
        state.hintRange = 7..<10
        state.memory = .firstLetters
        face = RemoteFace(script: script, remote: state, send: { _ in })
        try save(VStack(spacing: 12) { face.page; face.controls }, as: "remote-your-line")
        try save(NowRehearsingRow(script: script, remote: state, place: "on iPhone"), as: "now-rehearsing")
        try save(ScriptRow(script: script), as: "script-row")
        try save(EmptyLibrary(hasSynced: false, incoming: 0), as: "empty")
        // On this watch: a level meter as it listens.
        face = RemoteFace(script: script, remote: state, level: 0.6, send: { _ in })
        try save(VStack(spacing: 12) { face.page; face.controls }, as: "player-your-line")
    }

    @Test func locked() throws {
        try save(LockedFace(price: "$4.99").page, as: "locked")
    }

}
