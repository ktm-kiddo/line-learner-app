import Foundation
import Testing
@testable import LineLearnerCore

@Suite("ScriptParser")
struct ParserTests {
    let screenplay = """
    THE BOX
    by Sam Rivera

    INT. KITCHEN - NIGHT

    The room is dimly lit, save for the warm glow of a single overhead lamp above the dining table. PARENT sits at the table, scrolling through a phone with one hand, a cooling cup of coffee beside her.

    KID (8) stands a few feet away, holding a lopsided, heavily taped cardboard box.

    KID
    Mom?

    PARENT
    (without looking up)
    Just a second, sweetie. Let me finish this email.

    KID
    It's not about the email.

    PARENT (CONT'D)
    Okay. What's in the box?

    CUT TO:

    EXT. BACKYARD - CONTINUOUS

    KID & PARENT
    Surprise!
    """

    @Test func screenplayStructure() throws {
        let r = ScriptParser().parse(screenplay)
        #expect(r.title == "The Box")
        #expect(r.author == "Sam Rivera")
        #expect(r.format == .screenplay)
        #expect(Set(r.characters.map(\.name)) == ["KID", "PARENT", "KID & PARENT"])

        let kinds = r.blocks.map(\.kind)
        #expect(kinds.first == .sceneHeading)
        #expect(kinds.filter { $0 == .dialogue }.count == 5)
        #expect(kinds.contains(.transition))

        let parentLine = try #require(r.blocks.first { $0.plainText.contains("sweetie") })
        #expect(parentLine.segments.first == .parenthetical("without looking up"))
        #expect(parentLine.spokenText == "Just a second, sweetie. Let me finish this email.")
    }

    @Test func profilesCharacters() throws {
        let r = ScriptParser().parse(screenplay)
        let parent = try #require(r.characters.first { $0.name == "PARENT" })
        let kid = try #require(r.characters.first { $0.name == "KID" })
        #expect(parent.gender == .female) // "…beside her."
        #expect(kid.age == .child) // "KID (8)"
        let group = try #require(r.characters.first { $0.name == "KID & PARENT" })
        #expect(Set(group.groupMemberIDs) == [parent.id, kid.id])
    }

    @Test func stagePlayColonFormat() throws {
        let text = """
        CHARACTERS:
        WENDY - a curious girl of twelve
        PETER - a boy who won't grow up

        ACT ONE

        [A nursery. Moonlight through the window.]

        WENDY: Who's there?
        PETER: (from the window) Just me.
        Wendy: You're— you're flying!
        PETER: Of course I am. Everyone can fly,
        if they only believe.
        She stares at him.
        WENDY: Teach me.
        """
        let r = ScriptParser().parse(text)
        #expect(r.format == .stagePlay)
        #expect(r.characters.count == 2)
        let wendy = try #require(r.characters.first { $0.name.uppercased() == "WENDY" })
        #expect(wendy.gender == .female)
        #expect(wendy.age == .child)

        let dialogue = r.blocks.filter { $0.kind == .dialogue }
        #expect(dialogue.count == 5)
        #expect(dialogue[1].segments == [.parenthetical("from the window"), .spoken("Just me.")])
        #expect(dialogue[3].spokenText.hasSuffix("if they only believe."))
        #expect(r.blocks.contains { $0.kind == .direction && $0.plainText == "She stares at him." })
        #expect(r.blocks.first { $0.kind == .direction }?.plainText == "A nursery. Moonlight through the window.")
    }

    @Test func shakespeareDotCues() {
        let text = """
        HAMLET. To be, or not to be, that is the question.
        OPHELIA. Good my lord,
        How does your honour for this many a day?
        HAMLET. I humbly thank you; well, well, well.
        """
        let r = ScriptParser().parse(text)
        #expect(r.characters.map(\.name).sorted() == ["HAMLET", "OPHELIA"])
        #expect(r.blocks.filter { $0.kind == .dialogue }.count == 3)
    }

    @Test func pageJunkIsDropped() {
        let text = """
        MOM
        Dinner's ready.
        (MORE)

        12.

        MOM (CONT'D)
        Come downstairs!

        DAD
        Coming.
        """
        let r = ScriptParser().parse(text)
        #expect(!r.blocks.contains { $0.plainText.contains("12") || $0.plainText.contains("MORE") })
        #expect(r.characters.count == 2)
    }

    @Test func fountainRoundTrip() {
        let first = ScriptParser().parse(screenplay)
        var script = Script(title: first.title ?? "", characters: first.characters, blocks: first.blocks)
        script.author = first.author ?? ""
        let second = ScriptParser().parse(FountainWriter.write(script))
        #expect(second.title == "The Box")
        #expect(second.blocks.map(\.kind) == first.blocks.map(\.kind))
        #expect(second.blocks.map(\.plainText) == first.blocks.map(\.plainText))
    }
}

@Suite("LineMatcher")
struct MatcherTests {
    let matcher = LineMatcher(line: "Just a second, sweetie. Let me finish this email.")

