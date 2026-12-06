import Foundation
import Testing
@testable import LineLearnerCore

/// The ends of a clip: no click going in or out, and nothing lost from a sped-up copy.
struct ClipEdgesTests {
    @Test func aClipThatStopsMidSoundIsEasedToSilence() {
        // A tone at full swing from the first sample to the last: a click at both ends, as it is.
        var samples = (0..<24_000).map { 0.5 * sin(Float($0) * 2 * .pi * 200 / 24_000 + 1) }
        let before = samples
        samples.withUnsafeMutableBufferPointer { ClipEdges.ease($0, sampleRate: 24_000) }
        #expect(samples.first == 0)
        #expect(samples.last == 0)
        // No step bigger than the tone's own from one sample to the next.
        let steepest = zip(before, before.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        let eased = zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(eased <= steepest * 1.05)
        // Only the ends change: 4 ms in, 20 ms out.
        #expect(Array(samples[96..<(24_000 - 480)]) == Array(before[96..<(24_000 - 480)]))
        #expect(samples[95] != before[95])
        #expect(samples[24_000 - 480] != before[24_000 - 480])
    }

    @Test func aClipTooShortToFadeStillEndsAtSilence() {
        var samples = [Float](repeating: 0.5, count: 10)
        samples.withUnsafeMutableBufferPointer { ClipEdges.ease($0, sampleRate: 24_000) }
        #expect(samples.first == 0)
        #expect(samples.last == 0)
        var one: [Float] = [0.5]
        one.withUnsafeMutableBufferPointer { ClipEdges.ease($0, sampleRate: 24_000) }
        #expect(one == [0.5])
    }

    /// A stretched clip as the stretch hands it back: `sound` samples of sound, then silence.
    private func stretched(sound: Int, total: Int) -> [Float] {
        (0..<total).map { $0 < sound ? 0.3 : 0 }
    }

    @Test func aSpedUpCopyIsItsOwnLengthWhenItsSoundEndsInTime() {
        // 2 s at 1.25×: 1.6 s. The sound stops before that, so nothing after it is kept.
        let output = stretched(sound: 30_000, total: 48_000)
        let kept = output.withUnsafeBufferPointer { ClipEdges.stretchedLength(of: $0, sourceFrames: 48_000, rate: 1.25, sampleRate: 24_000) }
        #expect(kept == 38_400)
    }

    @Test func aSpedUpCopyRunsOnToFinishItsLastSound() {
        // The sound runs 50 ms past the exact length: kept through its end, and no further.
        let output = stretched(sound: 38_400 + 1_200, total: 48_000)
        let kept = output.withUnsafeBufferPointer { ClipEdges.stretchedLength(of: $0, sourceFrames: 48_000, rate: 1.25, sampleRate: 24_000) }
        #expect(kept == 38_400 + 1_200)
    }

    @Test func aSpedUpCopyNeverKeepsMoreThanAQuarterSecondOver() {
        let output = stretched(sound: 48_000, total: 48_000)
        let kept = output.withUnsafeBufferPointer { ClipEdges.stretchedLength(of: $0, sourceFrames: 48_000, rate: 1.25, sampleRate: 24_000) }
        #expect(kept == 38_400 + 6_000)
    }

    @Test func aSpedUpCopyShorterThanExpectedIsKeptAsItIs() {
        let output = stretched(sound: 1_000, total: 1_000)
        let kept = output.withUnsafeBufferPointer { ClipEdges.stretchedLength(of: $0, sourceFrames: 48_000, rate: 1.25, sampleRate: 24_000) }
        #expect(kept == 1_000)
    }
}
