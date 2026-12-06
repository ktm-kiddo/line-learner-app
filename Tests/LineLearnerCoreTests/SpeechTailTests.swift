import Foundation
import Testing
@testable import LineLearnerCore

@Suite("Speech tail")
struct SpeechTailTests {
    static let rate = 24_000.0

    /// A clip built from pieces: (seconds, amplitude); amplitude 0 is silence. Speech is a tone,
    /// `noise: true` pieces are crackle.
    private static func clip(_ pieces: [(Double, Float, noise: Bool)]) -> [Float] {
        var out: [Float] = []
        var generator = SystemRandomNumberGenerator()
        for (seconds, amplitude, noise) in pieces {
            let count = Int(seconds * rate)
            for i in 0..<count {
                out.append(noise ? Float.random(in: -amplitude...amplitude, using: &generator)
                                 : amplitude * Float(sin(2 * Double.pi * 180 * Double(i) / rate)))
            }
        }
        return out
    }

    private static func endSeconds(_ samples: [Float]) -> Double {
        let peak = samples.map(abs).max() ?? 0
        let end = samples.withUnsafeBufferPointer { SpeechTail.end(of: $0, sampleRate: rate, threshold: max(0.004, peak * 0.02)) }
        return Double(end) / rate
    }

    @Test func aClickAfterTheLineIsLeftOut() {
        let samples = Self.clip([(1.0, 0.3, false), (0.2, 0, false), (0.03, 0.8, true), (0.1, 0, false)])
        #expect(abs(Self.endSeconds(samples) - 1.0) < 0.02)
    }

    @Test func aQuietCrunchIsLeftOut() {
        let samples = Self.clip([(1.0, 0.3, false), (0.15, 0, false), (0.18, 0.04, true), (0.05, 0, false)])
        #expect(abs(Self.endSeconds(samples) - 1.0) < 0.02)
    }

    @Test func severalBurstsAreAllLeftOut() {
        let samples = Self.clip([(1.0, 0.3, false), (0.2, 0, false), (0.02, 0.6, true), (0.15, 0, false), (0.03, 0.5, true)])
        #expect(abs(Self.endSeconds(samples) - 1.0) < 0.02)
    }

    @Test func aRealLastWordAfterAPauseStays() {
        let samples = Self.clip([(1.0, 0.3, false), (0.25, 0, false), (0.3, 0.28, false), (0.1, 0, false)])
        #expect(abs(Self.endSeconds(samples) - 1.55) < 0.02)
    }

    @Test func aFinalConsonantJustAfterTheWordStays() {
        // "tha—t": the release of a final stop comes after a short closure, and is part of the word.
        let samples = Self.clip([(1.0, 0.3, false), (0.06, 0, false), (0.03, 0.5, true)])
        #expect(abs(Self.endSeconds(samples) - 1.09) < 0.02)
    }

    @Test func cleanClipsAreUntouched() {
        let samples = Self.clip([(0.1, 0, false), (1.2, 0.3, false), (0.2, 0, false)])
        #expect(abs(Self.endSeconds(samples) - 1.3) < 0.02)
    }
}
