import AVFoundation
import CryptoKit
import Foundation
import Observation
import LineLearnerCore

/// What plays for each spoken step: the clip the Mac made, from the package, or, for lines that
/// came without audio (a plain script, or narration the Mac never rendered), one of this
/// phone's own voices, rendered to a file the same way so playback is the same either way.
@Observable
final class Voices {
    /// One voice of a spoken step (an ensemble line has several).
    struct Part: Hashable {
        enum Source: Hashable {
            /// Audio from the Mac.
            case file(URL)
            /// Words for one of this phone's voices.
            case device(text: String, voiceID: String)
        }
        var source: Source
        /// Speed to play at, for Mac voices whose speed isn't rendered into the file.
        var rate: Double = 1
    }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored let spokenDirectory: URL
    @ObservationIgnored let speedDirectory: URL
    @ObservationIgnored private var inflight: [String: Task<URL, Error>] = [:]
    @ObservationIgnored private var stretching: [String: Task<URL, Error>] = [:]
    /// Listing the system's voices is slow (a good part of a second), and casting asks per line.
    @ObservationIgnored private var available: (language: String, voices: DeviceVoice.Available)?

    init(library: Library, settings: Settings, cacheDirectory: URL? = nil) {
        self.library = library
        self.settings = settings
        let caches = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LineLearner")
        spokenDirectory = caches.appendingPathComponent("Spoken", isDirectory: true)
        speedDirectory = caches.appendingPathComponent("Speed", isDirectory: true)
        for directory in [spokenDirectory, speedDirectory] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: Who says what

    /// The voices for one spoken step. `fullLine` is the whole line a cue-drill cue was cut from:
    /// when the shortened cue wasn't shared, the character's own voice saying all of it beats a
    /// stranger's voice saying the end.
    func parts(for speaker: Speaker, text: String, direction: String?, fullLine: String? = nil, in script: Script) -> [Part] {
        // Nothing left to say (a line that was only marks, like "//"): no clip, no error.
        let spoken = SpeechText.forVoice(text)
        guard spoken.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
        if let clips = library.clips(for: speaker, text: text, direction: direction, in: script.id) {
            return clips.map { Part(source: .file($0.url), rate: $0.rate) }
        }
        if let fullLine, fullLine != text,
           let clips = library.clips(for: speaker, text: fullLine, direction: direction, in: script.id) {
            return clips.map { Part(source: .file($0.url), rate: $0.rate) }
        }
        return [Part(source: .device(text: spoken, voiceID: deviceVoice(for: speaker, in: script)))]
    }

    func isReady(_ part: Part) -> Bool {
        switch part.source {
        case .file: true
        case .device: FileManager.default.fileExists(atPath: spokenURL(for: part).path)
        }
    }

    /// The audio file for a part, rendering it with this phone's voice if need be.
    func file(for part: Part) async throws -> URL {
        switch part.source {
        case .file(let url):
            return url
        case .device(let text, let voiceID):
            let url = spokenURL(for: part)
            if FileManager.default.fileExists(atPath: url.path) { return url }
            let key = url.lastPathComponent
            if let running = inflight[key] { return try await running.value }
            let task = Task<URL, Error> {
                let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
                do {
                    try await DeviceVoice.render(text, voiceID: voiceID, to: temp)
                } catch {
                    try? FileManager.default.removeItem(at: temp)
                    throw error
                }
                try? FileManager.default.removeItem(at: url)
                try FileManager.default.moveItem(at: temp, to: url)
                return url
            }
            inflight[key] = task
            defer { inflight[key] = nil }
            return try await task.value
        }
    }

    private func spokenURL(for part: Part) -> URL {
        guard case .device(let text, let voiceID) = part.source else { return URL(fileURLWithPath: "/") }
        let digest = SHA256.hash(data: Data((voiceID + "\u{1F}" + text).utf8)).map { String(format: "%02x", $0) }.joined()
        return spokenDirectory.appendingPathComponent(String(digest.prefix(40)) + ".caf")
    }

    // MARK: Speed

    /// The file to play for a clip at a given speed: the clip itself at 1×, otherwise a
    /// high-quality stretched copy (made once, then reused), as on the Mac.
    func playable(_ url: URL, rate: Double) async throws -> URL {
        guard abs(rate - 1) > 0.01 else { return url }
        #if os(watchOS)
        return url
        #else
        let name = url.deletingPathExtension().lastPathComponent + String(format: "@%.2f.caf", rate)
        let target = speedDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        if let running = stretching[name] { return try await running.value }
        let task = Task<URL, Error> {
            try await AudioEffects.stretch(url, to: target, rate: rate)
            return target
        }
        stretching[name] = task
        defer { stretching[name] = nil }
        return try await task.value
        #endif
    }

    /// Gets upcoming lines ready (this phone's voices, sped-up copies) without blocking.
    func prefetch(_ parts: [Part], speed: Double) {
        for part in parts {
            let rate = speed * part.rate
            guard !isReady(part) || abs(rate - 1) > 0.01 else { continue }
            Task {
                guard let url = try? await file(for: part) else { return }
                _ = try? await playable(url, rate: rate)
            }
        }
    }

    /// Clears this phone's own renders and sped-up copies (the Mac's audio stays).
    func clearCache() {
        for directory in [spokenDirectory, speedDirectory] {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: This phone's voices

    /// For a line with no audio from the Mac: the voice the Mac cast if this phone has it too
    /// (Apple voices often are on both), otherwise one of this phone's voices matching the
    /// character's gender, a different one for each character where there are enough.
    func deviceVoice(for speaker: Speaker, in script: Script) -> String {
        let language = settings.recognitionLocale
        if available?.language != language { available = (language, DeviceVoice.available(language: language)) }
        let voices = available?.voices ?? DeviceVoice.Available()
        let role: Role? = if case .character(let id) = speaker { script.character(id) } else { nil }
        let cast: VoiceSelection? = role == nil ? script.narrator : role?.voice
        if let cast, cast.providerID == "apple", AVSpeechSynthesisVoice(identifier: cast.voiceID) != nil { return cast.voiceID }
        guard let role else { return voices.all.first ?? "" }
        let pool = switch role.gender {
        case .female where !voices.female.isEmpty: voices.female
        case .male where !voices.male.isEmpty: voices.male
        default: voices.all
        }
        guard !pool.isEmpty else { return "" }
        // The narrator has the first of all voices; characters start one along.
        let position = script.characters.filter { $0.gender == role.gender }.firstIndex { $0.id == role.id } ?? 0
        return pool[(position + 1) % pool.count]
    }
}

/// This phone's built-in voices, rendered offline to files.
nonisolated enum DeviceVoice {
    struct Available: Sendable {
        var female: [String] = []
        var male: [String] = []
        var all: [String] = []
    }

    /// Voices for the script's language, best first (Premium, then Enhanced, then the rest).
    static func available(language: String) -> Available {
        let code = String(language.prefix { $0 != "-" && $0 != "_" })
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(code) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $0.language == language ? 1 : 0, $1.name) > ($1.quality.rawValue, $1.language == language ? 1 : 0, $0.name) }
        var result = Available()
        for voice in voices {
            result.all.append(voice.identifier)
            if voice.gender == .female { result.female.append(voice.identifier) }
            if voice.gender == .male { result.male.append(voice.identifier) }
        }
        return result
    }

    static func render(_ text: String, voiceID: String, to url: URL) async throws {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: nil)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.postUtteranceDelay = 0
        try await RenderJob(utterance: utterance, url: url).run()
    }
}

/// Holds the synthesizer alive for the duration of one render and bridges its callback to async.
private nonisolated final class RenderJob: @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private let utterance: AVSpeechUtterance
    private let url: URL
    private var file: AVAudioFile?
    private var finished = false
    private let lock = NSLock()

    init(utterance: AVSpeechUtterance, url: URL) {
        self.utterance = utterance
        self.url = url
    }

    func run() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            synthesizer.write(utterance) { [self] (buffer: AVAudioBuffer) in
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                do {
                    if pcm.frameLength == 0 {
                        // End of utterance.
                        finished = true
                        file = nil
                        if !FileManager.default.fileExists(atPath: url.path) { throw CocoaError(.fileWriteUnknown) }
                        continuation.resume()
                        return
                    }
                    if file == nil {
                        file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                               commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try file?.write(from: pcm)
                } catch {
                    finished = true
                    continuation.resume(throwing: error)
                }
            }
        }
        withExtendedLifetime(synthesizer) {}
    }
}