    @Test func partialTranscriptIsProgressNotFailure() {
        let r = matcher.match("just a second sweetie")
        #expect(r.reached == 4)
        #expect(r.words[4...].allSatisfy { $0.status == .pending })
        #expect(!r.reachedEnd)
    }

    @Test func completeWithMishear() {
        let r = matcher.match("just a second sweety let me finish this email", final: true)
        #expect(r.reachedEnd)
        #expect(r.accuracy == 1)
        if case .close = r.words[3].status {} else { Issue.record("expected fuzzy match") }
    }

    @Test func skippedWordsAreMissed() {
        let r = matcher.match("just a second let me finish this email", final: true)
        #expect(r.words[3].status == .missed)
        #expect(r.reachedEnd)
        #expect(r.accuracy < 1 && r.accuracy > 0.85)
    }

    @Test func numbersMatchWords() {
        let r = LineMatcher(line: "I am eight years old").match("I am 8 years old", final: true)
        #expect(r.accuracy == 1)
    }

    @Test func firstLetters() {
        #expect(Prompter.firstLetters("Just a second, sweetie.") == "J___ a s_____, s______.")
        #expect(Prompter.firstLetters("It's “fine”") == "I___ “f___”")
    }
}

@Suite("Planner & AI assembly")
struct PlannerTests {
    func sample() -> Script {
        let r = ScriptParser().parse(ParserTests().screenplay)
        return Script(title: "t", characters: r.characters, blocks: r.blocks)
    }

    @Test func performModeHandsTurnsToActor() {
        var script = sample()
        let kid = script.characters.first { $0.name == "KID" }!.id
        script.myCharacterIDs = [kid]
        var opts = RehearsalOptions()
        opts.mode = .perform
        opts.myCharacters = [kid]
        let steps = RehearsalPlanner.steps(for: script, options: opts)
        // KID has two solo lines plus the shared "KID & PARENT" line.
        #expect(steps.filter { $0.action == .perform }.count == 3)
    }

    @Test func cueDrillOnlyPlaysCues() {
        let script = sample()
        let kid = script.characters.first { $0.name == "KID" }!.id
        var opts = RehearsalOptions()
        opts.mode = .perform
        opts.myCharacters = [kid]
        opts.cueStyle = .cuesOnly(lastWords: 3)
        let steps = RehearsalPlanner.steps(for: script, options: opts)
        let spoken = steps.compactMap { if case .speak(_, let text, _) = $0.action { text } else { nil } }
        #expect(spoken == ["…finish this email."])
    }

    @Test func myLinesRunOnAcrossScriptedPauses() {
        let roles = [Role(name: "ME"), Role(name: "OTHER")]
        let me = roles[0].id, other = roles[1].id
        let script = Script(title: "t", characters: roles, blocks: [
            Block(kind: .dialogue, text: "First thing.", characterID: me),
            Block(kind: .direction, text: "Pause."),
            Block(kind: .direction, text: "Beat."),
            Block(kind: .dialogue, text: "Second thing.", characterID: me),
            Block(kind: .dialogue, text: "Straight on.", characterID: me),
            Block(kind: .dialogue, text: "Your cue.", characterID: other),
            Block(kind: .dialogue, text: "After a cue.", characterID: me),
            Block(kind: .direction, text: "Pause."),
            Block(kind: .direction, text: "She sits."),
            Block(kind: .dialogue, text: "After business.", characterID: me),
        ])
        var opts = RehearsalOptions()
        opts.mode = .perform
        opts.myCharacters = [me]
        let steps = RehearsalPlanner.steps(for: script, options: opts)
        func runOn(_ text: String) -> (index: Int, pause: Double)? {
            let i = steps.firstIndex { $0.blockID == script.blocks.first { $0.plainText == text }!.id }!
            return RehearsalPlanner.runOn(after: i, in: steps)
        }
        // Across two scripted pauses, then straight into the next line with no pause at all.
        let first = runOn("First thing.")
        #expect(first.map { steps[$0.index].blockID } == script.blocks[3].id)
        #expect((first?.pause ?? 0) > 0)
        #expect(runOn("Second thing.")?.pause == 0)
        // Someone else speaking, or a direction read aloud, closes the microphone.
        #expect(runOn("Straight on.") == nil)
        #expect(runOn("After a cue.") == nil)
        #expect(runOn("After business.") == nil)
        #expect(RehearsalPlanner.runOn(after: steps.firstIndex { $0.action != .perform }!, in: steps) == nil)
        // Without the stage directions read aloud, only the pause is left between them.
        opts.readStageDirections = false
        let quiet = RehearsalPlanner.steps(for: script, options: opts)
        let afterCue = quiet.firstIndex { $0.blockID == script.blocks[6].id }!
        #expect(RehearsalPlanner.runOn(after: afterCue, in: quiet).map { quiet[$0.index].blockID } == script.blocks[9].id)
    }

