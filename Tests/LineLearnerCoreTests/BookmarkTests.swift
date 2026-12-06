import Foundation
import Testing
@testable import LineLearnerCore

@Suite struct BookmarkTests {
    private func play() -> Script {
        let kid = Role(name: "KID"), parent = Role(name: "PARENT")
        return Script(title: "The Box", characters: [kid, parent], blocks: [
            Block(kind: .sceneHeading, text: "ACT ONE"),
            Block(kind: .dialogue, text: "I didn't touch it, I promise you I never did.", characterID: kid.id),
            Block(kind: .direction, text: "A long silence."),
            Block(kind: .sceneHeading, text: "ACT TWO"),
            Block(kind: .dialogue, text: "Open it.", characterID: parent.id),
            Block(kind: .dialogue, text: "No.", characterID: kid.id),
        ])
    }

    @Test func listedInScriptOrderWhateverOrderTheyWereAdded() {
        var script = play()
        script.addBookmark(onBlock: script.blocks[4].id, name: "The order")
        script.addBookmark(onBlock: script.blocks[1].id, name: "  The lie ")
        #expect(script.orderedBookmarks.map { $0.bookmark.name } == ["The lie", "The order"])
        #expect(script.orderedBookmarks.map { $0.index } == [1, 4])
    }

    @Test func unnamedBookmarksAreNamedAfterTheirLine() {
        var script = play()
        let line = script.addBookmark(onBlock: script.blocks[1].id)
        let short = script.addBookmark(onBlock: script.blocks[4].id)
        let heading = script.addBookmark(onBlock: script.blocks[3].id)
        let direction = script.addBookmark(onBlock: script.blocks[2].id)
        #expect(line?.name == "Kid: I didn't touch it, I promise…")
        #expect(short?.name == "Parent: Open it.")
        #expect(heading?.name == "Act Two")
        #expect(direction?.name == "A long silence.")
    }

    @Test func oneBookmarkPerLine() {
        var script = play()
        let first = script.addBookmark(onBlock: script.blocks[1].id, name: "Here")
        let second = script.addBookmark(onBlock: script.blocks[1].id, name: "There")
        #expect(script.bookmarks.count == 1)
        #expect(first?.id == second?.id)
        #expect(script.bookmark(onBlock: script.blocks[1].id)?.name == "There")
        let nowhere = script.addBookmark(onBlock: UUID())
        #expect(nowhere == nil)
    }

    @Test func renameAndRemove() throws {
        var script = play()
        let added = script.addBookmark(onBlock: script.blocks[5].id, name: "No")
        let mark = try #require(added)
        script.renameBookmark(mark.id, to: " Refusal ")
        #expect(script.bookmarks.first?.name == "Refusal")
        script.renameBookmark(mark.id, to: "   ")
        #expect(script.bookmarks.first?.name == "Refusal")
        script.removeBookmark(mark.id)
        #expect(script.bookmarks.isEmpty)
    }

    @Test func aDeletedLinesBookmarkIsHiddenAndComesBackWithTheLine() {
        var script = play()
        script.addBookmark(onBlock: script.blocks[2].id, name: "Silence")
        let removed = script.blocks.remove(at: 2)
        #expect(script.orderedBookmarks.isEmpty)
        script.blocks.insert(removed, at: 2)
        #expect(script.orderedBookmarks.map { $0.index } == [2])
    }

    @Test func rehearsedToTheEndOfItsScene() throws {
        var script = play()
        script.addBookmark(onBlock: script.blocks[1].id)
        script.addBookmark(onBlock: script.blocks[5].id)
        let marks = script.orderedBookmarks
        #expect(script.range(of: marks[0]) == 1..<3)
        #expect(script.range(of: marks[1]) == 5..<6)
    }

    @Test func aDuplicatesBookmarksFollowItsNewLines() {
        var script = play()
        script.addBookmark(onBlock: script.blocks[4].id, name: "The order")
        let before = script.blocks.map { $0.id }
        script.renewBlockIDs()
        #expect(Set(before).isDisjoint(with: script.blocks.map { $0.id }))
        #expect(script.orderedBookmarks.map { $0.index } == [4])
        #expect(script.orderedBookmarks.first?.bookmark.name == "The order")
    }

    @Test func savedAndReadBackAndOlderFilesStillOpen() throws {
        var script = play()
        script.addBookmark(onBlock: script.blocks[4].id, name: "The order")
        let data = try JSONEncoder().encode(script)
        #expect(try JSONDecoder().decode(Script.self, from: data).bookmarks == script.bookmarks)

        // A file saved before bookmarks existed.
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["bookmarks"] = nil
        let decoded = try JSONDecoder().decode(Script.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(decoded.bookmarks.isEmpty)
        #expect(decoded.blocks.count == 6)
    }
}
