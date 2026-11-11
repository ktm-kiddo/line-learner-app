import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

/// The phone's side of the Apple Watch app: what it tells the watch, and what it does when asked.
@Suite("Watch remote") @MainActor
struct WatchRemoteTests {
    private func model() async throws -> (PhoneModel, Script) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ll-watch-\(UUID().uuidString)")
        let model = PhoneModel(root: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let kid = Role(name: "KID", colorIndex: 0), parent = Role(name: "PARENT", colorIndex: 1)
        let script = Script(title: "The Box", characters: [kid, parent], blocks: [
            Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
            Block(kind: .dialogue, text: "Just a second, sweetie.", characterID: parent.id),
        ])
        let file = root.appendingPathComponent("the-box.linelearner")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Library.encoder.encode(script).write(to: file)
        _ = try await model.library.importFile(file)
        return (model, try #require(model.library.script(script.id)))
    }

    @Test func choosingAPartFromTheWatch() async throws {
        let (model, script) = try await model()
        #expect(model.perform(.play(script: script.id, mode: .perform, blocks: nil)) == "Choose the character you're playing first.")
        #expect(model.perform(.setMine(script: script.id, characters: [script.characters[0].id])) == nil)
        #expect(model.library.script(script.id)?.myCharacterIDs == [script.characters[0].id])
    }

    @Test func aScriptThatHasGone() async throws {
        let (model, _) = try await model()
        #expect(model.perform(.play(script: UUID(), mode: .listen, blocks: nil)) != nil)
        #expect(model.perform(.playPause) == "Open a script first.")
        #expect(model.remoteState.scriptID == nil)
        #expect(!model.remoteState.isActive)
    }

    @Test func manifestFollowsTheLibrary() async throws {
        let (model, script) = try await model()
        let link = WatchLink(model: model)
        let first = link.manifest(of: model.library.scripts)
        #expect(first.scripts.map(\.id) == [script.id])
        #expect(first.scripts[0].digest == WatchSync.digest(WatchSync.payload(for: script)))
        #expect(first.scripts[0].mine.isEmpty)

        // Choosing a part changes who's "mine", not the digest: the script isn't sent again.
        model.perform(.setMine(script: script.id, characters: [script.characters[1].id]))
        let second = link.manifest(of: model.library.scripts)
        #expect(second.scripts[0].digest == first.scripts[0].digest)
        #expect(second.scripts[0].mine == [script.characters[1].id])
    }
}