    @Test func headingIsSpeakable() {
        #expect(RehearsalPlanner.spokenHeading("INT. KITCHEN - NIGHT") == "Interior. Kitchen. Night")
    }

    @Test func aiLabelsRebuildBlocksFromSourceText() throws {
        let raw = "Kitchen. Night.\nKID\nMom?\nPARENT: Hold on, sweetie."
        let reply = """
        Sure! ```json
        {"labels":[{"from":1,"type":"heading"},{"from":2,"type":"cue","character":"KID"},{"from":3,"type":"dialogue","character":"KID"},{"from":4,"type":"dialogue","character":"PARENT"}],
         "characters":[{"name":"PARENT","gender":"female","age":"adult","description":"distracted parent"}]}
        ```
        """
        let response = try AIAnalysis.decode(reply)
        let fallback = ScriptParser().parse(raw)
        let r = AIAnalysis.assemble(raw: raw, responses: [response], fallback: fallback)
        #expect(r.blocks.map(\.kind) == [.sceneHeading, .dialogue, .dialogue])
        #expect(r.blocks[2].spokenText == "Hold on, sweetie.")
        #expect(r.characters.first { $0.name == "PARENT" }?.descriptor == "distracted parent")
    }
}

@Suite("Robustness")
struct RobustnessTests {
    @Test func unlabeledLinesAreReparsedNotLost() throws {
        let raw = """
        INT. GARDEN - DAY

        MOM
        Where are you?

        DAD
        Up here!
        """
        // The model only labelled the heading; the rest must survive via the rule-based parser.
        let partial = try AIAnalysis.decode(#"{"labels":[{"from":1,"type":"heading"}]}"#)
        let fallback = ScriptParser().parse(raw)
        let r = AIAnalysis.assemble(raw: raw, responses: [partial], fallback: fallback)
        #expect(r.blocks.map(\.kind) == [.sceneHeading, .dialogue, .dialogue])
        #expect(r.blocks[2].spokenText == "Up here!")
        #expect(r.blocks[1].confidence <= 0.5) // flagged for review
        #expect(Set(r.characters.map(\.name)) == ["MOM", "DAD"])
    }

    @Test func ensembleCueOfKnownSpeakersIsConfident() throws {
        let r = ScriptParser().parse(ParserTests().screenplay)
        let group = try #require(r.blocks.first { $0.spokenText == "Surprise!" })
        #expect(group.confidence >= 0.9)
    }

    @Test func segmentParsingForEditor() {
        #expect(Segment.parse("(quietly) I know.\n[beat] I know.") == [.parenthetical("quietly"), .spoken("I know."), .parenthetical("beat"), .spoken("I know.")])
    }
}

@Suite("Embedded stage business")
struct EmbeddedDirectionTests {
    static let oliver = """
    A kitchen. Late. OLIVER and BERNADETTE sit at opposite ends of the table.

    BERNADETTE. How old were you?
    OLIVER. Twenty-one.
    BERNADETTE. Well, so was I.
    OLIVER. Fuck it.
    Pause.
    Talk?
    BERNADETTE. About what?
    OLIVER. Anything. The weather. Dad.
    She stands and goes to the window.
    BERNADETTE. It's raining.
    Long pause.
    OLIVER. I know. I heard it.
    He laughs, despite himself.
    You always did that.
    BERNADETTE. Did what?
    OLIVER. Changed the subject.
    Beat.
    BERNADETTE. Damn you.
    """

