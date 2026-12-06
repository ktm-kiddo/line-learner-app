import Testing
@testable import LineLearnerCore

@Suite("Page markers")
struct PageMarkerTests {
    private static func pages(_ text: String) -> [String: String] {
        let r = ScriptParser().parse(text)
        return Dictionary(uniqueKeysWithValues: r.blocks.compactMap { b in b.page.map { (b.plainText, $0) } })
    }

    @Test func markerLines() {
        var last: Int?
        #expect(PageMarker.label("=== Page 12 ===", after: &last) == "12" && last == 12)
        #expect(PageMarker.label("===", after: &last) == "13")
        #expect(PageMarker.label("=== p. 4a ===", after: &last) == "4a")
        #expect(PageMarker.label("=== Page iv ===", after: &last) == "iv")
        #expect(PageMarker.label("== Page 3 ==", after: &last) == nil)
        #expect(PageMarker.label("KID: === Page 3 ===", after: &last) == nil)
    }

    @Test func eachPageMarksTheBlockItStarts() {
        let text = """
        === Page 1 ===

        KID: Mom?

        MOM: Yes?

        === Page 2 ===

        KID: Bye.

        MOM: Bye.
        """
        let r = ScriptParser().parse(text)
        #expect(r.blocks.map(\.plainText) == ["Mom?", "Yes?", "Bye.", "Bye."])
        #expect(r.blocks.map(\.page) == ["1", nil, "2", nil])
    }

    @Test func markersNeverChangeHowTheTextReads() {
        let plain = """
        KID: I was walking home and then
        I saw it.

        MOM: Saw what?

        [She turns.]
        """
        let marked = """
        KID: I was walking home and then
        I saw it.

        === Page 7 ===

        MOM: Saw what?

        [She turns.]
        """
        let a = ScriptParser().parse(plain), b = ScriptParser().parse(marked)
        #expect(a.blocks.map(\.plainText) == b.blocks.map(\.plainText))
        #expect(b.blocks.map(\.page) == [nil, "7", nil])
    }

    @Test func aPageTurningMidSpeechMarksTheNextBlock() {
        let plain = ScriptParser().parse("KID: I was walking home and then\nI saw it.\n\nMOM: Saw what?")
        let r = ScriptParser().parse("KID: I was walking home and then\n=== Page 7 ===\nI saw it.\n\nMOM: Saw what?")
        #expect(r.blocks.map(\.plainText) == plain.blocks.map(\.plainText), "\(plain.blocks.map(\.plainText))")
        #expect(r.blocks.first?.page == nil && r.blocks.last?.page == "7")
    }

    @Test func theFormattingPromptExampleCarriesPages() {
        let p = Self.pages(FormattingPrompt.example)
        #expect(p["ACT ONE"] == "1" && p["SCENE 2: Over the Fence"] == "2")
    }

    @Test func fountainExportRoundTripsPages() {
        let r = ScriptParser().parse("=== Page 3 ===\n\nKID: Mom?\n\nMOM: Yes?\n\n=== Page 4 ===\n\nKID: Bye.")
        let script = Script(title: "T", characters: r.characters, blocks: r.blocks)
        let again = ScriptParser().parse(FountainWriter.write(script))
        #expect(again.blocks.map(\.page) == ["3", nil, "4"])
    }

    @Test func printedNumbersWinOverPDFOrder() {
        // A cover and a cast list, then the play numbered from 1 in a running head or at the foot.
        let pages = [
            "JOKING APART\nby Alan Ayckbourn",
            "CHARACTERS\nRichard\nAnthea",
            "ACT I\nRICHARD Hello.\n1",
            "2 Joking Apart\nANTHEA Hi.",
            "ANTHEA Again.\n3",
            "4 Joking Apart\nRICHARD Bye.",
        ]
        #expect(PageMarker.labels(forPages: pages) == [nil, nil, "1", "2", "3", "4"])
        let joined = PageMarker.join(pages)
        #expect(joined.hasPrefix("JOKING APART"))
        #expect(joined.contains("=== Page 1 ===\n\nACT I"))
    }

    @Test func unnumberedPagesCountFromOne() {
        #expect(PageMarker.labels(forPages: ["KID: Mom?", "MOM: Yes?", "KID: Bye."]) == ["1", "2", "3"])
        // One stray number in a speech isn't a numbering scheme.
        #expect(PageMarker.labels(forPages: ["KID: Mom?", "MOM: Yes?\n42", "KID: Bye."]) == ["1", "2", "3"])
    }
}
