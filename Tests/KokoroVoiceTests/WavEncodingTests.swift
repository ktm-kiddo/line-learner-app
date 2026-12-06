import AVFoundation
import Foundation
import Testing
@testable import KokoroVoice

/// Breeze's clips arrive as 32-bit float WAV (what its Python worker writes) and are kept compressed.
struct WavEncodingTests {
    @Test(arguments: [24_000.0, 44_100.0])
    func aFloatWavIsKeptCompressedAtItsLength(sampleRate: Double) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frames = AVAudioFrameCount(sampleRate * 3)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = 0.3 * sin(Float(i) * 2 * .pi * 220 / Float(sampleRate)) }
        let wav = folder.appendingPathComponent("line.wav")
        let file = try AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                                                              AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true])
        try file.write(from: buffer)
        file.close()

        let clip = folder.appendingPathComponent("line.caf")
        try ClipEncoding.encode(wav, to: clip)
        let out = try AVAudioFile(forReading: clip)
        #expect(!ClipEncoding.isUncompressed(clip))
        #expect(out.fileFormat.sampleRate == sampleRate)
        #expect(abs(Double(out.length) / sampleRate - 3) < 0.05, "\(Double(out.length) / sampleRate) s")
        let before = try FileManager.default.attributesOfItem(atPath: wav.path)[.size] as! Int
        let after = try FileManager.default.attributesOfItem(atPath: clip.path)[.size] as! Int
        #expect(after * 10 < before, "\(before) → \(after) bytes")
        // Still the same sound: the tone is there at its level.
        let read = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: AVAudioFrameCount(out.length))!
        try out.read(into: read)
        let peak = (0..<Int(read.frameLength)).reduce(Float(0)) { max($0, abs(read.floatChannelData![0][$1])) }
        #expect(abs(peak - 0.3) < 0.05, "peak \(peak)")
    }
}