    @Test func directionsMidSpeechAreSeparatedAndSpeechResumes() {
        let r = ScriptParser().parse(Self.oliver)
        let rows = r.blocks.map { b -> String in
            let who = r.characters.first { $0.id == b.characterID }?.name ?? "-"
            return "\(b.kind == .dialogue ? who : "S"): \(b.plainText)"
        }
        #expect(rows == [
            "S: A kitchen. Late. OLIVER and BERNADETTE sit at opposite ends of the table.",
            "BERNADETTE: How old were you?",
            "OLIVER: Twenty-one.",
            "BERNADETTE: Well, so was I.",
            "OLIVER: Fuck it.",
            "S: Pause.",
            "OLIVER: Talk?",
            "BERNADETTE: About what?",
            "OLIVER: Anything. The weather. Dad.",
            "S: She stands and goes to the window.",
            "BERNADETTE: It's raining.",
            "S: Long pause.",
            "OLIVER: I know. I heard it.",
            "S: He laughs, despite himself.",
            "OLIVER: You always did that.",
            "BERNADETTE: Did what?",
            "OLIVER: Changed the subject.",
            "S: Beat.",
            "BERNADETTE: Damn you.",
        ])
    }

    @Test func directionBetweenNameAndSpeech() {
        let text = """
        BERNADETTE. No, I’m not my background.
        OLIVER (robotically). Yes, and you’re not a lawyer and you’re not my girlfriend. You’re little bits of / all of those things.
        BERNADETTE. Yes and I’m not Bernadette summed up in one word or...
        OLIVER [aside]. She never listens.
        """
        let r = ScriptParser().parse(text)
        let rows = r.blocks.map { b -> String in
            let who = r.characters.first { $0.id == b.characterID }?.name ?? "-"
            return "\(b.kind == .dialogue ? who : "S"): \(b.plainText)"
        }
        #expect(rows.count == 4)
        #expect(rows[1].hasPrefix("OLIVER: ") && rows[1].contains("Yes, and you’re not a lawyer") && !rows[1].contains("OLIVER ("))
        #expect(r.blocks[1].segments.first == .parenthetical("robotically"))
        #expect(rows[3].hasPrefix("OLIVER: ") && rows[3].hasSuffix("She never listens."))
        #expect(Set(r.characters.map(\.name)) == ["BERNADETTE", "OLIVER"])
    }

    @Test func pausesBecomeSilenceNotNarration() {
        let r = ScriptParser().parse(Self.oliver)
        let script = Script(title: "t", characters: r.characters, blocks: r.blocks)
        let steps = RehearsalPlanner.steps(for: script, options: RehearsalOptions())
        let pauses = steps.compactMap { if case .pause(let s) = $0.action { s } else { nil } }
        #expect(pauses.count == 3)
        #expect(pauses.max() == 2.4) // "Long pause."
        #expect(!steps.contains { if case .speak(.narrator, let t, _) = $0.action { t == "Pause." } else { false } })
    }

    @Test func wrappedPDFLinesStillJoin() {
        let text = """
        HAMLET. To be, or not to be, that is the question: whether 'tis nobler in the mind
        to suffer the slings and arrows of outrageous fortune.
        OPHELIA. Good my lord.
        HAMLET. Get thee to a nunnery.
        """
        let r = ScriptParser().parse(text)
        #expect(r.blocks.count == 3)
        #expect(r.blocks[0].spokenText.hasSuffix("outrageous fortune."))
    }

    @Test func guessesLineUpWithAINumbering() {
        let r = ScriptParser().parse("Title: X\n\nOLIVER. Fuck it.\nPause.\nTalk?\nBERNADETTE. What?\nOLIVER. Nothing.")
        let lines = AIAnalysis.numberedLines("Title: X\n\nOLIVER. Fuck it.\nPause.\nTalk?\nBERNADETTE. What?\nOLIVER. Nothing.")
        let idx = lines.firstIndex(of: "Pause.")!
        #expect(r.lineGuesses[idx]?.code == .direction)
        #expect(r.lineGuesses[idx + 1] == LineGuess(code: .dialogue, speaker: "OLIVER"))
    }
}

@Suite("AI line protocol")
struct AIProtocolTests {
    @Test func compactRepliesDecodeAndAssemble() throws {
        let raw = EmbeddedDirectionTests.oliver
        let rules = ScriptParser().parse(raw)
        let lines = AIAnalysis.numberedLines(raw)
        // Pretend the model echoed the rules but fixed nothing, in a slightly messy format.
        let reply = "Sure:\n" + lines.indices.compactMap { i -> String? in
            guard let g = rules.lineGuesses[i] else { return nil }
            return i.isMultiple(of: 3) ? "L\(i + 1): [\(g.tag)]" : "\(i + 1) \(g.tag)"
        }.joined(separator: "\n") + "\n\nCAST\nOLIVER | male | adult | Bernadette's brother"
        let response = try AIAnalysis.decode(reply)
        #expect(response.labels.count == rules.lineGuesses.count)
        let r = AIAnalysis.assemble(raw: raw, responses: [response], fallback: rules)
        #expect(r.blocks.map(\.plainText) == rules.blocks.map(\.plainText))
        #expect(r.blocks.map(\.kind) == rules.blocks.map(\.kind))
        #expect(r.characters.first { $0.name == "OLIVER" }?.descriptor == "Bernadette's brother")
    }

    @Test func modelCorrectionsWin() throws {
        let raw = "MOM. Where were you?\nPause.\nAnswer me.\nKID. Nowhere."
        let rules = ScriptParser().parse(raw)
        // Model says line 3 is a direction (disagreeing with the rules).
        let r = AIAnalysis.assemble(raw: raw, responses: [try AIAnalysis.decode("1 D MOM\n2 S\n3 S\n4 D KID")], fallback: rules)
        #expect(r.blocks.map(\.kind) == [.dialogue, .direction, .direction, .dialogue])
    }

    @Test func promptsCarryGuessesAndSkipTitle() {
        let raw = "FOUR MINUTES\n\nOLIVER. Fuck it.\nPause.\nTalk?\nBERNADETTE. What?\nOLIVER. Nothing."
        let rules = ScriptParser().parse(raw)
        let chunk = AIAnalysis.chunks(for: raw, knownCharacters: [], guesses: rules.lineGuesses)[0]
        #expect(!chunk.prompt.contains("FOUR MINUTES"))
        #expect(chunk.prompt.contains("L4 [S] Pause."))
        #expect(chunk.prompt.contains("L5 [D OLIVER] Talk?"))
    }
}

