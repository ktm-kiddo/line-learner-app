import Foundation

/// Tells a voice from the room it's in, by loudness alone.
///
/// The floor is the quietest the room has been lately: it drops at once to anything quieter and
/// creeps up slowly, so a noisy classroom doesn't count as "still talking", and the gaps between
/// words keep resetting it while someone speaks. A voice is anything well above it.
///
/// Times are seconds on any clock that only goes forward.
public struct VoiceActivity: Sendable {
    /// A voice has been heard this turn.
    public private(set) var heardSpeech = false
    /// Seconds of voice this turn.
    public private(set) var voiced = 0.0
    private var lastVoice: Double
    private var floor: Float = -50
    /// Nothing counts before this: the "your turn" chime is still ringing.
    private var opensAt: Double

    /// Decibels (0 = full scale) the floor rises each second.
    static let creep: Float = 1.2
    /// How far above the floor a voice is, and the quietest one that counts.
    static let margin: Float = 12
    static let quietest: Float = -52

    public init(at time: Double, ignoringFirst warmUp: Double = 0) {
        lastVoice = time
        opensAt = time + warmUp
    }

    /// Takes in the level of the next `duration` seconds of sound. Returns whether it was a voice.
    @discardableResult
    public mutating func hear(level: Float, at time: Double, lasting duration: Double) -> Bool {
        floor = level < floor ? level : floor + Self.creep * Float(duration)
        guard time >= opensAt, level > max(Self.quietest, floor + Self.margin) else { return false }
        heardSpeech = true
        voiced += duration
        lastVoice = time + duration
        return true
    }

    /// Seconds since a voice was last heard (or since the turn began).
    public func silence(at time: Double) -> Double {
        max(0, time - lastVoice)
    }

    /// The next line begins, with the microphone still open.
    public mutating func startNextLine(at time: Double) {
        heardSpeech = false
        voiced = 0
        lastVoice = time
    }

    /// A level as 0...1, for a meter.
    public static func meter(_ level: Float) -> Double {
        Double(max(0, min(1, (level + 55) / 45)))
    }
}
