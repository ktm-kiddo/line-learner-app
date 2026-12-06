import Testing
@testable import LineLearnerCore

/// What the recognisers really write, against what the script says.
@Suite("Hearing a line")
struct HearingTests {
    private func heard(_ said: String, for line: String) -> LineMatcher.Result {
        LineMatcher(line: line).match(said, final: true)
    }

    @Test func contractionsEitherWay() {
        #expect(heard("they are late and we are leaving", for: "They're late, and we're leaving.").mistakes == 0)
        #expect(heard("they're late and I can't stay", for: "They are late and I cannot stay").mistakes == 0)
        #expect(heard("I will not go and she would not ask", for: "I won't go, and she wouldn't ask.").mistakes == 0)
    }

    @Test func numbersAndTimes() {
        #expect(heard("meet me at 3:30", for: "Meet me at half past three.").mistakes == 0)
        #expect(heard("it's a quarter past three", for: "It's 3:15").mistakes == 0)
        #expect(heard("I counted 42 of them", for: "I counted forty two of them").mistakes == 0)
        #expect(heard("that's $5 in 1984", for: "That's five dollars in nineteen eighty-four").mistakes == 0)
        #expect(heard("he came 1st with 2 goals", for: "He came first with two goals").mistakes == 0)
    }

    @Test func soundAlikesAreCloseEnough() {
        let r = heard("witch which through too", for: "Which witch threw two")
        #expect(r.mistakes == 0)
        #expect(heard("the which is gun", for: "The witch is gone").mistakes == 0)
        #expect(heard("their over they're", for: "There over their").mistakes == 0)
    }

    @Test func differentWordsAreStillWrong() {
        let r = heard("close the floor", for: "Close the door")
        #expect(r.words[2].status == .substituted(heard: "floor"))
        #expect(heard("I love you", for: "I hate you").mistakes == 1)
    }

    @Test func swallowedSmallWordsAreForgiven() {
        let r = heard("Malvolio's been skulking round of buttery supper", for: "Malvolio's been skulking round the buttery since supper.")
        #expect(r.words[4].status == .unclear)
        #expect(r.words[6].status == .missed)
        #expect(r.mistakes == 1)
    }

    @Test func allowedMistakesAreAShareOfTheLine() {
        let short = heard("close the floor", for: "Close the door")
        #expect(short.passes(0.7))
        #expect(!short.passes(0.9) && !short.passes(1))
        #expect(!heard("open the floor", for: "Close the door").passes(0.7))
        // A one-word line said wrong is the whole line wrong.
        #expect(!heard("no", for: "Yes").passes(0.7))
        #expect(heard("yes", for: "Yes").passes(1))
        // A long line has room for more than one.
        let long = heard("just a minute sweetie let me finish this letter", for: "Just a second, sweetie. Let me finish this email.")
        #expect(long.mistakes == 2 && long.passes(0.7) && !long.passes(0.9))
    }

    @Test func wordsSaidPastTheEndBelongToTheNextLine() {
        let r = LineMatcher(line: "Come in.").match("come in sit down")
        #expect(r.reachedEnd)
        #expect(r.consumed == 2)
    }

    @Test func longLinesAreQuick() {
        let line = Array(repeating: "the quick brown fox jumps over the lazy dog", count: 40).joined(separator: " ")
        var tracker = LineTracker(line: line)
        let words = line.split(separator: " ")
        for end in stride(from: 1, through: words.count, by: 3) {
            tracker.hear([words[..<end].joined(separator: " ")])
        }
        tracker.hear([line])
        #expect(tracker.finish().mistakes == 0)
    }
}

@Suite("LineTracker")
struct TrackerTests {
    let line = "Just a second, sweetie. Let me finish this email."

    @Test func aWordHeardStaysHeard() {
        var tracker = LineTracker(line: line)
        tracker.hear(["just a second sweetie"])
        #expect(tracker.result.reached == 4)
        // The recogniser changes its mind about a word it had right.
        tracker.hear(["just a sack and sweetie let"])
        #expect(tracker.result.words[2].status == .matched)
        #expect(tracker.result.reached == 5)
        // Its text starts afresh: nothing already said is lost.
        tracker.hear(["me"])
        #expect(tracker.result.reached >= 5)
        #expect(tracker.result.words[..<5].allSatisfy { $0.isCorrect })
    }

