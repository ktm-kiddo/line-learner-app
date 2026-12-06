import Testing
@testable import LineLearnerCore

@Suite struct DeliveryTests {
    @Test func keepsOnlyWhatIsAboutTheVoice() {
        #expect(Delivery.note(fromDirection: "to MARTHA, whispering; beat; crossing to the door") == "whispering")
        #expect(Delivery.note(fromDirection: "Angrily") == "angrily")
        #expect(Delivery.note(fromDirection: "muttering; then reassuring") == "muttering, then reassuring")
        #expect(Delivery.note(fromDirection: "to himself") == "to himself")
        #expect(Delivery.note(fromDirection: "to the audience, dryly") == "to the audience, dryly")
    }

    @Test func stagingAloneLeavesNoNote() {
        for direction in ["beat", "a long pause", "to JOHN", "she sits", "crosses downstage", "cont'd", "O.S.", "re: the letter", "", ";"] {
            #expect(Delivery.note(fromDirection: direction) == nil, "\(direction)")
        }
        #expect(Delivery.note(fromDirection: nil) == nil)
    }

    @Test func notesCarryNoTagsAndStayShort() {
        #expect(Delivery.note(fromDirection: "<laugh> [sighing]") == "laugh sighing")
        let long = Array(repeating: "trembling with barely contained fury", count: 6).enumerated().map { "\($1) \($0)" }.joined(separator: "; ")
        let note = Delivery.note(fromDirection: long)!
        #expect(note.count <= Delivery.longestNote)
        #expect(!note.hasSuffix(","))
    }

    @Test func mannerIsTemperamentNotIdentity() {
        #expect(Delivery.manner(of: "a gruff, very impatient old sea captain") == "gruff, very impatient")
        #expect(Delivery.manner(of: "anxious 8-year-old boy") == "anxious")
        #expect(Delivery.manner(of: "a calm, neutral stage narrator") == "calm, neutral")
        #expect(Delivery.manner(of: "not cheerful, never kind, but proud") == "proud")
        #expect(Delivery.manner(of: "elderly woman with a deep gravelly voice") == nil)
    }

    @Test func directionOutranksManner() {
        #expect(Delivery.style(direction: "laughing", castingNote: "a stern old judge") == "laughing")
        #expect(Delivery.style(direction: "beat", castingNote: "a stern old judge") == "stern")
        #expect(Delivery.style(direction: nil, castingNote: nil) == nil)
    }
}

@Suite struct ClipCheckTests {
    private func problem(_ text: String, speech: Double, clip: Double? = nil, heard: Int? = nil) -> ClipCheck.Problem? {
        ClipCheck.problem(text: text, speechSeconds: speech, clipSeconds: clip ?? speech + 0.3, heardWords: heard)?.problem
    }

    @Test func ordinaryClipsPass() {
        #expect(problem("No.", speech: 0.4) == nil)
        #expect(problem("No.", speech: 1.5, heard: 1) == nil)
        #expect(problem("I told you already, I'm not going back in there. Not tonight.", speech: 3.8, heard: 12) == nil)
        // Slow and full of pauses is still the line.
        #expect(problem("I told you already, I'm not going back in there. Not tonight.", speech: 9, heard: 12) == nil)
        #expect(problem("Forty-two boxes, at 6:30!", speech: 2.2, heard: 7) == nil)
    }

    @Test func catchesWhatVoicesGetWrong() {
        #expect(problem("No.", speech: 0) == .silent)
        #expect(problem("No.", speech: 6) == .tooLong)
        #expect(problem("No.", speech: 0.5, clip: 12) == .tooLong)
        #expect(problem("Tell me a story about a dragon.", speech: 2, heard: 40) == .extraWords)
        #expect(problem("I told you already, I'm not going back in there. Not tonight.", speech: 0.6) == .tooShort)
        #expect(problem("I told you already, I'm not going back in there. Not tonight.", speech: 3, heard: 3) == .missingWords)
    }

    @Test func worseClipsScoreWorse() {
        let text = "Tell me a story about a dragon."
        let a = ClipCheck.problem(text: text, speechSeconds: 2, clipSeconds: 2, heardWords: 15)!.severity
        let b = ClipCheck.problem(text: text, speechSeconds: 2, clipSeconds: 2, heardWords: 60)!.severity
        #expect(a < b)
    }
}