@Suite("Focused AI questions")
struct FocusedQuestionTests {
    @Test func undecidedLinesGetAQuestionAndAnswersDecode() throws {
        let raw = "MOM. Dinner.\nShe sets down the plates.\nNow.\nDAD. Coming, coming."
        let rules = ScriptParser().parse(raw)
        let batch = try AIAnalysis.decode("1 D MOM\n2 S\n3 ?\n4 D DAD")
        #expect(AIAnalysis.undecidedLines(responses: [batch], guesses: rules.lineGuesses) == [3])
        let q = AIAnalysis.focusedQuestion(line: 3, lines: AIAnalysis.numberedLines(raw), knownCharacters: ["MOM", "DAD"])
        #expect(q.contains(">>> Now."))
        #expect(AIAnalysis.decodeFocused("D MOM", line: 3)?.character == "MOM")
        #expect(AIAnalysis.decodeFocused("**S**", line: 3)?.type == "direction")
        let answer = AIAnalysis.decodeFocused("D MOM", line: 3)!
        let r = AIAnalysis.assemble(raw: raw, responses: [batch, .init(labels: [answer], characters: nil)], fallback: rules)
        #expect(r.blocks.map(\.kind) == [.dialogue, .direction, .dialogue, .dialogue])
    }
}

@Suite("AI can't break confident structure")
struct AIGuardTests {
    @Test func explicitCuesSurviveAWrongModel() throws {
        let raw = EmbeddedDirectionTests.oliver
        let rules = ScriptParser().parse(raw)
        let lines = AIAnalysis.numberedLines(raw)
        let cueLine = lines.firstIndex(of: "OLIVER. Twenty-one.")! + 1
        // A flaky model: labels an explicit cue as a direction and skips everything else.
        let r = AIAnalysis.assemble(raw: raw, responses: [try AIAnalysis.decode("\(cueLine) S")], fallback: rules)
        #expect(r.blocks.map(\.plainText) == rules.blocks.map(\.plainText))
        #expect(r.blocks.map(\.kind) == rules.blocks.map(\.kind))
    }
}

@Suite("Text for voices")
struct SpeechTextTests {
    @Test func cutOffSlashIsNotSpoken() {
        #expect(SpeechText.forVoice("I only wanted to /") == "I only wanted to—")
        #expect(SpeechText.forVoice("I only wanted to/") == "I only wanted to—")
        #expect(SpeechText.forVoice("Wait, /") == "Wait—")
        #expect(SpeechText.forVoice("I was— /") == "I was—")
        #expect(SpeechText.forVoice("You never / No. Listen.") == "You never No. Listen.")
        #expect(SpeechText.forVoice("// We both talk at once //") == "We both talk at once—")
    }

    @Test func wordsAndNumbersKeepTheirMeaning() {
        #expect(SpeechText.forVoice("He/she can come, and/or stay.") == "He or she can come, and or stay.")
        #expect(SpeechText.forVoice("About 1/2 an hour.") == "About 1/2 an hour.")
        #expect(SpeechText.forVoice("I *hate* this. _Really_. snake_case") == "I hate this. Really. snake_case")
        #expect(SpeechText.forVoice("Hello there.") == "Hello there.")
    }
}

@Suite("Sentence splitting")
struct SentenceTests {
    @Test func splitsSentences() {
        #expect(SpeechText.sentences("Is it here? Yes. It is here now.") == ["Is it here?", "Yes.", "It is here now."])
        #expect(SpeechText.sentences("Forty-two! \"Really?\" she said.") == ["Forty-two!", "\"Really?\"", "she said."])
        #expect(SpeechText.sentences("Ask Mr. Smith about 3.5 boxes... Now.") == ["Ask Mr. Smith about 3.5 boxes...", "Now."])
        #expect(SpeechText.sentences("No full stop") == ["No full stop"])
        #expect(SpeechText.sentences("") == [])
    }
}

@Suite("Name casing")
struct NameCaseTests {
    @Test func shoutedNamesReadWell() {
        #expect(NameCase.display("SIR BARTHOLOMEW PENNYWORTH III") == "Sir Bartholomew Pennyworth III")
        #expect(NameCase.display("O'MALLEY") == "O'Malley")
        #expect(NameCase.display("MCGONAGALL") == "McGonagall")
        #expect(NameCase.display("THE GHOST OF CHRISTMAS YET TO COME") == "The Ghost of Christmas Yet to Come")
        #expect(NameCase.display("ALEXANDRA-JOSEPHINE VAN DER BERG") == "Alexandra-Josephine van der Berg")
        #expect(NameCase.display("KID #2") == "Kid #2")
        #expect(NameCase.display("MRS. DUBOIS") == "Mrs. Dubois")
        #expect(NameCase.display("THE KING'S GUARD") == "The King's Guard")
        #expect(NameCase.display("Mixed Case Stays") == "Mixed Case Stays")
        #expect(NameCase.display("INT. KITCHEN - NIGHT") == "Int. Kitchen - Night")
    }
}

