import AVFoundation
import Foundation
import Testing
@testable import LineLearnerMobile

/// Sped-up copies of clips: compressed, at the clip's own sample rate, and the right length.
struct SpeedCopyTests {
    @Test func aSpedUpCopyIsCompressedAtTheClipsRate() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Two seconds at Kokoro's 24 kHz, stored as AAC (as clips now are).
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        buffer.frameLength = 48_000
        for i in 0..<48_000 { buffer.floatChannelData![0][i] = 0.3 * sin(Float(i) * 2 * .pi * 200 / 24_000) }
        let source = folder.appendingPathComponent("clip.caf")
        let file = try AVAudioFile(forWriting: source, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000,
                                                                 AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
        try file.write(from: buffer)
        file.close()

        let sped = folder.appendingPathComponent("clip@1.25.caf")
        try await AudioEffects.stretch(source, to: sped, rate: 1.25)
        let out = try AVAudioFile(forReading: sped)
        #expect(out.fileFormat.sampleRate == 24_000)
        #expect((out.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value == kAudioFormatMPEG4AAC)
        let seconds = Double(out.length) / out.fileFormat.sampleRate
        #expect(abs(seconds - 1.6) < 0.05, "\(seconds) s")
        let bytes = try FileManager.default.attributesOfItem(atPath: sped.path)[.size] as? Int ?? .max
        #expect(bytes < 15_000) // was 1.6 s × 192 KB/s ≈ 300 KB as 48 kHz float
    }

    /// The stretch stops short of the end of what it's given. A line that ends on sound, as
    /// generated voices' lines do, used to lose its last tenth of a second and stop on a click.
    @Test func aSpedUpCopyKeepsTheEndOfTheLastWord() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A tone that gets steadily louder, right up to the last sample: its loudness says how
        // far into the clip a moment is.
        let rate = 24_000.0, frames = 48_000
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            buffer.floatChannelData![0][i] = (0.1 + 0.8 * Float(i) / Float(frames)) * sin(Float(i) * 2 * .pi * 1_000 / Float(rate))
        }
        let source = folder.appendingPathComponent("clip.caf")
        let file = try AVAudioFile(forWriting: source, settings: format.settings)
        try file.write(from: buffer)
        file.close()

        for speed in [1.15, 1.3, 2.0] {
            let sped = folder.appendingPathComponent("clip@\(speed).caf")
            try await AudioEffects.stretch(source, to: sped, rate: speed)
            let out = try #require(AudioEffects.read(sped))
            let samples = UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))
            // The loudest 5 ms: the tone's amplitude there, so how far into the clip the copy got.
            let window = 120
            var loudest: Float = 0
            for start in stride(from: 0, to: samples.count - window, by: window) {
                var sum: Float = 0
                for i in start..<(start + window) { sum += samples[i] * samples[i] }
                loudest = max(loudest, (sum / Float(window)).squareRoot() * Float(2).squareRoot())
            }
            let reached = Double((loudest - 0.1) / 0.8) * 2
            #expect(reached > 1.95, "at \(speed)× the copy stops \(Int((2 - reached) * 1000)) ms before the end")
            // And it's still the clip's length at that speed, give or take the last sound's ring.
            let seconds = Double(out.frameLength) / rate
            #expect(seconds > 2 / speed - 0.01 && seconds < 2 / speed + 0.26, "\(seconds) s at \(speed)×")
        }
    }
}
