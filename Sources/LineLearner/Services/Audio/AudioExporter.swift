import AVFoundation
import Foundation
import LineLearnerCore

/// Exports rehearsal audio. It reuses the rehearsal planner and the voice cache, so an export
/// is exactly what Listen mode would play, and anything already heard is free to export.
enum AudioExporter {
    enum Kind: String, CaseIterable, Identifiable, Codable {
        case readThrough, rehearsalTrack, cueTrack
        var id: String { rawValue }
        var title: String {
            switch self {
            case .readThrough: "Full read-through"
            case .rehearsalTrack: "Rehearsal track"
            case .cueTrack: "Cue track"
            }
        }
        var detail: String {
            switch self {
            case .readThrough: "Every line, every voice. Great for learning the story on the bus."
            case .rehearsalTrack: "Your lines become silent gaps sized to fit, so you can say them along with headphones."
            case .cueTrack: "Only the cue before each of your lines, then a gap. The fastest way to drill."
            }
        }
        var symbol: String {
            switch self {
            case .readThrough: "text.book.closed"
            case .rehearsalTrack: "person.wave.2"
            case .cueTrack: "bolt.horizontal"
            }
        }
    }

    /// AAC is small enough to send to a phone; WAV is lossless, an exact copy of what plays in the app.
    enum Format: String, CaseIterable, Identifiable, Codable {
        case aac, wav
        var id: String { rawValue }
        var title: String { self == .aac ? "High-quality AAC (.m4a)" : "Lossless WAV (.wav)" }
        var fileExtension: String { self == .aac ? "m4a" : "wav" }
    }

    /// Everything about an export except which script and which part of it. Saved between exports.
    struct Options: Codable, Equatable {
        var kind: Kind = .readThrough
        var format: Format = .aac
        var includeDirections = true
        var readSceneHeadings = false
        /// Blocks to export; nil for the whole script. Never saved: it belongs to one script.
        var range: Range<Int>?
        /// Playback speed, as the speed menu sets it (voices stretched in top quality, gaps scaled).
        var speed = 1.0
        var lineGap = 0.35
        var levelVoices = true
        var pauseScale = 1.0
        var trimSilence = true
        /// Rehearsal and cue tracks: the silence left for your lines, as a share of the time they take to say.
        var myLineTime = 1.0
        /// Cue track: how much of each cue plays (0 = the whole line).
        var cueWords = 0
        /// A soft tone just before each of your lines, in rehearsal and cue tracks.
        var toneBeforeMyLines = false
        /// Each character at their own place left to right (narrator in the middle), so voices are easy to tell apart.
        var stereo = false

        enum CodingKeys: String, CodingKey {
            case kind, format, includeDirections, readSceneHeadings, speed, lineGap, levelVoices, pauseScale, trimSilence,
                 myLineTime, cueWords, toneBeforeMyLines, stereo
        }

        init(kind: Kind = .readThrough, format: Format = .aac) {
            self.kind = kind
            self.format = format
        }

        /// Settings added later fall back to their defaults, so an older saved export still loads.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Options()
            kind = (try? c.decode(Kind.self, forKey: .kind)) ?? d.kind
            format = (try? c.decode(Format.self, forKey: .format)) ?? d.format
            includeDirections = (try? c.decode(Bool.self, forKey: .includeDirections)) ?? d.includeDirections
            readSceneHeadings = (try? c.decode(Bool.self, forKey: .readSceneHeadings)) ?? d.readSceneHeadings
            speed = (try? c.decode(Double.self, forKey: .speed)) ?? d.speed
            lineGap = (try? c.decode(Double.self, forKey: .lineGap)) ?? d.lineGap
            levelVoices = (try? c.decode(Bool.self, forKey: .levelVoices)) ?? d.levelVoices
            pauseScale = (try? c.decode(Double.self, forKey: .pauseScale)) ?? d.pauseScale
            trimSilence = (try? c.decode(Bool.self, forKey: .trimSilence)) ?? d.trimSilence
            myLineTime = (try? c.decode(Double.self, forKey: .myLineTime)) ?? d.myLineTime
            cueWords = (try? c.decode(Int.self, forKey: .cueWords)) ?? d.cueWords
            toneBeforeMyLines = (try? c.decode(Bool.self, forKey: .toneBeforeMyLines)) ?? d.toneBeforeMyLines
            stereo = (try? c.decode(Bool.self, forKey: .stereo)) ?? d.stereo
        }

