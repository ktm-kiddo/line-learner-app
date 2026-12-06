import Foundation

/// The two ends of a clip: eased so it never starts or stops on a click, and, in a sped-up copy,
/// kept whole.
///
/// A clip that stops while its sound is still going (a voice that ends mid-wave, a trim, a
/// stretch that stopped short) steps straight to silence, and a step is heard as a click. A
/// short fade takes the step away without being heard as a fade.
public nonisolated enum ClipEdges {
    /// Long enough to take the edge off a start, short enough to keep a consonant's attack.
    public static let fadeInSeconds = 0.004
    /// A clip's last 20 ms: in the room left after the speech when there is any, and otherwise
    /// the difference between a word that stops and one that clicks.
    public static let fadeOutSeconds = 0.02

    /// Fades the start in and the end out, in place (a raised cosine: no corner at either end).
    public static func ease(_ samples: UnsafeMutableBufferPointer<Float>, sampleRate: Double) {
        let n = samples.count
        guard n > 1, sampleRate > 0 else { return }
        let fadeIn = min(n / 2, Int(sampleRate * fadeInSeconds)), fadeOut = min(n / 2, Int(sampleRate * fadeOutSeconds))
        for i in 0..<fadeIn { samples[i] *= curve(Float(i) / Float(fadeIn)) }
        for i in 0..<fadeOut { samples[n - 1 - i] *= curve(Float(i) / Float(fadeOut)) }
    }

    /// 0 at 0, 1 at 1, level at both.
    static func curve(_ x: Float) -> Float { 0.5 - 0.5 * cos(.pi * x) }

    // MARK: Sped-up copies

    /// Silence put after a clip before it's stretched. Apple's stretch stops 60–115 ms short of
    /// the end of what it's given, mid-wave: with nothing after the last word, that was the
    /// word's tail, gone, and a click in its place. With this after it, what's lost is silence.
    public static let stretchPadding = 0.5
    /// The most a sped-up copy may run past its exact length to finish its last sound.
    static let stretchOverrun = 0.25
    /// Below this (−80 dBFS) the stretched padding counts as silence.
    static let stretchSilence: Float = 0.0001

    /// How much of a stretched clip to keep. `output` is a clip of `sourceFrames` samples with
    /// `stretchPadding` after it, played `rate` times as fast: the clip's own length at that
    /// speed, or a little more where its last sound runs over (the stretch smears a sound's end
    /// by a few milliseconds), and none of the padding beyond that.
    public static func stretchedLength(of output: UnsafeBufferPointer<Float>, sourceFrames: Int, rate: Double, sampleRate: Double) -> Int {
        guard rate > 0 else { return output.count }
        let wanted = Int((Double(sourceFrames) / rate).rounded())
        var last = min(output.count, wanted + Int(sampleRate * stretchOverrun)) - 1
        while last >= wanted, abs(output[last]) < stretchSilence { last -= 1 }
        return min(output.count, max(wanted, last + 1))
    }
}
