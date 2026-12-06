import AVFoundation
import Foundation
import Testing
@testable import KokoroVoice

struct ClipEncodingTests {
    private let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-encoding-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Half a second of silence, then a voice-like tone: somewhere to see whether timing survives.
    private func line(seconds: Double, rate: Double = 24_000) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let onset = Int(rate * 0.5)
        for i in 0..<Int(frames) {
            let t = Float(i) / Float(rate)
            buffer.floatChannelData![0][i] = i < onset ? 0 : 0.3 * sin(2 * .pi * 180 * t) + 0.1 * sin(2 * .pi * 1_300 * t)
        }
        return buffer
    }

    private func pcm(_ buffer: AVAudioPCMBuffer, named name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let file = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
        try file.write(from: buffer)
        return url
    }

    private func size(_ url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }

    private func read(_ url: URL) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return buffer
    }

    @Test func aClipKeepsItsLengthAndTimingAtAFractionOfTheSize() throws {
        let source = line(seconds: 3)
        let url = folder.appendingPathComponent("clip.caf")
        try ClipEncoding.write(source, to: url)
        let back = try read(url)
        #expect(!ClipEncoding.isUncompressed(url))
        #expect(back.frameLength == source.frameLength) // no encoder delay or padding left in
        var onset = 0
        while abs(back.floatChannelData![0][onset]) < 0.05 { onset += 1 }
        #expect(abs(onset - 12_000) < 48) // speech starts where it did, within 2 ms
        // 48 kbps is 6 KB a second; float PCM is 96 KB.
        #expect(size(url) < 3 * 6_000 + 1_500)
    }

    @Test func theWritersPaddingIsCutOut() throws {
        let url = folder.appendingPathComponent("short.caf")
        try ClipEncoding.write(line(seconds: 1), to: url)
        let data = try Data(contentsOf: url)
        #expect(data.range(of: Data("free".utf8)) == nil)
        #expect(size(url) < 6_000 + 1_500) // the padding alone was 16 KB
    }

    @Test func oldClipsAreCompressedInPlaceOnce() throws {
        let url = try pcm(line(seconds: 2), named: String(repeating: "a", count: 40) + ".caf")
        let before = size(url)
        #expect(ClipEncoding.isUncompressed(url))
        #expect(try ClipEncoding.compress(url))
        #expect(!ClipEncoding.isUncompressed(url))
        #expect(size(url) * 8 < before)
        #expect(try read(url).frameLength == 48_000)
        #expect(try !ClipEncoding.compress(url)) // already compressed: left alone
    }

    @Test func compressingAFolderTouchesOnlyFinishedClips() throws {
        let clip = try pcm(line(seconds: 1), named: String(repeating: "b", count: 40) + ".caf")
        let sped = try pcm(line(seconds: 1), named: String(repeating: "c", count: 40) + "@1.25.caf")
        let writing = try pcm(line(seconds: 1), named: UUID().uuidString + ".caf")
        let wav = try pcm(line(seconds: 1), named: String(repeating: "d", count: 40) + ".wav")
        let saved = ClipEncoding.compressAll(in: [folder])
        #expect(saved > 0)
        #expect(!ClipEncoding.isUncompressed(clip))
        #expect(!ClipEncoding.isUncompressed(sped))
        #expect(ClipEncoding.isUncompressed(writing))
        #expect(ClipEncoding.isUncompressed(wav))
    }

    @Test func pitchShiftedClipsAreCompressed() throws {
        let source = try pcm(line(seconds: 2), named: "plain.caf")
        let shifted = folder.appendingPathComponent("shifted.caf")
        try KokoroPitch.shift(source, to: shifted, pitch: 1.1)
        #expect(!ClipEncoding.isUncompressed(shifted))
        #expect(try read(shifted).frameLength >= 48_000)
        #expect(size(shifted) * 6 < size(source))
    }

    @Test func higherRatesGetMoreBits() {
        #expect(ClipEncoding.bitRate(sampleRate: 24_000) == 48_000)
        #expect(ClipEncoding.bitRate(sampleRate: 22_050) == 48_000)
        #expect(ClipEncoding.bitRate(sampleRate: 48_000) == 64_000)
    }
}