@Suite("Sentence splitting edge cases")
struct SentenceEdgeTests {
    @Test func noIsASentence() {
        #expect(SpeechText.sentences("No. I won't go.") == ["No.", "I won't go."])
        #expect(SpeechText.sentences("I said no. Then I left.") == ["I said no.", "Then I left."])
        #expect(SpeechText.sentences("Room No. 5 is free.") == ["Room No. 5 is free."])
    }
}

@Suite("Audit regressions: parsing")
struct ParserAuditTests {
    private func speakers(_ r: ParseResult) -> [String] {
        r.blocks.map { b in b.kind == .dialogue ? (r.characters.first { $0.id == b.characterID }?.name ?? "?") : b.kind.rawValue }
    }

    @Test func dialogueStartingWithByIsNotAByline() {
        let r = ScriptParser().parse("INT. KITCHEN - DAY\n\nMOM\nBy the way, dinner's ready.\n\nKID\nComing!")
        #expect(r.author == nil)
        #expect(Set(r.characters.map(\.name)) == ["MOM", "KID"])
        #expect(r.blocks.first { $0.kind == .dialogue }?.plainText == "By the way, dinner's ready.")
    }

    @Test func bracketedOpeningIsNotTheTitle() {
        let r = ScriptParser().parse("[A bare stage]\n\nHAMLET. To be.\nOPHELIA. My lord.\nHAMLET. Nunnery.")
        #expect(r.title == nil)
        #expect(r.blocks.first?.plainText == "A bare stage")
    }

    @Test func castListStopsWhenThePlayStarts() {
        let r = ScriptParser().parse("CHARACTERS:\nWENDY - a girl\nPETER - a boy\n\n[A nursery]\nWENDY: Who's there?\nPETER: Just me.\nWENDY: Oh!\nPETER: Hi.\n")
        #expect(r.blocks.filter { $0.kind == .dialogue }.count == 4)
        #expect(r.lineGuesses[0]?.code == .ignore) // the cast list stays out of an AI pass
    }

    @Test func capsLyricsStayInTheSpeech() {
        let r = ScriptParser().parse("INT. NURSERY - NIGHT\n\nWENDY\n(singing)\nTWINKLE TWINKLE LITTLE STAR\nHOW I WONDER WHAT YOU ARE\n\nPETER\nNO WAY\nYou can't sing.")
        #expect(Set(r.characters.map(\.name)) == ["WENDY", "PETER"])
        #expect(r.blocks.contains { $0.plainText.contains("TWINKLE TWINKLE") && $0.plainText.contains("HOW I WONDER") })
    }

    @Test func shakespeareVerseStaysWithTheSpeaker() {
        let r = ScriptParser().parse("""
        HAMLET. To be, or not to be, that is the question:
        Whether 'tis nobler in the mind to suffer
        The slings and arrows of outrageous fortune,
        Or to take arms against a sea of troubles,
        And by opposing end them.
        OPHELIA. Good my lord.
        Enter POLONIUS.
        HAMLET. I humbly thank you.
        """)
        #expect(speakers(r) == ["HAMLET", "OPHELIA", "direction", "HAMLET"])
        #expect(r.blocks[0].plainText.hasSuffix("And by opposing end them."))
    }

    @Test func uppercaseBusinessIsNotACharacter() {
        let r = ScriptParser().parse("""
        OLIVER. Where are you going?
        BERNADETTE. Out.
        OLIVER. When will you be back?
        BERNADETTE. Later.
        MRS. SMITH. Hello dears.
        LIGHTS UP. A park bench.
        SFX: Doorbell rings.
        """)
        let names = Set(r.characters.map(\.name))
        #expect(!names.contains("LIGHTS UP") && !names.contains("SFX") && !names.contains("MRS"))
        #expect(names.contains("MRS. SMITH"))
    }

    @Test func wordLineSeparatorsAndPageBreaks() {
        let r = ScriptParser().parse("INT. HOUSE - DAY\n\nKID\u{2028}Mom?\n\nPARENT\u{2028}What?\n\u{0C}\nKID\nNothing.\n")
        #expect(speakers(r) == ["sceneHeading", "KID", "PARENT", "KID"])
    }

    @Test func numbersUnderACueAreDialogue() {
        let r = ScriptParser().parse("TEACHER\nWhat is six times seven?\n\nKID\n42\n\nTEACHER\nCorrect.\n\nKID\nMore\n")
        #expect(r.blocks.map(\.plainText) == ["What is six times seven?", "42", "Correct.", "More"])
    }

    @Test func unclosedBoneyardIsFast() {
        var s = ""
        for i in 0..<3000 { s += "KID\nI only wanted to /*\(i)\n\n" }
        let d = ContinuousClock().measure { _ = ScriptParser.normalize(s) }
        #expect(d < .seconds(1))
    }

    @Test func caselessScriptsDontMakeEveryLineACue() {
        let r = ScriptParser().parse("小明\n你好。\n\n小红\n你好吗？\n\n他们走向门口\n然后离开了。")
        #expect(r.characters.count <= 2)
    }