    @Test func eitherRecogniserCanCatchAWord() {
        var tracker = LineTracker(line: line)
        tracker.hear(["just a second sweetie let me finish the female", "just a sack and sweetie let me finish this email"])
        #expect(tracker.result.reachedEnd)
        #expect(tracker.finish().mistakes == 0)
        #expect(tracker.consumed == [9, 10])
    }

    @Test func unchangedTranscriptsChangeNothing() {
        var tracker = LineTracker(line: line)
        let first = tracker.hear(["just a"])
        let again = tracker.hear(["just a"])
        let respelled = tracker.hear(["Just a,"])
        #expect(first && !again && !respelled)
    }

    @Test func stoppingShortMissesTheRest() {
        var tracker = LineTracker(line: line)
        tracker.hear(["just a second sweetie", ""])
        #expect(tracker.result.words[5].status == .pending)
        let final = tracker.finish()
        #expect(final.words[5].status == .missed)
        #expect(final.mistakes == 5)
        #expect(tracker.heardCount == 4)
    }
}

@Suite("LineEnding")
struct EndingTests {
    let ending = LineEnding(silenceTimeout: 1.3, promptDelay: 5)
    let matcher = LineMatcher(line: "Just a second, sweetie. Let me finish this email.")

    private func moment(_ said: String, silence: Double, prompts: Int = 0, runsOn: Bool = false) -> LineEnding.Moment {
        var m = LineEnding.Moment(result: matcher.match(said))
        m.heardSpeech = !said.isEmpty
        m.elapsed = 60
        m.silence = silence
        m.idle = silence
        m.prompts = prompts
        m.runsOn = runsOn
        return m
    }

    @Test func aOneWordLineGetsAsLongAsAnyOther() {
        let word = LineMatcher(line: "Mom?")
        var m = LineEnding.Moment(result: word.match(""))
        // A sound, but no word yet: not "nearly done".
        m.heardSpeech = true
        m.elapsed = 3
        m.silence = 2
        m.idle = 3
        #expect(ending.decide(m) == .listen)
        // Said (even wrong), then quiet: over.
        m.result = word.match("mum")
        #expect(ending.decide(m) != .listen)
    }

    @Test func aThinkingPauseDoesNotEndTheLine() {
        #expect(ending.decide(moment("just a second sweetie", silence: 1.5)) == .listen)
        #expect(ending.decide(moment("just a second sweetie", silence: 4)) == .listen)
        #expect(ending.decide(moment("just a second sweetie", silence: 5.1)) == .prompt)
        #expect(ending.decide(moment("just a second sweetie", silence: 6, prompts: 1)) == .listen)
        #expect(ending.decide(moment("just a second sweetie", silence: 10.1, prompts: 1)) == .stopped)
    }

    @Test func withoutPromptsALongPauseEndsIt() {
        let ending = LineEnding(silenceTimeout: 1.3, promptDelay: 0)
        #expect(ending.decide(moment("just a second sweetie", silence: 3.5)) == .listen)
        #expect(ending.decide(moment("just a second sweetie", silence: 4.1)) == .stopped)
    }

    @Test func theLastWordsEndIt() {
        let said = "just a second sweetie let me finish this email"
        #expect(ending.decide(moment(said, silence: 0.2)) == .listen)
        #expect(ending.decide(moment(said, silence: 0.5)) == .done)
        #expect(ending.decide(moment(said, silence: 0, runsOn: true)) == .done)
        // A noisy room: the sound level never drops, but no more words come.
        var noisy = moment(said, silence: 0)
        noisy.idle = 1.6
        #expect(ending.decide(noisy) == .done)
    }

    @Test func stoppingNearTheEndEndsIt() {
        #expect(ending.decide(moment("just a second sweetie let me finish this", silence: 1)) == .listen)
        #expect(ending.decide(moment("just a second sweetie let me finish this", silence: 1.4)) == .stopped)
        // Paraphrased: about as many words as the line has.
        #expect(ending.decide(moment("hang on darling I need to send this", silence: 1.4)) == .stopped)
    }

    @Test func sayingNothingGetsPromptsNotAnEnding() {
        var m = moment("", silence: 60)
        m.elapsed = 4
        #expect(ending.decide(m) == .listen)
        m.elapsed = 5.1
        #expect(ending.decide(m) == .prompt)
        m.elapsed = 60
        m.prompts = 12
        #expect(ending.decide(m) == .listen)
    }