        /// Timing and sound as rehearsals play them, so an export sounds like the app.
        mutating func matchPlayback(_ settings: AppSettings) {
            speed = settings.playbackRate
            lineGap = settings.lineGap
            pauseScale = settings.pauseScale
            levelVoices = settings.levelVoices
            trimSilence = settings.trimSilence
            includeDirections = settings.readStageDirections
            readSceneHeadings = settings.readSceneHeadings
        }

        private static let defaultsKey = "audioExportOptions"

        /// The last export's settings, or the playback settings the first time.
        static func saved(matching settings: AppSettings) -> Options {
            if let data = UserDefaults.standard.data(forKey: defaultsKey), let saved = try? JSONDecoder().decode(Options.self, from: data) {
                return saved
            }
            var options = Options()
            options.matchPlayback(settings)
            return options
        }

        func save() {
            if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
        }
    }

    enum ExportError: LocalizedError {
        case nothingToExport
        var errorDescription: String? { "Nothing to export — choose your character first." }
    }

    /// One voice in the mix, placed left (−1) to right (+1).
    struct Voice: Sendable {
        var url: URL
        var pan: Float = 0
    }

    enum Piece: Sendable {
        /// Voices speaking together: one for most lines, several for an ensemble line.
        case voices([Voice])
        case silence(Double)
        /// The soft "your line" tone.
        case tone
    }

    /// The rehearsal plan an export follows: exactly what Listen or Perform would play.
    static func steps(for script: Script, options: Options) -> [RehearsalStep] {
        var plan = RehearsalOptions()
        plan.myCharacters = script.myCharacterIDs
        plan.readStageDirections = options.includeDirections
        plan.readSceneHeadings = options.readSceneHeadings
        switch options.kind {
        case .readThrough:
            plan.mode = .listen
        case .rehearsalTrack:
            plan.mode = .listen
            plan.silenceMyLinesInListen = true
        case .cueTrack:
            plan.mode = .perform
            plan.cueStyle = .cuesOnly(lastWords: options.cueWords)
        }
        return RehearsalPlanner.steps(for: script, options: plan, blockRange: options.range)
    }

    /// Roughly how long the exported file will run, before anything is rendered.
    static func estimatedDuration(of script: Script, options: Options) -> Double {
        let steps = steps(for: script, options: options)
        var seconds = 0.0
        for step in steps {
            switch step.action {
            case .speak(_, let text, _):
                // Voices speak a little faster than the actor's estimate, with no breathing room once trimmed.
                let words = Double(text.split(whereSeparator: \.isWhitespace).count)
                seconds += (0.25 + words / 3.1) / options.speed + options.lineGap / options.speed
            case .pause(let s):
                seconds += s * options.pauseScale / options.speed
            case .gap, .perform:
                seconds += myLineSilence(step, in: script, options: options) + options.lineGap / options.speed
            }
        }
        return seconds
    }

    /// The silence left for one of your lines.
    private static func myLineSilence(_ step: RehearsalStep, in script: Script, options: Options) -> Double {
        let seconds: Double = switch step.action {
        case .gap(let s): s
        default: RehearsalPlanner.estimatedDuration(of: script.blocks.first { $0.id == step.blockID }?.spokenText ?? "") + 0.5
        }
        return seconds * options.myLineTime / options.speed
    }

    /// Where each character stands, left to right: the busiest nearest the middle, alternating
    /// sides, so a two-hander is a clear left/right conversation. The narrator stays centred.
    static func stagePositions(for script: Script) -> [UUID: Float] {
        let spots: [Float] = [-0.35, 0.35, -0.7, 0.7, -0.15, 0.15, -0.55, 0.55]
        let cast = script.characters.filter(\.isIndividual).sorted { script.lineCount(for: $0.id) > script.lineCount(for: $1.id) }
        var positions: [UUID: Float] = [:]
        for (i, role) in cast.enumerated() { positions[role.id] = spots[i % spots.count] }
        return positions
    }

    /// Resolves all audio (rendering what isn't cached), then mixes it into one file (`options.format`).
    static func export(
        script: Script,
        options: Options,
        voices: VoiceService,
        to destination: URL,
        progress: @escaping (String, Double) -> Void
    ) async throws {
        let steps = steps(for: script, options: options)
        guard !steps.isEmpty else { throw ExportError.nothingToExport }
        let speed = min(2, max(0.5, options.speed))
        let positions = options.stereo ? stagePositions(for: script) : [:]

        var pieces: [Piece] = []
        for (i, step) in steps.enumerated() {
            try Task.checkCancellation()
            progress("Rendering line \(i + 1) of \(steps.count)…", Double(i) / Double(steps.count) * 0.85)
            switch step.action {
            case .speak(let who, let text, let direction):
                let requests = voices.requests(for: who, text: text, direction: direction, in: script)
                var parts: [Voice] = []
                for (n, request) in requests.enumerated() {
                    // Speed is applied offline in top quality, sharing the copies rehearsals use;
                    // cloud voices' own speed rides along with it, as at playback.
                    let url = try await voices.playable(try await voices.clip(for: request), rate: request.playbackRate * speed)
                    let pan: Float = switch who {
                    case .narrator: 0
                    // An ensemble spreads its voices around the group's place.
                    case .character(let id) where requests.count > 1: (positions[id] ?? 0) * 0.5 + (Float(n) - Float(requests.count - 1) / 2) * 0.5
                    case .character(let id): positions[id] ?? 0
                    }
                    parts.append(Voice(url: url, pan: options.stereo ? max(-1, min(1, pan)) : 0))
                }
                if !parts.isEmpty { pieces.append(.voices(parts)) }
            case .gap, .perform:
                if options.toneBeforeMyLines { pieces += [.tone, .silence(0.15)] }
                pieces.append(.silence(myLineSilence(step, in: script, options: options)))
            case .pause(let seconds):
                pieces.append(.silence(seconds * options.pauseScale / speed))
                continue // the pause is the gap
            }
            pieces.append(.silence(options.lineGap / speed))
        }
        progress("Mixing…", 0.9)
        try await mix(pieces, format: options.format, level: options.levelVoices, trim: options.trimSilence, stereo: options.stereo, to: destination)
        progress("Done", 1)
    }

    /// Mixes into a hidden file beside the destination and only then replaces it, so a failed or
    /// cancelled export never leaves a truncated file, or destroys the one being replaced.
    @concurrent
    nonisolated static func mix(_ pieces: [Piece], format fileFormat: Format = .aac, level: Bool = true, trim: Bool = true, stereo: Bool = false,
                                to destination: URL) async throws {
        let working = destination.deletingLastPathComponent().appendingPathComponent(".linelearner-\(UUID().uuidString).\(destination.pathExtension)")
        do {
            try render(pieces, format: fileFormat, level: level, trim: trim, stereo: stereo, to: working)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: working)
            } else {
                try FileManager.default.moveItem(at: working, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: working)
            throw error
        }
    }

    nonisolated private static func render(_ pieces: [Piece], format fileFormat: Format, level: Bool, trim: Bool, stereo: Bool, to destination: URL) throws {
        // Voices are mono and rendered at 22–48 kHz; 48 kHz keeps every one of them intact.
        let sampleRate = 48_000.0
        let channels: AVAudioChannelCount = stereo ? 2 : 1
        let mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let settings: [String: Any] = switch fileFormat {
        case .aac: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            // Well above transparent for speech, so the re-encode is inaudible.
            AVEncoderBitRateKey: stereo ? 320_000 : 256_000,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue,
        ]
        case .wav: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        }
        let output = try AVAudioFile(forWriting: destination, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        /// Writes one stretch of audio: the same samples to both sides, or a separate right side.
        func write(_ left: [Float], _ right: [Float]? = nil) throws {
            guard !left.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)),
                  let data = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(left.count)
            left.withUnsafeBufferPointer { memcpy(data[0], $0.baseAddress!, left.count * MemoryLayout<Float>.size) }
            if stereo {
                (right ?? left).withUnsafeBufferPointer { memcpy(data[1], $0.baseAddress!, left.count * MemoryLayout<Float>.size) }
            }
            try output.write(from: buffer)
        }

        for piece in pieces {
            try Task.checkCancellation()
            switch piece {
            case .silence(let seconds):
                let frames = Int(seconds * sampleRate)
                if frames > 0 { try write([Float](repeating: 0, count: frames)) }
            case .tone:
                try write(tone(sampleRate: sampleRate))
            case .voices(let voices):
                var left: [Float] = [], right: [Float] = []
                for (i, voice) in voices.enumerated() {
                    guard let samples = try monoSamples(voice.url, as: mono, level: level, trim: trim) else { continue }
                    // As at playback: a tiny stagger so a group line sounds human, each voice a little quieter.
                    let offset = Int(Double(i) * 0.06 * sampleRate)
                    let gain: Float = voices.count > 1 ? 0.75 : 1
                    // Balance pan: centred is full level on both sides, the same as a mono export.
                    let (l, r) = (gain * min(1, 1 - voice.pan), gain * min(1, 1 + voice.pan))
                    let end = offset + samples.count
                    if left.count < end {
                        left += [Float](repeating: 0, count: end - left.count)
                        right += [Float](repeating: 0, count: end - right.count)
                    }
                    for j in samples.indices {
                        left[offset + j] += samples[j] * l
                        right[offset + j] += samples[j] * r
                    }
                }
                // Voices speaking together can add up past full scale: bring the group down instead of clipping.
                let peak = max(left.lazy.map { abs($0) }.max() ?? 0, right.lazy.map { abs($0) }.max() ?? 0)
                if peak > 0.98 {
                    let scale = 0.98 / peak
                    for j in left.indices { left[j] *= scale; right[j] *= scale }
                }
                try write(left, right)
            }
        }
    }

    /// A clip as 48 kHz mono samples, trimmed and levelled as playback does.
    nonisolated private static func monoSamples(_ url: URL, as format: AVAudioFormat, level: Bool, trim: Bool) throws -> [Float]? {
        let input = try AVAudioFile(forReading: url)
        guard let converter = AVAudioConverter(from: input.processingFormat, to: format) else { return nil }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        let inFrames = AVAudioFrameCount(input.length)
        guard inFrames > 0, var inBuffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: inFrames) else { return nil }
        try input.read(into: inBuffer)
        if trim { inBuffer = trimmed(inBuffer) }
        if level, let data = inBuffer.floatChannelData {
            let gain = AudioEffects.levelingGain(for: inBuffer)
            for c in 0..<Int(inBuffer.format.channelCount) { for i in 0..<Int(inBuffer.frameLength) { data[c][i] *= gain } }
        }
        let ratio = format.sampleRate / input.processingFormat.sampleRate
        let outCapacity = AVAudioFrameCount(Double(inBuffer.frameLength) * ratio) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCapacity) else { return nil }
        let feeder = OneShotFeeder(inBuffer)
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, status in feeder.next(status) }
        if let error { throw error }
        guard let data = outBuffer.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(outBuffer.frameLength)))
    }

    /// A soft two-note chime (E6 → A5), well under speech level, faded in and out so it never clicks.
    nonisolated private static func tone(sampleRate: Double) -> [Float] {
        let notes: [(frequency: Double, seconds: Double)] = [(1318.5, 0.09), (880, 0.16)]
        var samples: [Float] = []
        for note in notes {
            let count = Int(note.seconds * sampleRate)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let envelope = min(1, t / 0.008) * exp(-t * 14)
                samples.append(Float(sin(2 * .pi * note.frequency * t) * envelope * 0.12))
            }
        }
        return samples
    }
}

/// A copy of the buffer holding just the speech (see `AudioEffects.speechBounds`).
private nonisolated func trimmed(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
    let speech = AudioEffects.speechBounds(for: buffer)
    guard speech.count < Int(buffer.frameLength), let data = buffer.floatChannelData,
          let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(speech.count)), let dest = out.floatChannelData else { return buffer }
    out.frameLength = AVAudioFrameCount(speech.count)
    for c in 0..<Int(buffer.format.channelCount) {
        memcpy(dest[c], data[c] + Int(speech.lowerBound), speech.count * MemoryLayout<Float>.size)
    }
    return out
}

/// Hands a single buffer to `AVAudioConverter`, then signals end of stream.
/// The converter calls its input block synchronously, so the box is only touched on one thread.
private nonisolated final class OneShotFeeder: @unchecked Sendable {
    private let buffer: AVAudioPCMBuffer
    private var supplied = false

    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if supplied {
            status.pointee = .endOfStream
            return nil
        }
        supplied = true
        status.pointee = .haveData
        return buffer
    }
}
