import AVFoundation
import LineLearnerCore
import KokoroVoice
import Foundation

/// Offline audio conversion with optional pitch shift (for voices that ignore pitch) and
/// speed change (via `stretch`).
nonisolated enum AudioEffects {
    @concurrent
    static func convert(_ source: URL, to destination: URL, pitch: Double, rate: Double = 1) async throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let output = try AVAudioFile(forWriting: destination, settings: format.settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        let rate = min(4, max(0.25, rate))
        // Speed goes through the offline spectral stretch; the time-pitch unit below only shifts pitch.
        if abs(rate - 1) > 0.01 {
            let pitched = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
            defer { try? FileManager.default.removeItem(at: pitched) }
            try await convert(source, to: pitched, pitch: pitch, rate: 1)
            try await stretch(pitched, to: destination, rate: rate)
            return
        }
        guard abs(pitch - 1) > 0.01 else {
            // Straight copy.
            let frames = AVAudioFrameCount(input.length)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
            try input.read(into: buffer)
            try output.write(from: buffer)
            return
        }

        // Pitch/speed change in an offline engine: player → time-pitch → output, rendered manually.
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let shifter = AVAudioUnitTimePitch()
        shifter.pitch = Float(1200 * log2(min(2, max(0.5, pitch)))) // cents
        shifter.overlap = 32 // most overlap = smoothest pitch shift (the default is 8)
        engine.attach(player)
        engine.attach(shifter)
        engine.connect(player, to: shifter, format: format)
        engine.connect(shifter, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        // Queued without waiting: the async form returns only once the file has played, which in
        // manual rendering is after the loop below, so awaiting it here would never finish.
        schedule(input, on: player)
        player.play()

        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else { return }
        // Render the length of the source plus a short tail for the effect to flush.
        let total = input.length + AVAudioFramePosition(format.sampleRate * 0.15)
        while engine.manualRenderingSampleTime < total {
            let remaining = AVAudioFrameCount(total - engine.manualRenderingSampleTime)
            let status = try engine.renderOffline(min(buffer.frameCapacity, remaining), to: buffer)
            guard status == .success else { break }
            try output.write(from: buffer)
        }
        player.stop()
        engine.stop()
    }

    private static func schedule(_ file: AVAudioFile, on player: AVAudioPlayerNode) {
        player.scheduleFile(file, at: nil, completionHandler: nil)
    }
}

nonisolated extension AudioEffects {
    /// Decodes several audio files' bytes (mp3 or wav) and joins them, in order, into one WAV.
    @concurrent
    static func join(_ parts: [Data], to destination: URL) async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("lljoin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        var output: AVAudioFile?
        for (i, data) in parts.enumerated() {
            let file = scratch.appendingPathComponent("\(i).\(AudioData.sniff(data) == .wav ? "wav" : "mp3")")
            try data.write(to: file)
            let input = try AVAudioFile(forReading: file)
            let format = input.processingFormat
            if output == nil {
                output = try AVAudioFile(forWriting: destination, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            }
            // Parts at different sample rates would play at the wrong speed: fail rather than cache that.
            if let output, format.sampleRate != output.processingFormat.sampleRate {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "The voice returned mismatched audio. Try again."])
            }
            guard let output, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)) else { continue }
            try input.read(into: buffer)
            try output.write(from: buffer)
        }
    }
}

