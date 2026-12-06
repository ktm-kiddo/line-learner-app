#if !os(watchOS)
import AVFoundation
import CryptoKit
import Foundation
import LineLearnerCore

/// Makes a script's audio for the Apple Watch (see `WatchAudio`): every line in the voice this
/// phone would play it in, the Mac's clip or one of the phone's own voices, as small files.
///
/// The watch can't change a clip's speed or loudness as it plays, so both are done here: each
/// clip is made at the speed its voice was cast at, brought to the common loudness, trimmed of
/// the silence around it, and saved as speech-quality AAC (about a quarter of a megabyte a minute).
final class WatchAudioMaker {
    struct Plan {
        /// Names everything that goes into the audio: the lines, and the voice for each.
        var version: String
        var lines: [WatchAudio.Line]
        var bundles: [Range<Int>]
    }

    private let voices: Voices

    init(voices: Voices) {
        self.voices = voices
    }

    func plan(for script: Script) -> Plan {
        var identity = "1"
        let lines = WatchAudio.lines(for: script).filter { line in
            let parts = voices.parts(for: line.speaker, text: line.text, direction: line.direction, in: script)
            for part in parts {
                let voice = switch part.source {
                case .file(let url): url.lastPathComponent
                case .device(_, let voiceID): voiceID
                case .kokoro(_, let voiceID, let pitch): "kokoro \(voiceID) \(pitch)"
                }
                identity += "\u{1E}" + [ClipIndex.speakerKey(line.speaker), line.text, line.direction ?? "", voice, String(part.rate)].joined(separator: "\u{1F}")
            }
            return !parts.isEmpty
        }
        return Plan(version: WatchSync.digest(Data(identity.utf8)), lines: lines, bundles: WatchAudio.bundles(of: lines))
    }

    /// One bundle of the plan, packed (`WatchAudio.Bundle`). A line that can't be voiced is left
    /// out, and the watch reads it itself.
    func bundle(_ index: Int, of plan: Plan, for script: Script) async throws -> Data {
        var files: [String: Data] = [:]
        var entries: [ClipIndex.Entry] = []
        for line in plan.lines[plan.bundles[index]] {
            try Task.checkCancellation()
            var clips: [ClipIndex.Clip] = []
            for part in voices.parts(for: line.speaker, text: line.text, direction: line.direction, in: script) {
                guard let voiced = try? await voices.file(for: part), let url = try? await voices.playable(voiced, rate: part.rate) else { break }
                let clip = await Self.clip(of: url)
                files[clip.name] = clip.data
                clips.append(.init(file: clip.name))
            }
            guard !clips.isEmpty else { continue }
            entries.append(.init(speaker: ClipIndex.speakerKey(line.speaker), text: line.text, direction: line.direction, clips: clips))
        }
        try Task.checkCancellation()
        let index = try Library.encoder.encode(entries)
        return WatchAudio.Bundle.pack([(WatchAudio.indexName, index)] + files.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    /// A clip as the watch gets it: levelled, trimmed AAC, or the file as it is if it can't be
    /// converted. Named by what it was made from (the encoder stamps each file differently), so a
    /// line sent again, or shared by two scripts, is the same file on the watch.
    @concurrent
    nonisolated static func clip(of url: URL) async -> (name: String, data: Data) {
        let source = (try? Data(contentsOf: url)) ?? Data()
        let name = String(SHA256.hash(data: Data("watch-1".utf8) + source).map { String(format: "%02x", $0) }.joined().prefix(40))
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: temp) }
        if (try? compress(url, to: temp)) != nil, let data = try? Data(contentsOf: temp), !data.isEmpty { return (name + ".m4a", data) }
        return (name + "." + url.pathExtension.lowercased(), source)
    }

    /// The speech of a clip, at the common loudness, as mono AAC.
    nonisolated static func compress(_ source: URL, to destination: URL) throws {
        guard let buffer = AudioEffects.read(source), let samples = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
        let speech = AudioEffects.speechBounds(for: buffer)
        let gain = AudioEffects.levelingGain(for: buffer)
        let rate = buffer.format.sampleRate
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(speech.count)),
              let out = mono.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        for i in 0..<speech.count { out[i] = max(-1, min(1, samples[Int(speech.lowerBound) + i] * gain)) }
        mono.frameLength = AVAudioFrameCount(speech.count)
        // The watch plays the file as it is: the ends are eased here, so it never stops on a click.
        ClipEdges.ease(UnsafeMutableBufferPointer(start: out, count: speech.count), sampleRate: rate)
        // Plenty for a voice: about what a phone call sounds like at its best.
        let file = try AVAudioFile(forWriting: destination, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: rate <= 24_000 ? 32_000 : 48_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: mono)
    }
}
#endif