    @Test func droppedCuesLeaveNoPhantomCharacters() {
        let r = ScriptParser().parse("THE BOX\nKID\nMom?\n\nPARENT\nWhat?\n\n2\nTHE BOX\nKID\nNothing.\n\nPARENT\nOkay then.\n")
        #expect(!r.characters.contains { $0.name == "THE BOX" })
    }
}

@Suite("Audit regressions: AI assembly")
struct AIAuditTests {
    @Test func staleGuessesDontCrash() throws {
        let old = ScriptParser().parse("KID\nMom?\n\nPARENT\nWhat?\n\nKID\nNothing.\n\nPARENT\nOkay.")
        let r = AIAnalysis.assemble(raw: "KID\nMom?", responses: [try AIAnalysis.decode("1 C KID\n2 D KID")], fallback: old)
        #expect(r.blocks.count >= 1)
    }

    @Test func echoedLinesGiveCleanSpeakers() throws {
        let r = try AIAnalysis.decode("L4 [D OLIVER] OLIVER. Fuck it.\nL5 [S] Pause.\nL7 [D BERNADETTE] BERNADETTE. About what?")
        #expect(r.labels.compactMap(\.character) == ["OLIVER", "BERNADETTE"])
    }

    @Test func fountainMarksAreStripped() throws {
        let raw = "Title: X\n\n.THE GARDEN\n\n!He enters, slowly.\n\n@McGregor\nHello there.\n\n> SMASH CUT TO:\n"
        let rules = ScriptParser().parse(raw)
        let reply = AIAnalysis.numberedLines(raw).indices.compactMap { i -> String? in
            guard let g = rules.lineGuesses[i], g.code != .ignore else { return nil }
            return "\(i + 1) \(g.tag)"
        }.joined(separator: "\n")
        let r = AIAnalysis.assemble(raw: raw, responses: [try AIAnalysis.decode(reply)], fallback: rules)
        #expect(!r.blocks.contains { [".", "!", ">", "@"].contains($0.plainText.first.map(String.init) ?? "") })
    }

    @Test func titlePageStaysOutOfTheAIResult() throws {
        let raw = "THE BOX\nby Sam Rivera\n\nKID\nMom?\n\nPARENT\nWhat?\n\nKID\nNothing."
        let rules = ScriptParser().parse(raw)
        let reply = AIAnalysis.numberedLines(raw).indices.compactMap { i -> String? in
            guard let g = rules.lineGuesses[i], g.code != .ignore else { return nil }
            return "\(i + 1) \(g.tag)"
        }.joined(separator: "\n")
        let r = AIAnalysis.assemble(raw: raw, responses: [try AIAnalysis.decode(reply)], fallback: rules)
        #expect(!r.characters.contains { $0.name.contains("BOX") })
        #expect(!r.blocks.contains { $0.plainText.contains("Sam Rivera") })
    }
}

@Suite("Tolerant script files")
struct ModelDecodingTests {
    @Test func oldAndNewFilesStillOpen() throws {
        // Missing fields (older app), an unknown field and unknown values (newer app).
        let json = #"{"title":"T","blocks":[{"kind":"song","segments":[{"spoken":{"_0":"La"}}]}],"characters":[{"name":"KID","age":"toddler","futureField":1}],"futureField":true}"#
        let script = try JSONDecoder().decode(Script.self, from: Data(json.utf8))
        #expect(script.title == "T")
        #expect(script.blocks.first?.kind == .direction)
        #expect(script.characters.first?.age == .unknown)
    }

    @Test func roundTripIsUnchanged() throws {
        var script = Script(title: "Box", characters: [Role(name: "KID")], blocks: [Block(kind: .dialogue, text: "Mom?")])
        script.myCharacterIDs = [script.characters[0].id]
        let data = try JSONEncoder().encode(script)
        #expect(try JSONDecoder().decode(Script.self, from: data) == script)
    }
}

@Suite("Profiler ages")
struct ProfilerAgeTests {
    @Test func countsAreNotAges() {
        #expect(CharacterProfiler.firstAge(in: "mother of 3 boys") == nil)
        #expect(CharacterProfiler.firstAge(in: "8") == 8)
        #expect(CharacterProfiler.firstAge(in: "a boy, 12 years old") == 12)
        #expect(CharacterProfiler.firstAge(in: "in her 40s") == 40)
    }
}

@Suite("Acts")
struct ActTests {
    static func titles(_ text: String) -> [String] {
        let r = ScriptParser().parse(text)
        let script = Script(title: "t", characters: r.characters, blocks: r.blocks)
        return script.acts.map { act in
            act.title + (act.scenes.isEmpty ? "" : " [" + act.scenes.map { ActHeading.sceneTitle($0.title) }.joined(separator: ", ") + "]")
        }
    }