    @Test func aNoiseThenSilenceIsStillSayingNothing() {
        // The chime or a cough was picked up, then the actor stays quiet: prompts, never an ending.
        var m = moment("", silence: 11)
        m.heardSpeech = true
        m.elapsed = 4
        #expect(ending.decide(m) == .listen)
        m.elapsed = 5.1
        #expect(ending.decide(m) == .prompt)
        m.elapsed = 60
        m.prompts = 12
        #expect(ending.decide(m) == .listen)
        // With prompts off too.
        #expect(LineEnding(silenceTimeout: 1.3, promptDelay: 0).decide(m) == .listen)
    }

    @Test func withoutRecognitionSilenceEndsIt() {
        var m = moment("", silence: 1.4)
        m.recognising = false
        #expect(ending.decide(m) == .listen)
        m.heardSpeech = true
        #expect(ending.decide(m) == .stopped)
    }
}

/// Apple Watch has no speech recognition: Perform goes by the sound of a voice alone.
@Suite("Without recognition")
struct VoiceOnlyTests {
    @Test func aVoiceStandsOutFromTheRoom() {
        var voice = VoiceActivity(at: 0, ignoringFirst: 0.5)
        // The chime, still ringing, doesn't count.
        let chime = voice.hear(level: -10, at: 0.1, lasting: 0.1)
        #expect(!chime)
        // A steady room: the floor settles on it, and it never counts.
        for step in 0..<50 { voice.hear(level: -45, at: 1 + Double(step) * 0.1, lasting: 0.1) }
        #expect(!voice.heardSpeech)
        let spoken = voice.hear(level: -20, at: 6, lasting: 0.1)
        #expect(spoken)
        #expect(voice.heardSpeech && voice.voiced > 0)
        #expect(abs(voice.silence(at: 7.1) - 1) < 0.01)
        voice.startNextLine(at: 8)
        #expect(!voice.heardSpeech && voice.voiced == 0)
        #expect(VoiceActivity.meter(-100) == 0 && VoiceActivity.meter(0) == 1)
    }

    @Test func aPauseEndsTheLineOnceItsBeenSaid() {
        let ending = LineEnding(silenceTimeout: 1.3, promptDelay: 5)
        var m = LineEnding.Moment(result: LineMatcher(line: "Just a second, sweetie. Let me finish this email.").match(""))
        m.recognising = false
        m.elapsed = 30
        m.silence = 10
        // Nothing said yet: wait for them.
        #expect(ending.decide(m) == .listen)
        m.heardSpeech = true
        m.expected = LineEnding.voicedSeconds(forWords: 9)
        // A breath a word in…
        m.voiced = 0.3
        m.silence = 2
        #expect(ending.decide(m) == .listen)
        // …though a long enough silence still ends it.
        m.silence = 5
        #expect(ending.decide(m) == .stopped)
        // Said about all of it: the usual pause is enough.
        m.voiced = 2
        m.silence = 1
        #expect(ending.decide(m) == .listen)
        m.silence = 1.5
        #expect(ending.decide(m) == .stopped)
    }
}

@Suite("Rehearsal presets")
struct RehearsalPresetTests {
    @Test func pacingSetsEveryTiming() {
        // Each step along is quicker in every way.
        for (slower, faster) in zip(Pacing.allCases, Pacing.allCases.dropFirst()) {
            #expect(slower.lineGap > faster.lineGap)
            #expect(slower.pauseScale > faster.pauseScale)
            #expect(slower.silenceTimeout > faster.silenceTimeout)
        }
        #expect(Pacing.allCases.map(\.title) == ["Relaxed", "Normal", "Snappy"])
    }

    @Test func aGapSetByHandBecomesItsNearestPreset() {
        #expect(Pacing.nearest(lineGap: 0) == .snappy)
        #expect(Pacing.nearest(lineGap: 0.25) == .normal)
        #expect(Pacing.nearest(lineGap: 0.3) == .normal)
        #expect(Pacing.nearest(lineGap: 1.5) == .relaxed)
    }

    @Test func twoOldSwitchesBecomeOneChoice() {
        #expect(MistakeHelp(replays: true, saysAgain: true) == .tryAgain)
        #expect(MistakeHelp(replays: true, saysAgain: false) == .hearIt)
        #expect(MistakeHelp(replays: false, saysAgain: true) == .carryOn)
    }
}
