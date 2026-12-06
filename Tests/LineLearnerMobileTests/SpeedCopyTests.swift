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
}
