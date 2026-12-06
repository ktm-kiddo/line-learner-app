import AVFoundation
import Foundation

/// How clips are stored: AAC in a CAF file, at the sample rate they were made at.
///
/// Clips used to be kept as 32-bit float PCM, which is about 6 MB a minute for Kokoro's 24 kHz
/// and twice that for sped-up copies; a play's worth came to a gigabyte on a phone. A single voice
/// at 48–64 kbps AAC sounds the same and takes about a fifteenth of that. The files keep their
/// `.caf` names, so cache keys, packages and clip indexes don't change: only what's inside does.
public enum ClipEncoding {
    /// Bits per second for one channel of speech: 48 kbps up to 24 kHz (Kokoro, Apple's voices),
    /// 64 kbps above (recordings, 44.1/48 kHz voices).
    public static func bitRate(sampleRate: Double, channels: AVAudioChannelCount = 1) -> Int {
        (sampleRate <= 24_000 ? 48_000 : 64_000) * Int(max(1, channels))
    }

    /// `AVAudioFile` settings for writing a clip in this format.
    public static func settings(sampleRate: Double, channels: AVAudioChannelCount = 1) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
         AVEncoderBitRateKey: bitRate(sampleRate: sampleRate, channels: channels),
         AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Constant]
    }

    /// Opens a clip for writing in this format; buffers written to it are in `format`
    /// (any PCM format at the clip's sample rate). Call `finish` once it's written.
    public static func create(_ url: URL, format: AVAudioFormat) throws -> AVAudioFile {
        try AVAudioFile(forWriting: url, settings: settings(sampleRate: format.sampleRate, channels: format.channelCount),
                        commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }

    /// Closes a clip made with `create` and drops the padding the writer leaves in it.
    public static func finish(_ file: AVAudioFile) throws {
        let url = file.url
        file.close()
        try removePadding(url)
    }

    /// Writes a whole buffer as a clip.
    public static func write(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let file = try create(url, format: buffer.format)
        if buffer.frameLength > 0 { try file.write(from: buffer) }
        try finish(file)
    }

    /// Whether a file holds uncompressed audio (a clip made before this format, or by a writer
    /// that doesn't use it).
    public static func isUncompressed(_ url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url) else { return false }
        return (file.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value == kAudioFormatLinearPCM
    }

    /// Encodes `source` into a clip at `destination` (a CAF; written whole, or not at all).
    public static func encode(_ source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".encode-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: temp) }
        let output = try create(temp, format: format)
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw CocoaError(.fileWriteUnknown) }
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: min(chunk, AVAudioFrameCount(input.length - input.framePosition)))
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
        }
        try finish(output)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
    }

    /// Decodes a clip to an uncompressed CAF, with `padding` seconds of silence after it, and
    /// returns the clip's own length in frames. For time-stretching: a composition that scales a
    /// compressed track comes out about 2,000 frames too long (the encoder's priming, scaled
    /// with it), where the same audio uncompressed comes out exact; and the stretch needs
    /// something after the clip to stop short in (`ClipEdges.stretchPadding`).
    @discardableResult
    public static func decode(_ source: URL, to destination: URL, padding: Double = 0) throws -> Int {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let output = try AVAudioFile(forWriting: destination, settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw CocoaError(.fileWriteUnknown) }
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: min(chunk, AVAudioFrameCount(input.length - input.framePosition)))
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
        }
        let silence = AVAudioFrameCount(max(0, padding) * format.sampleRate)
        if silence > 0, let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: silence) {
            quiet.frameLength = silence // a new buffer is zeroed
            try output.write(from: quiet)
        }
        output.close()
        return Int(input.length)
    }

    /// Re-encodes an uncompressed CAF clip in place. Anyone already playing it keeps the old copy
    /// until they let go of it; anyone opening it after gets the new one. Returns whether it
    /// changed. Other file types (mp3, wav) are left alone: a different format would need a
    /// different name.
    @discardableResult
    public static func compress(_ url: URL) throws -> Bool {
        guard url.pathExtension.lowercased() == "caf", isUncompressed(url) else { return false }
        try encode(url, to: url)
        return true
    }

    /// Compresses every uncompressed clip in some folders (clips made by an earlier version),
    /// returning the bytes saved. Only finished clips, named by their hash (and speed), are
    /// touched, never a file still being written; files that can't be read are left as they are.
    @discardableResult
    public static func compressAll(in directories: [URL]) -> Int64 {
        var saved: Int64 = 0
        for directory in directories {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for file in files where file.lastPathComponent.wholeMatch(of: #/[0-9a-f]{40}(@[0-9.]+)?\.caf/#) != nil {
                if Task.isCancelled { return saved }
                let before = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard (try? compress(file)) == true else { continue }
                let after = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? before
                saved += Int64(before - after)
            }
        }
        return saved
    }

    /// The CAF writer reserves room (16 KB, or about 4 KB) in a `free` chunk in case the packet
    /// table grows; for a line of a few seconds that's more than the audio. A finished file has
    /// no use for it, and readers skip chunks they don't need, so it's cut out.
    static func removePadding(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        guard data.count >= 8, data.prefix(4) == Data("caff".utf8) else { return }
        var kept = Data(data.prefix(8))
        var offset = 8
        var removed = false
        while offset + 12 <= data.count {
            let type = data[offset..<(offset + 4)]
            let size = data[(offset + 4)..<(offset + 12)].reduce(Int64(0)) { $0 << 8 | Int64($1) }
            // A size of -1 means "to the end of the file" (only ever the data chunk, which is last).
            let end = size < 0 ? data.count : offset + 12 + Int(size)
            guard end <= data.count else { return } // not a shape to touch
            if type == Data("free".utf8) { removed = true } else { kept.append(data[offset..<end]) }
            offset = end
        }
        guard removed, offset == data.count else { return }
        try kept.write(to: url, options: .atomic)
    }
}
