import Foundation

/// Finds where the speech in a clip really ends. Generative voices (Breeze above all) sometimes
/// carry on for a moment after the line is over: a click like a mouse button, a little crunch, a
/// stray breath. Those come after a gap and are much shorter, or much quieter, than any word, so
/// they're left out of the clip's speech and never played.
public nonisolated enum SpeechTail {
    /// Analysis frame: 10 ms.
    static let frameSeconds = 0.01
    /// Sound separated from what follows by less than this is one stretch (gaps between words,
    /// and the silent closure before a final "t" or "k", are shorter).
    static let joinGap = 0.12
    /// A burst this short after a gap is a click, however loud.
    static let clickSeconds = 0.08
    /// A burst up to this long after a gap is noise when it's also quiet next to the speech...
    static let noiseSeconds = 0.25
    /// ...that is, when its loudest moment is below this share of the speech's typical level.
    static let noiseLevel: Float = 0.35
    /// Never trims more than this off the end, whatever's there.
    static let maxTrimSeconds = 1.0

    /// The end (one past the last sample) of the speech in `samples`, with any trailing artifacts
    /// left out. `threshold` is the level below which a sample counts as silence.
    public static func end(of samples: UnsafeBufferPointer<Float>, sampleRate: Double, threshold: Float) -> Int {
        let n = samples.count
        guard n > 0, sampleRate > 0 else { return n }
        var last = n - 1
        while last > 0, abs(samples[last]) < threshold { last -= 1 }
        let rawEnd = last + 1

        // Per-frame peak and RMS.
        let frame = max(1, Int(sampleRate * frameSeconds))
        let frameCount = (rawEnd + frame - 1) / frame
        var peaks = [Float](repeating: 0, count: frameCount)
        var levels = [Float](repeating: 0, count: frameCount)
        for f in 0..<frameCount {
            let lo = f * frame, hi = min(rawEnd, lo + frame)
            var peak: Float = 0, sum: Float = 0
            for i in lo..<hi { let s = samples[i]; peak = max(peak, abs(s)); sum += s * s }
            peaks[f] = peak
            levels[f] = (sum / Float(hi - lo)).squareRoot()
        }

        // Stretches of sound (frames), joined across short gaps.
        let joinFrames = Int((joinGap / frameSeconds).rounded())
        var stretches: [Range<Int>] = []
        for f in 0..<frameCount where peaks[f] >= threshold {
            if let previous = stretches.last, f - previous.upperBound < joinFrames {
                stretches[stretches.count - 1] = previous.lowerBound..<(f + 1)
            } else {
                stretches.append(f..<(f + 1))
            }
        }
        guard stretches.count > 1 else { return rawEnd }

        // The speech's typical level: the median of its sounding frames.
        let sounding = levels.indices.filter { peaks[$0] >= threshold }.map { levels[$0] }.sorted()
        let typical = sounding[sounding.count / 2]

        let maxTrimFrames = Int(maxTrimSeconds / frameSeconds)
        while stretches.count > 1, let tail = stretches.last {
            let seconds = Double(tail.count) * frameSeconds
            let loudest = levels[tail].max() ?? 0
            let isClick = seconds <= clickSeconds
            let isNoise = seconds <= noiseSeconds && loudest < typical * noiseLevel
            guard isClick || isNoise, frameCount - stretches[stretches.count - 2].upperBound <= maxTrimFrames else { break }
            stretches.removeLast()
        }
        guard let speech = stretches.last, speech.upperBound < frameCount else { return rawEnd }
        // Back to the exact last sample of the speech.
        var end = min(rawEnd, speech.upperBound * frame)
        while end > 1, abs(samples[end - 1]) < threshold { end -= 1 }
        return end
    }
}
