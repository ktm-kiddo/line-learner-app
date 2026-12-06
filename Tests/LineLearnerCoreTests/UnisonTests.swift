import Foundation
import Testing
@testable import LineLearnerCore

/// Lines said together belong to the people saying them, never to a new character.
@Suite("Unison lines")
struct UnisonTests {
    @Test func groupCueSplitsIntoItsPeople() throws {
        let r = ScriptParser().parse("""
        THE VISIT

        SCENE 1

        MARY: Who's there?
        JOHN: Nobody. Go back to sleep.
        MARY: I heard the door.
        JOHN: It was the wind, I promise.
        MARY: The wind doesn't knock.
        JOHN: Then let's see who it is.
        MARY, JOHN AND SUE: Hello!
        JOHN: Well, that's that.
        """)
        let names = Set(r.characters.filter(\.isIndividual).map(\.name))
        // Sue only ever speaks with the others, and is still a character of her own.
        #expect(names == ["MARY", "JOHN", "SUE"])
        let group = try #require(r.characters.first { !$0.groupMemberIDs.isEmpty })
        #expect(group.groupMemberIDs.count == 3)
        let script = Script(title: "t", characters: r.characters, blocks: r.blocks)
        let line = try #require(r.blocks.first { $0.plainText == "Hello!" })
        let sue = try #require(r.characters.first { $0.name == "SUE" })
        #expect(script.isSpoken(by: [sue.id], block: line))
    }

    @Test func speakingTogetherReusesOrAddsAHiddenGroup() throws {
        let a = Role(name: "MARY"), b = Role(name: "JOHN"), c = Role(name: "SUE")
        var script = Script(title: "t", characters: [a, b, c])
        let alone = script.speaker(saying: [a.id])
        #expect(alone == a.id)
        let made = script.speaker(saying: [a.id, b.id, c.id])
        let trio = try #require(made)
        #expect(script.character(trio)?.name == "MARY, JOHN & SUE")
        #expect(script.character(trio)?.isIndividual == false)
        #expect(script.speakers(of: trio) == [a.id, b.id, c.id])
        // The same people again, in any order: the same group, not another one.
        let again = script.speaker(saying: [c.id, a.id, b.id])
        #expect(again == trio)
        #expect(script.characters.count == 4)
        // Adding to a group means its members plus the new person.
        let madePair = script.speaker(saying: [a.id, b.id])
        let pair = try #require(madePair)
        let grown = script.speaker(saying: [pair, c.id])
        #expect(grown == trio)
    }
}