nonisolated extension AudioEffects {
    /// Gain (linear) that brings a clip's speech to a common loudness, so voices from different
    /// providers sit at the same level. Measures only the voiced part, and never pushes peaks
    /// past −0.5 dBFS.
    static func levelingGain(for buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 1 }
        let n = Int(buffer.frameLength)
        var peak: Float = 0
        for i in 0..<n { peak = max(peak, abs(data[i])) }
        guard peak > 0.001 else { return 1 }
        // RMS over 20 ms windows that are at least a tenth as loud as the loudest: speech, not pauses.
        let window = max(1, Int(buffer.format.sampleRate * 0.02))
        var energies: [Float] = []
        var i = 0
        while i + window <= n {
            var e: Float = 0
            for j in i..<(i + window) { e += data[j] * data[j] }
            energies.append(e / Float(window))
            i += window
        }
        guard let loudest = energies.max(), loudest > 0 else { return 1 }
        let voiced = energies.filter { $0 > loudest * 0.01 }
        let rms = sqrt(voiced.reduce(0, +) / Float(max(1, voiced.count)))
        let target: Float = 0.1 // −20 dBFS speech level
        let gain = min(target / max(rms, 1e-5), 0.944 / peak)
        return min(4, max(0.25, gain)) // ±12 dB at most
    }

    /// Where speech starts and ends in a clip, keeping a hair of room (30 ms before, 90 ms after)
    /// so no consonant or breath is clipped. Voices pad 0.1–0.5 s of silence around each line;
    /// between two speakers that's dead air.
    static func speechBounds(for buffer: AVAudioPCMBuffer) -> Range<AVAudioFramePosition> {
        let n = Int(buffer.frameLength)
        guard let data = buffer.floatChannelData?[0], n > 0 else { return 0..<AVAudioFramePosition(n) }
        var peak: Float = 0
        for i in 0..<n { peak = max(peak, abs(data[i])) }
        guard peak > 0.001 else { return 0..<AVAudioFramePosition(n) }
        let threshold = max(0.004, peak * 0.02)
        var first = 0
        while first < n, abs(data[first]) < threshold { first += 1 }
        let rate = buffer.format.sampleRate
        // Ends with the speech itself: a click or crunch some voices leave after the line isn't played.
        let last = max(first, SpeechTail.end(of: UnsafeBufferPointer(start: data, count: n), sampleRate: rate, threshold: threshold) - 1)
        let start = max(0, first - Int(rate * 0.03))
        let end = min(n, last + 1 + Int(rate * 0.09))
        return end > start ? AVAudioFramePosition(start)..<AVAudioFramePosition(end) : 0..<AVAudioFramePosition(n)
    }

    /// Leveling gain and speech bounds for a clip file, in one read.
    static func analyse(_ url: URL) -> (gain: Float, speech: Range<AVAudioFramePosition>)? {
        guard let buffer = read(url) else { return nil }
        return (levelingGain(for: buffer), speechBounds(for: buffer))
    }

    /// A whole clip, decoded into memory (its processing format).
    static func read(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil else { return nil }
        return buffer
    }

    /// The part of a clip that's played (`range`, or all of it), as a buffer of its own with its
    /// ends eased (`ClipEdges`): a clip that stops while its sound is still going otherwise
    /// ends on a click.
    static func eased(_ buffer: AVAudioPCMBuffer, range: Range<AVAudioFramePosition>? = nil) -> AVAudioPCMBuffer? {
        var lo = 0, hi = Int(buffer.frameLength)
        if let range, range.count > 0, range.lowerBound >= 0, range.upperBound <= AVAudioFramePosition(hi) {
            lo = Int(range.lowerBound)
            hi = Int(range.upperBound)
        }
        guard hi > lo, let data = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(hi - lo)), let part = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(hi - lo)
        for channel in 0..<Int(buffer.format.channelCount) {
            part[channel].update(from: data[channel] + lo, count: hi - lo)
            ClipEdges.ease(UnsafeMutableBufferPointer(start: part[channel], count: hi - lo), sampleRate: buffer.format.sampleRate)
        }
        return out
    }
}

nonisolated extension AudioEffects {
    /// Changes speed without changing pitch, offline, with Apple's highest-quality ("spectral")
    /// time-stretch. Far cleaner than stretching live during playback, which is what made sped-up
    /// rehearsals sound warbly. Output: a compressed clip (`ClipEncoding`), mono, at the
    /// source's sample rate (there's nothing above it to keep).
    @concurrent
    static func stretch(_ source: URL, to destination: URL, rate: Double) async throws {
        let rate = min(4, max(0.25, rate))
        // Stretched from uncompressed audio (a compressed track comes out too long: `ClipEncoding.decode`)
        // with silence after it: the stretch stops short of the end of what it's given, which
        // used to be the end of the last word (`ClipEdges.stretchPadding`).
        let decoded = FileManager.default.temporaryDirectory.appendingPathComponent("stretch-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: decoded) }
        let sourceFrames = try ClipEncoding.decode(source, to: decoded, padding: ClipEdges.stretchPadding)
        let asset = AVURLAsset(url: decoded)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw CocoaError(.fileReadCorruptFile) }
        let duration = try await asset.load(.duration)
        let sampleRate = (try? AVAudioFile(forReading: decoded))?.fileFormat.sampleRate ?? 48_000
        let composition = AVMutableComposition()
        guard let scaled = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
        let range = CMTimeRange(start: .zero, duration: duration)
        try scaled.insertTimeRange(range, of: track, at: .zero)
        scaled.scaleTimeRange(range, toDuration: CMTimeMultiplyByFloat64(duration, multiplier: 1 / rate))

        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [scaled], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
        ])
        output.audioTimePitchAlgorithm = .spectral
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: true)!
        var samples: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            let frames = CMSampleBufferGetNumSamples(sample)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { continue }
            buffer.frameLength = AVAudioFrameCount(frames)
            CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            if let data = buffer.floatChannelData?[0] { samples.append(contentsOf: UnsafeBufferPointer(start: data, count: frames)) }
        }
        guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        // The clip at its new speed, through the end of its last sound, without the padding.
        let kept = samples.withUnsafeBufferPointer { ClipEdges.stretchedLength(of: $0, sourceFrames: sourceFrames, rate: rate, sampleRate: sampleRate) }
        guard kept > 0, let clip = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(kept)), let data = clip.floatChannelData?[0] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        clip.frameLength = AVAudioFrameCount(kept)
        samples.withUnsafeBufferPointer { data.update(from: $0.baseAddress!, count: kept) }
        let temp = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: temp) } // gone already on success (moved)
        try ClipEncoding.write(clip, to: temp)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
    }
}
