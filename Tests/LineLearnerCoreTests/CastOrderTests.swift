import Foundation
import Testing
@testable import LineLearnerCore

/// Counting lines and finding blocks in one pass, as the cast list and the rehearsal plan do.
@Suite("Cast order")
struct CastOrderTests {
    private let script: Script = {
        let r = ScriptParser().parse("""
        THE VISIT

        SCENE 1

        MARY: Who's there?
        JOHN: Nobody. Go back to sleep.
        SUE: Is someone at the door?
        JOHN: It was the wind, I promise.
        JOHN: Go back to sleep.
        SUE: The wind doesn't knock.
        MARY, JOHN AND SUE: Hello!
        """)
        return Script(title: "t", characters: r.characters, blocks: r.blocks)
    }()

    @Test func lineCountsMatchCountingOneByOne() {
        let counts = script.lineCounts()
        for role in script.characters {
            #expect((counts[role.id] ?? 0) == script.lineCount(for: role.id))
        }
    }

    @Test func castIsIndividualsMostLinesFirst() {
        let names = script.castByLines().map(\.name)
        // John 3, Sue 2, Mary 1; the group cue isn't in the cast.
        #expect(names == ["JOHN", "SUE", "MARY"])
    }

    @Test func blockIndicesMatchSearching() {
        let order = script.blockIndices()
        #expect(order.count == script.blocks.count)
        for block in script.blocks {
            #expect(order[block.id] == script.index(ofBlock: block.id))
        }
    }
}
