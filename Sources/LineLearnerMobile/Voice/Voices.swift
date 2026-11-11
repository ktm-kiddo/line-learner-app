import AVFoundation
import CryptoKit
import Foundation
import Observation
import LineLearnerCore
#if canImport(KokoroVoice)
import KokoroVoice
#endif

/// What plays for each spoken step: a clip that came with the script (a recording, or a voice
/// only a Mac can make), otherwise the line read here by Kokoro, the same voices the Mac has,
/// in the voice the character is cast with. Until Kokoro's voices are downloaded (and on Apple
/// Watch, for lines the phone hasn't sent), one of the device's built-in voices reads instead.
/// Everything is rendered to a file first, so playback is the same whichever it is.
@Observable
final class Voices {
    /// One voice of a spoken step (an ensemble line has several).
    struct Part: Hashable {
        enum Source: Hashable {
            /// Audio from the Mac.
            case file(URL)
            /// Words for one of this phone's built-in voices.
            case device(text: String, voiceID: String)
            /// Words for a Kokoro voice, at the speed and pitch the character is cast with.
            case kokoro(text: String, voiceID: String, rate: Double, pitch: Double)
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
    /// Kokoro's voices are downloaded: lines without audio of their own are read by them.
    private(set) var hasKokoro = false
    /// Kokoro voices for scripts that weren't cast with them (shared from a Mac with other
    /// voices), worked out once per cast.
    @ObservationIgnored private var kokoroCasts: [UUID: (cast: Int, voices: [UUID: VoiceSelection], narrator: VoiceSelection?)] = [:]

    init(library: Library, settings: Settings, cacheDirectory: URL? = nil) {
        self.library = library
        self.settings = settings
        let caches = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LineLearner")
        spokenDirectory = caches.appendingPathComponent("Spoken", isDirectory: true)
        speedDirectory = caches.appendingPathComponent("Speed", isDirectory: true)
        for directory in [spokenDirectory, speedDirectory] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        refreshKokoro()
    }

    /// Looks again for Kokoro's voices (they were just downloaded or deleted).
    func refreshKokoro() {
        #if canImport(KokoroVoice)
        hasKokoro = KokoroModel.installed != nil
        #endif
    }

    /// How many spoken steps ahead to get ready: Kokoro takes a moment over each line, so further.
    var lookahead: Int { hasKokoro ? 10 : 4 }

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
        #if canImport(KokoroVoice)
        if hasKokoro {
            let voices = kokoroVoices(for: speaker, in: script)
            if !voices.isEmpty {
                return voices.map { Part(source: .kokoro(text: spoken, voiceID: $0.voiceID, rate: $0.rate, pitch: $0.pitch)) }
            }
        }
        #endif
        return [Part(source: .device(text: spoken, voiceID: deviceVoice(for: speaker, in: script)))]
    }

    func isReady(_ part: Part) -> Bool {
        switch part.source {
        case .file: true
        case .device, .kokoro: FileManager.default.fileExists(atPath: spokenURL(for: part).path)
        }
    }

