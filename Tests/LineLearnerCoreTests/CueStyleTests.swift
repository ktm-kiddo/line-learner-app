import Foundation
import Testing
@testable import LineLearnerCore

/// Cue styles of printed and scanned editions, which carry no colon or capitals to mark a speaker.
@Suite("Parser: cue styles")
struct CueStyleTests {
    private func rows(_ r: ParseResult) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: r.characters.map { ($0.id, $0.name) })
        return r.blocks.map { b in
            switch b.kind {
            case .dialogue: "\(names[b.characterID!] ?? "?"): \(b.plainText)"
            case .sceneHeading: "H: \(b.plainText)"
            default: "S: \(b.plainText)"
            }
        }
    }

    /// An acting edition as a scanner reads it: "Name speech", directions as bare paragraphs,
    /// hard-wrapped lines, and a running head where the page turns.
    let actingEdition = """
    ACT I
    SCENE 1
    Richard, a man in his late twenties, enters from the far end of the tennis court
    He has on suitable bonfire gear. He carries a battery lantern
    Anthea (off from the house) Are we all ready?
    Richard Have you brought the matches?
    Anthea (off) Coming.
    Anthea appears, a year or two younger than Richard: cheerful, disarmingly
    frank, attractive but not beautiful
    God, this place is treacherous in the dark. (Extending her hand to someone
    behind her) Do be careful, Mrs Emerson. Can you see?
    Richard (bounding forward with his larger lantern) Here, let me ..
    It can now be seen that Anthea is leading the Emersons: Louise, a pale, rather
    tense woman of twenty-four and Hugh, her husband a young clergyman
    Louise That's fine, thank you. I can manage.
    Hugh (in the dark) Ahhh... Richard All right back there?
    Hugh Yes, thank you, Mr Clarke.
    Anthea No. Mrs Emerson doesn't like the bangs, darling.
    Richard We haven't got many bangs. She wouldn't let me buy many bangs.
    Bangs are the best bit.
    Richard I beg your pardon?
    Hugh I'm Hugh.
    Richard You're what? Oh Hugh, I see. Hallo. Right. I'll set things going.
    Where's Brian with the matches?
    Anthea (laughing) This is Richard's partner and his wife. Sven and Olive Hol-
    menson. Sven is terribly solemn, a sweet person but never, ever wrong.
    Louise Yes, two days. Literally.


    2 Joking Apart
    During the following, Hugh sidles away from them and down the side of the tennis
    court to check on his offspring
    Anthea You got everything straight yet?
    Louise No, I'm afraid not. It's a terrible mess, I'm glad to be able to shut


    Act I Scene 1 3
    the door on it for ten minutes.
    Louise (covering her ears and shutting her eyes) Oh.
    There is the blaze of a firework
    Anthea Whee! Isn't that pretty?
    Richard goes
    Hugh She doesn't like the bangs.
    """

    @Test func actingEditionCues() {
        let r = ScriptParser().parse(actingEdition)
        #expect(r.format == .stagePlay)
        #expect(r.characters.map(\.name) == ["Anthea", "Richard", "Louise", "Hugh"])
        #expect(rows(r) == [
            "H: ACT I",
            "H: SCENE 1",
            "S: Richard, a man in his late twenties, enters from the far end of the tennis court He has on suitable bonfire gear. He carries a battery lantern",
            "Anthea: (off from the house) Are we all ready?",
            "Richard: Have you brought the matches?",
            "Anthea: (off) Coming.",
            "S: Anthea appears, a year or two younger than Richard: cheerful, disarmingly frank, attractive but not beautiful",
            // Her speech carries on after her entrance, and the direction split across two lines is one.
            "Anthea: God, this place is treacherous in the dark. (Extending her hand to someone behind her) Do be careful, Mrs Emerson. Can you see?",
            "Richard: (bounding forward with his larger lantern) Here, let me ..",
            "S: It can now be seen that Anthea is leading the Emersons: Louise, a pale, rather tense woman of twenty-four and Hugh, her husband a young clergyman",
            "Louise: That's fine, thank you. I can manage.",
            // Two speeches the scan ran together.
            "Hugh: (in the dark) Ahhh...",
            "Richard: All right back there?",
            "Hugh: Yes, thank you, Mr Clarke.",
            "Anthea: No. Mrs Emerson doesn't like the bangs, darling.",
            "Richard: We haven't got many bangs. She wouldn't let me buy many bangs. Bangs are the best bit.",
            "Richard: I beg your pardon?",
            "Hugh: I'm Hugh.",
            "Richard: You're what? Oh Hugh, I see. Hallo. Right. I'll set things going. Where's Brian with the matches?",
            "Anthea: (laughing) This is Richard's partner and his wife. Sven and Olive Holmenson. Sven is terribly solemn, a sweet person but never, ever wrong.",
            "Louise: Yes, two days. Literally.",
            "S: During the following, Hugh sidles away from them and down the side of the tennis court to check on his offspring",
            "Anthea: You got everything straight yet?",
            // The page turned mid-sentence.
            "Louise: No, I'm afraid not. It's a terrible mess, I'm glad to be able to shut the door on it for ten minutes.",
            "Louise: (covering her ears and shutting her eyes) Oh.",
            "S: There is the blaze of a firework",
            "Anthea: Whee! Isn't that pretty?",
            "S: Richard goes",
            "Hugh: She doesn't like the bangs.",
        ])
        // Only the speech split off a run-together line is left for review.
        #expect(r.blocks.filter { $0.confidence < ScriptParser.reviewThreshold }.map(\.spokenText) == ["All right back there?"])
    }

    @Test func misreadNameIsTheNearestSpeaker() {
        let r = ScriptParser().parse(actingEdition + "\nAnthes (off) Brian's bringing them.")
        #expect(r.characters.count == 4)
        #expect(rows(r).last == "Anthea: (off) Brian's bringing them.")
    }

    @Test func capitalNamesWithoutPunctuation() {
        let r = ScriptParser().parse("""
        RICHARD    Have you brought the matches?
        ANTHEA    Brian's bringing them.
        RICHARD    Where is he?
        ANTHEA    (calling) Brian!
        """)
        #expect(rows(r) == [
            "RICHARD: Have you brought the matches?",
            "ANTHEA: Brian's bringing them.",
            "RICHARD: Where is he?",
            "ANTHEA: (calling) Brian!",
        ])
    }

    @Test func ordinarySentencesAreNotBareCues() {
        // Lines that open with a capitalised word and then another aren't speakers.
        let r = ScriptParser().parse("""
        TOM: Oh I see. Oh Lord. Oh God.
        Well I never.
        Well Tom never did.
        Well Really.
        ANN: Poor Tom. Poor Ann.
        Poor Everyone.
        TOM: Quite.
        ANN: Yes.
        """)
        #expect(r.characters.map(\.name) == ["TOM", "ANN"])
    }

    @Test func dashCues() {
        let r = ScriptParser().parse("""
        RICHARD — Have you brought the matches?
        ANTHEA - Brian's bringing them.
        RICHARD — Where is he?
        ANTHEA - (calling) Brian!
        """)
        #expect(r.format == .stagePlay)
        #expect(rows(r) == [
            "RICHARD: Have you brought the matches?",
            "ANTHEA: Brian's bringing them.",
            "RICHARD: Where is he?",
            "ANTHEA: (calling) Brian!",
        ])
    }

    @Test func namesInOrdinaryCapitalsBeforeADot() {
        let r = ScriptParser().parse("""
        Richard. Have you brought the matches?
        Anthea. Brian's bringing them.
        Richard. Where is he?
        Anthea. (calling) Brian!
        Richard. Late. He is always late.
        Anthea. Yes. He is.
        """)
        #expect(r.format == .stagePlay)
        #expect(rows(r) == [
            "Richard: Have you brought the matches?",
            "Anthea: Brian's bringing them.",
            "Richard: Where is he?",
            "Anthea: (calling) Brian!",
            "Richard: Late. He is always late.",
            "Anthea: Yes. He is.",
        ])
    }

    @Test func namesInOrdinaryCapitalsOnTheirOwnLine() {
        let r = ScriptParser().parse("""
        Richard
        Have you brought the matches?

        Anthea
        Brian's bringing them.

        Richard
        Where is he?

        Anthea
        (calling) Brian!

        Richard
        Late. He is always late.

        Anthea
        Yes. He is.
        """)
        #expect(r.format == .stagePlay)
        #expect(rows(r) == [
            "Richard: Have you brought the matches?",
            "Anthea: Brian's bringing them.",
            "Richard: Where is he?",
            "Anthea: (calling) Brian!",
            "Richard: Late. He is always late.",
            "Anthea: Yes. He is.",
        ])
    }

    @Test func runningHeadsAreDropped() {
        let lines = ScriptParser.normalize("""
        SCENE 1
        TOM: Hello.

        2 Joking Apart
        ANN: Hello yourself.

        Joking Apart 3
        TOM: Fine.

        SCENE 2
        ANN: Room 12
        TOM: 3 Blind Mice
        """)
        #expect(lines.filter { !$0.isEmpty } == ["SCENE 1", "TOM: Hello.", "ANN: Hello yourself.", "TOM: Fine.", "SCENE 2", "ANN: Room 12", "TOM: 3 Blind Mice"])
    }
}