    @Test func actsHoldTheirScenes() {
        let text = """
        ACT ONE

        SCENE 1

        KID: Mom?
        MOM: Yes?

        SCENE 2

        KID: Hi.
        MOM: Hello.

        ACT TWO

        SCENE 1

        KID: Again?
        MOM: Again.
        """
        #expect(Self.titles(text) == ["ACT ONE [SCENE 1, SCENE 2]", "ACT TWO [SCENE 1]"])
        let r = ScriptParser().parse(text)
        let script = Script(title: "t", characters: r.characters, blocks: r.blocks)
        #expect(script.sceneCount == 3)
        // The act spans all of its scenes; the next act starts where it ends.
        #expect(script.acts[0].range.upperBound == script.acts[1].range.lowerBound)
        #expect(script.acts[1].range.upperBound == script.blocks.count)
    }

    @Test func combinedHeadingsAndNumberStyles() {
        let text = """
        PROLOGUE

        MOM: Once upon a time.

        ACT I, SCENE 1: The Kitchen

        KID: Mom?

        Act 1, Scene 2

        MOM: Yes?

        ACT II. SCENE I.

        KID: Bye.

        EPILOGUE

        MOM: The end.
        """
        #expect(Self.titles(text) == ["PROLOGUE", "ACT I [SCENE 1: The Kitchen, Scene 2]", "ACT II [SCENE I.]", "EPILOGUE"])
    }

    @Test func actsWithoutScenesAndScriptsWithoutActs() {
        #expect(Self.titles("ACT ONE\n\nKID: Mom?\nMOM: Yes?\n\nACT TWO\n\nKID: Bye.\nMOM: Bye.") == ["ACT ONE", "ACT TWO"])
        #expect(Self.titles("SCENE 1\n\nKID: Mom?\nMOM: Yes?\n\nSCENE 2\n\nKID: Bye.\nMOM: Bye.").isEmpty)
        #expect(ActHeading.number("Act Three") == 3 && ActHeading.number("ACT IV") == 4 && ActHeading.number("ACTING CLASS") == nil)
    }
}

@Suite("AI formatting prompt")
struct FormattingPromptTests {
    /// What the prompt asks for. Every block must come out right, with nothing flagged for review.
    static let ideal = FormattingPrompt.example

    @Test func idealFormatReadsPerfectly() {
        let r = ScriptParser().parse(Self.ideal)
        #expect(r.title == "The Garden Gate")
        #expect(r.author == "Sam Rivera")
        let rows = r.blocks.map { b -> String in
            let who = r.characters.first { $0.id == b.characterID }?.name ?? "-"
            switch b.kind {
            case .dialogue: return "\(who): \(b.plainText)"
            case .sceneHeading: return "H: \(b.plainText)"
            default: return "S: \(b.plainText)"
            }
        }
        #expect(rows == [
            "H: ACT ONE",
            "H: SCENE 1: The Garden",
            "S: A small back garden. Morning. MARGARET kneels by a flower bed.",
            "TOMMY: Grandma? Grandma, where are you?",
            "MARGARET: (without looking up) Out here, love.",
            "S: TOMMY runs in, holding a jar.",
            "TOMMY: I caught a beetle! Look —",
            "MARGARET: Not near my roses, you don't.",
            "S: Pause.",
            "TOMMY: Can I keep him?",
            "MARGARET & TOMMY: Please?",
            "H: SCENE 2: Over the Fence",
            "MR. OKAFOR: Morning, Margaret! Lovely day for it.",
            "MARGARET: It was, until —",
            "ALL: (laughing) Oh, stop it.",
            "H: ACT TWO",
            "H: SCENE 1: The Kitchen",
            "TOMMY: (singing) Twinkle, twinkle, little star, How I wonder what you are.",
            "MARGARET: Bed. Now.",
        ])
        #expect(r.blocks.allSatisfy { $0.confidence >= ScriptParser.reviewThreshold })
        let people = Dictionary(uniqueKeysWithValues: r.characters.map { ($0.name, $0) })
        #expect(people["TOMMY"]?.age == .child && people["TOMMY"]?.gender == .male)
        #expect(people["MARGARET"]?.gender == .female && people["MARGARET"]?.age == .elder)
        // The voice description reaches the casting note, which Breeze designs the voice from.
        #expect(people["TOMMY"]?.descriptor.contains("Voice: high, bright and breathless") == true)
        #expect(people["MR. OKAFOR"]?.descriptor.contains("Nigerian accent") == true)
        #expect(people["MARGARET & TOMMY"]?.groupMemberIDs.count == 2)
        #expect(people["ALL"]?.isChorus == true)
        let script = Script(title: "t", characters: r.characters, blocks: r.blocks)
        #expect(script.acts.map(\.title) == ["ACT ONE", "ACT TWO"] && script.acts.map(\.scenes.count) == [2, 1])
        // The pause is silence, not narration.
        let steps = RehearsalPlanner.steps(for: script, options: RehearsalOptions())
        #expect(steps.contains { if case .pause = $0.action { true } else { false } })
    }
}