    /// The audio file for a part, rendering it here if need be. `urgent`: it's about to be
    /// played, so it goes ahead of lines being made ready for later.
    func file(for part: Part, urgent: Bool = true) async throws -> URL {
        switch part.source {
        case .file(let url):
            return url
        case .kokoro(let text, let voiceID, let rate, let pitch):
            #if canImport(KokoroVoice)
            let url = spokenURL(for: part)
            if FileManager.default.fileExists(atPath: url.path) { return url }
            // Kokoro speaks at the cast speed itself; pitch is shifted afterwards.
            guard abs(pitch - 1) >= 0.01 else {
                try await KokoroEngine.shared.render(text, voice: voiceID, speed: rate, to: url, urgent: urgent)
                return url
            }
            let key = url.lastPathComponent
            if let running = inflight[key] { return try await running.value }
            // The unshifted line is only a step on the way: rendered uncompressed, outside the
            // cache, and gone once the shifted clip is made (keeping it doubled the space taken).
            let task = Task<URL, Error> {
                let plain = FileManager.default.temporaryDirectory.appendingPathComponent("kokoro-plain-\(UUID().uuidString).caf")
                defer { try? FileManager.default.removeItem(at: plain) }
                try await KokoroEngine.shared.render(text, voice: voiceID, speed: rate, to: plain, urgent: urgent, compressed: false)
                try await Task.detached(priority: .userInitiated) { try KokoroPitch.shift(plain, to: url, pitch: pitch) }.value
                return url
            }
            inflight[key] = task
            defer { inflight[key] = nil }
            return try await task.value
            #else
            throw CocoaError(.featureUnsupported)
            #endif
        case .device(let text, let voiceID):
            let url = spokenURL(for: part)
            if FileManager.default.fileExists(atPath: url.path) { return url }
            let key = url.lastPathComponent
            if let running = inflight[key] { return try await running.value }
            let task = Task<URL, Error> {
                let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
                do {
                    try await DeviceVoice.render(text, voiceID: voiceID, to: temp)
                    #if canImport(KokoroVoice)
                    try await Task.detached(priority: .userInitiated) { try ClipEncoding.compress(temp) }.value
                    #endif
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
        let key: String
        switch part.source {
        case .file: return URL(fileURLWithPath: "/")
        case .device(let text, let voiceID): key = voiceID + "\u{1F}" + text
        case .kokoro(let text, let voiceID, let rate, let pitch):
            key = ["kokoro", voiceID, String(format: "%.2f", rate), String(format: "%.2f", pitch), text].joined(separator: "\u{1F}")
        }
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return spokenDirectory.appendingPathComponent(String(digest.prefix(40)) + ".caf")
    }

    // MARK: Speed

    /// The file to play for a clip at a given speed: the clip itself at 1×, otherwise a
    /// high-quality stretched copy (made once, then reused), as on the Mac. Only the latest
    /// speed's copy of each clip is kept: trying out speeds doesn't pile up copies.
    func playable(_ url: URL, rate: Double) async throws -> URL {
        guard abs(rate - 1) > 0.01 else { return url }
        #if os(watchOS)
        return url
        #else
        let stem = url.deletingPathExtension().lastPathComponent
        let name = stem + String(format: "@%.2f.caf", rate)
        let target = speedDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        if let running = stretching[name] { return try await running.value }
        let task = Task<URL, Error> {
            try await AudioEffects.stretch(url, to: target, rate: rate)
            return target
        }
        stretching[name] = task
        defer { stretching[name] = nil }
        let made = try await task.value
        removeOtherSpeeds(of: stem, keeping: name)
        return made
        #endif
    }

    /// Sped-up copies on disk, by the clip they were made from (listed once, then kept up to date).
    @ObservationIgnored private var speedCopies: [String: Set<String>]?

    /// Deletes a clip's copies at other speeds (except any still being made). One already
    /// playing carries on: the file goes once the player lets go of it.
    private func removeOtherSpeeds(of stem: String, keeping name: String) {
        if speedCopies == nil {
            var copies: [String: Set<String>] = [:]
            for file in (try? FileManager.default.contentsOfDirectory(atPath: speedDirectory.path)) ?? [] {
                guard let at = file.firstIndex(of: "@") else { continue }
                copies[String(file[..<at]), default: []].insert(file)
            }
            speedCopies = copies
        }
        for other in speedCopies?[stem] ?? [] where other != name && stretching[other] == nil {
            try? FileManager.default.removeItem(at: speedDirectory.appendingPathComponent(other))
            speedCopies?[stem]?.remove(other)
        }
        speedCopies?[stem, default: []].insert(name)
    }

    /// Gets upcoming lines ready (rendered here, sped-up copies) without blocking. Lines asked
    /// for last time and no longer coming up (the rehearsal jumped) are dropped.
    func prefetch(_ parts: [Part], speed: Double) {
        #if canImport(KokoroVoice)
        if hasKokoro { KokoroEngine.shared.cancelAhead() }
        #endif
        for part in parts {
            let rate = speed * part.rate
            guard !isReady(part) || abs(rate - 1) > 0.01 else { continue }
            Task {
                guard let url = try? await file(for: part, urgent: false) else { return }
                _ = try? await playable(url, rate: rate)
            }
        }
    }

    /// Clears what was rendered here and sped-up copies (audio that came with scripts stays).
    func clearCache() {
        speedCopies = nil
        for directory in [spokenDirectory, speedDirectory] {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: Kokoro

    #if canImport(KokoroVoice)
    /// The Kokoro voice (or, for a group line, voices) that reads a speaker's lines.
    private func kokoroVoices(for speaker: Speaker, in script: Script) -> [VoiceSelection] {
        switch speaker {
        case .narrator:
            return [kokoroVoice(narratorOf: script)].compactMap { $0 }
        case .character(let id):
            guard let role = script.character(id) else { return [] }
            guard !role.isIndividual else { return [kokoroVoice(for: role, in: script)].compactMap { $0 } }
            // An ensemble line: up to three of its people together, without the parts you play.
            let members = role.isChorus
                ? script.characters.filter { $0.isIndividual && !script.myCharacterIDs.contains($0.id) }
                    .sorted { script.lineCount(for: $0.id) > script.lineCount(for: $1.id) }
                : role.groupMemberIDs.compactMap { script.character($0) }.filter { !script.myCharacterIDs.contains($0.id) }
            let voices = members.prefix(3).compactMap { kokoroVoice(for: $0, in: script) }
            return voices.isEmpty ? [kokoroVoice(narratorOf: script)].compactMap { $0 } : voices
        }
    }

    /// The voice a character is cast with if it's Kokoro's, otherwise one cast for them here.
    func kokoroVoice(for role: Role, in script: Script) -> VoiceSelection? {
        KokoroVoices.isKokoro(role.voice) ? role.voice : kokoroCast(for: script).voices[role.id]
    }

    func kokoroVoice(narratorOf script: Script) -> VoiceSelection? {
        KokoroVoices.isKokoro(script.narrator) ? script.narrator : kokoroCast(for: script).narrator
    }

    private func kokoroCast(for script: Script) -> (voices: [UUID: VoiceSelection], narrator: VoiceSelection?) {
        var hasher = Hasher()
        hasher.combine(script.characters)
        hasher.combine(script.narrator)
        let cast = hasher.finalize()
        if let known = kokoroCasts[script.id], known.cast == cast { return (known.voices, known.narrator) }
        // Characters already cast with Kokoro keep their voices; the rest are cast around them.
        var kept = script
        for i in kept.characters.indices where !KokoroVoices.isKokoro(kept.characters[i].voice) { kept.characters[i].voice = nil }
        let result = KokoroVoices.cast(kept, onlyUncast: true)
        kokoroCasts[script.id] = (cast, result.voices, result.narrator)
        return (result.voices, result.narrator)
    }
    #endif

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
