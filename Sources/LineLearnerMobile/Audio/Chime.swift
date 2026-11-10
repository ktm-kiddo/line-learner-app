import AVFoundation
import Foundation

/// Short UI sounds: a soft cue that it's your turn, a gentle "got it", a low "try again".
///
/// The Mac plays its named system sounds; iOS has none an app may play at media volume, so these
/// are tiny tones made here, played through the rehearsal's audio session.
enum Chime {
    static func yourTurn() { play(yourTurnSound) }
    static func lineComplete() { play(completeSound) }
    static func tryAgain() { play(tryAgainSound) }

    private static let yourTurnSound = tone([1046.5], length: 0.18, volume: 0.35)
    private static let completeSound = tone([784, 1174.7], length: 0.11, volume: 0.3)
    private static let tryAgainSound = tone([392, 311.1], length: 0.16, volume: 0.35)
    private static var player: AVAudioPlayer?

    private static func play(_ sound: Data) {
        player = try? AVAudioPlayer(data: sound)
        player?.play()
    }

    /// Notes one after another, each a sine with a soft attack and a bell-like decay, as a WAV.
    static func tone(_ notes: [Double], length: Double, volume: Double) -> Data {
        let rate = 44_100.0
        let perNote = Int(rate * length)
        var samples: [Int16] = []
        samples.reserveCapacity(perNote * notes.count)
        for frequency in notes {
            for i in 0..<perNote {
                let t = Double(i) / rate
                let envelope = min(1, t / 0.005) * exp(-t * 18)
                samples.append(Int16(max(-1, min(1, sin(2 * .pi * frequency * t) * envelope * volume)) * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        for sample in samples { append(sample) }
        return data
    }
}
