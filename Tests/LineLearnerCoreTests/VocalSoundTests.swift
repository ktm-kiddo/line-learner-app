import Testing
@testable import LineLearnerCore

@Suite("Vocal sounds")
struct VocalSoundTests {
    @Test func soundsAreToldFromWords() {
        for sound in ["Mmh?", "Hm.", "Hmm", "mm-hm", "Uh-huh!", "Shh!", "Tsk", "Ugh", "Pfft", "Ahh", "Oooh", "Ha-ha", "Huh?", "Er", "Um"] {
            #expect(LineMatcher.isVocalSound(sound), "\(sound)")
        }
        for word in ["Me", "Hum", "Mother", "Ham", "She", "Shut", "Hello", "No", "Oh no"] {
            #expect(!LineMatcher.isVocalSound(word), "\(word)")
        }
    }

    @Test func aLineOfOnlySoundsNeedsAVoice() {
        #expect(LineMatcher(line: "Mmh?").isVocalSoundsOnly)
        #expect(LineMatcher(line: "Hmm… uh-huh.").isVocalSoundsOnly)
        #expect(!LineMatcher(line: "Hmm, fine.").isVocalSoundsOnly)
        var tracker = LineTracker(line: "Mmh?")
        #expect(!tracker.result.reachedEnd)
        let changed = tracker.heardVoice()
        #expect(changed && tracker.result.reachedEnd)
        let final = tracker.finish()
        #expect(final.words.allSatisfy { $0.isCorrect })
        // Any other line isn't touched by a voice alone.
        var words = LineTracker(line: "Fine, then.")
        let ignored = !words.heardVoice()
        #expect(ignored && !words.result.reachedEnd)
    }

    @Test func soundsBesideHeardWordsCount() {
        let trailing = LineMatcher(line: "Fine. Hmm.").match("fine")
        #expect(trailing.reachedEnd && trailing.words.allSatisfy { $0.isCorrect })
        let leading = LineMatcher(line: "Mmh, I suppose so.").match("I suppose so")
        #expect(leading.words.allSatisfy { $0.isCorrect })
        let middle = LineMatcher(line: "Well, uh-huh, maybe.").match("well maybe")
        #expect(middle.words.allSatisfy { $0.isCorrect })
        // Nothing heard yet: a sound alone doesn't start the line.
        #expect(!LineMatcher(line: "Hmm. Fine.").match("").words[0].isCorrect)
    }
}
