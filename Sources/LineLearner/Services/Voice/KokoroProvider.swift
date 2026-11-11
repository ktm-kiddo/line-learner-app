import AVFoundation
import CSherpaOnnx
import Foundation
import LineLearnerCore

/// Kokoro-82M, run on this Mac by the downloaded sherpa-onnx engine. Free, private, offline.
///
/// Speed is rendered in natively (Kokoro's own speaking rate sounds better than stretching),
/// and pitch is applied afterwards like Apple voices, so casting can age voices up or down and
/// tell apart characters who share one.
nonisolated struct KokoroProvider: SpeechProvider {
    static let providerID = "kokoro"
    /// The retired local-server option, which ran Kokoro's voices; voices saved with it play here.
    static let legacyProviderID = "custom"
    var id: String { Self.providerID }
    var displayName: String { "Kokoro (on this Mac)" }
    var fileExtension: String { "caf" }
    var isReady: Bool { LocalModelCatalog.isInstalled(LocalModelCatalog.kokoro) }
    var setupLabel: String { "Download Kokoro…" }
    var supportsPitch: Bool { true }

    func voices() async throws -> [VoiceInfo] {
        guard isReady else { throw KokoroError.notInstalled }
        return Self.voices
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        guard isReady else { throw KokoroError.notInstalled }
        let voice = request.voice
        guard Self.speakerIDs[voice.voiceID] != nil else { throw KokoroError.unknownVoice(voice.voiceID) }
        if abs(voice.pitch - 1) < 0.01 {
            try await KokoroEngine.shared.render(request.text, voice: voice.voiceID, speed: voice.rate, to: url)
        } else {
            let plain = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
            defer { try? FileManager.default.removeItem(at: plain) }
            try await KokoroEngine.shared.render(request.text, voice: voice.voiceID, speed: voice.rate, to: plain)
            try await AudioEffects.convert(plain, to: url, pitch: voice.pitch)
        }
    }

    // MARK: Voices

    /// Kokoro v1.0's English voices, as numbered in sherpa-onnx's kokoro-multi-lang-v1_0, with
    /// hexgrad's quality grades folded into three steps (casting prefers the better ones, but the
    /// spread stays below the penalty for reusing a voice, so a cast gets distinct voices first).
    static let catalog: [(id: String, sid: Int32, grade: String)] = [
        ("af_alloy", 0, "C"), ("af_aoede", 1, "C+"), ("af_bella", 2, "A-"), ("af_heart", 3, "A"), ("af_jessica", 4, "D"),
        ("af_kore", 5, "C+"), ("af_nicole", 6, "B-"), ("af_nova", 7, "C"), ("af_river", 8, "D"), ("af_sarah", 9, "C+"),
        ("af_sky", 10, "C-"), ("am_adam", 11, "F+"), ("am_echo", 12, "D"), ("am_eric", 13, "D"), ("am_fenrir", 14, "C+"),
        ("am_liam", 15, "D"), ("am_michael", 16, "C+"), ("am_onyx", 17, "D"), ("am_puck", 18, "C+"), ("am_santa", 19, "D-"),
        ("bf_alice", 20, "D"), ("bf_emma", 21, "B-"), ("bf_isabella", 22, "C"), ("bf_lily", 23, "D"),
        ("bm_daniel", 24, "D"), ("bm_fable", 25, "C"), ("bm_george", 26, "C"), ("bm_lewis", 27, "D+"),
    ]

    /// How each voice comes across to the ear, for casting (see `VoiceCasting`).
    static let styles: [String: String] = [
        "af_alloy": "neutral", "af_aoede": "breezy", "af_bella": "warm lively", "af_heart": "warm", "af_jessica": "bright youthful",
        "af_kore": "firm", "af_nicole": "soft breathy", "af_nova": "energetic youthful", "af_river": "calm", "af_sarah": "gentle",
        "af_sky": "light youthful", "am_adam": "deep", "am_echo": "calm resonant", "am_eric": "confident", "am_fenrir": "excitable",
        "am_liam": "youthful", "am_michael": "warm", "am_onyx": "deep authoritative", "am_puck": "upbeat mischievous",
        "am_santa": "santa jolly", "bf_alice": "bright", "bf_emma": "clear", "bf_isabella": "smooth", "bf_lily": "light youthful",
        "bm_daniel": "clear", "bm_fable": "storyteller", "bm_george": "mature", "bm_lewis": "deep mature",
    ]

    static let speakerIDs = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0.sid) })

    static let voices: [VoiceInfo] = catalog.map { entry in
        let british = entry.id.hasPrefix("b")
        let female = entry.id.dropFirst().hasPrefix("f")
        let name = entry.id.split(separator: "_").last.map { String($0).capitalized } ?? entry.id
        let quality = entry.grade.hasPrefix("A") || entry.grade.hasPrefix("B") ? 2 : entry.grade == "C+" || entry.grade == "C" ? 1 : 0
        return VoiceInfo(id: entry.id, name: name, gender: female ? .female : .male, age: .adult,
                         locale: british ? "en-GB" : "en-US", quality: quality,
                         detail: "\(british ? "British" : "American") · grade \(entry.grade)")
    }
}

enum KokoroError: LocalizedError {
    case notInstalled, unknownVoice(String), engine(String)
    var errorDescription: String? {
        switch self {
        case .notInstalled: "Kokoro isn't downloaded yet. Download it in Settings → Voices."
        case .unknownVoice(let id): "Kokoro has no voice called “\(id)”."
        case .engine(let message): message
        }
    }
}

/// Owns the loaded model: one at a time, lines rendered one after another, unloaded after a few
/// idle minutes to give its ~700 MB of memory back.
actor KokoroEngine {
    static let shared = KokoroEngine()

    private typealias Create = @convention(c) (UnsafePointer<SherpaOnnxOfflineTtsConfig>) -> OpaquePointer?
    private typealias Destroy = @convention(c) (OpaquePointer) -> Void
    private typealias Generate = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<SherpaOnnxGenerationConfig>,
                                                 UnsafeRawPointer?, UnsafeMutableRawPointer?) -> UnsafePointer<SherpaOnnxGeneratedAudio>?
    private typealias Free = @convention(c) (UnsafePointer<SherpaOnnxGeneratedAudio>) -> Void

    private struct API { var create: Create; var destroy: Destroy; var generate: Generate; var free: Free }
    private var api: API?
    private var tts: OpaquePointer?
    private var lastUse = Date()
    private var idleTask: Task<Void, Never>?
    private let idleLimit: TimeInterval = 300

    func render(_ text: String, voice: String, speed: Double, to url: URL) throws {
        guard let sid = KokoroProvider.speakerIDs[voice] else { throw KokoroError.unknownVoice(voice) }
        let tts = try load()
        let api = api!
        lastUse = Date()
        defer { scheduleUnload() }
        // British voices are phonemised as British English; American ones use Kokoro's US lexicon.
        let extra = voice.hasPrefix("b") ? #"{"lang":"en"}"# : "" // espeak-ng: "en" is British, "en-US" American
        let audio: UnsafePointer<SherpaOnnxGeneratedAudio>? = extra.withCString { extraPointer in
            var config = SherpaOnnxGenerationConfig()
            config.silence_scale = 0.2
            config.speed = Float(max(0.5, min(2, speed)))
            config.sid = sid
            config.num_steps = 0
            config.extra = extra.isEmpty ? nil : extraPointer
            return text.withCString { textPointer in
                withUnsafePointer(to: &config) { api.generate(tts, textPointer, $0, nil, nil) }
            }
        }
        guard let audio, audio.pointee.n > 0, let samples = audio.pointee.samples else {
            if let audio { api.free(audio) }
            throw KokoroError.engine("Kokoro couldn't read this line aloud.")
        }
        defer { api.free(audio) }
        let count = Int(audio.pointee.n)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(audio.pointee.sample_rate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            throw KokoroError.engine("Couldn't prepare Kokoro's audio.")
        }
        buffer.frameLength = AVAudioFrameCount(count)
        buffer.floatChannelData![0].update(from: samples, count: count)
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    /// Loads the engine library and the model on first use.
    private func load() throws -> OpaquePointer {
        if let tts { return tts }
        let api = try self.api ?? Self.loadLibrary()
        self.api = api
        let model = LocalModelCatalog.folder(LocalModelCatalog.kokoroVoices)
        func path(_ name: String) -> String { model.appendingPathComponent(name).path }
        // sherpa copies these strings while creating the engine, so they only need to outlive the call.
        let strings = [path("model.onnx"), path("voices.bin"), path("tokens.txt"), path("espeak-ng-data"),
                       path("lexicon-us-en.txt"), "", "", "cpu"].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.kokoro.model = UnsafePointer(strings[0])
        config.model.kokoro.voices = UnsafePointer(strings[1])
        config.model.kokoro.tokens = UnsafePointer(strings[2])
        config.model.kokoro.data_dir = UnsafePointer(strings[3])
        config.model.kokoro.lexicon = UnsafePointer(strings[4])
        config.model.kokoro.dict_dir = UnsafePointer(strings[5])
        config.model.kokoro.lang = UnsafePointer(strings[6])
        config.model.kokoro.length_scale = 1
        config.model.provider = UnsafePointer(strings[7])
        config.model.num_threads = Int32(max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2)))
        config.model.debug = 0
        config.max_num_sentences = 1
        config.silence_scale = 0.2
        guard let created = withUnsafePointer(to: &config, { api.create($0) }) else {
            throw KokoroError.engine("Kokoro's model couldn't be loaded. Try deleting and downloading it again in Settings → Voices.")
        }
        tts = created
        return created
    }

    private static func loadLibrary() throws -> API {
        let folder = LocalModelCatalog.folder(LocalModelCatalog.sherpa)
        // The engine finds onnxruntime next to itself; load it first by full path all the same.
        guard dlopen(folder.appendingPathComponent("libonnxruntime.dylib").path, RTLD_NOW) != nil,
              let handle = dlopen(folder.appendingPathComponent("libsherpa-onnx-c-api.dylib").path, RTLD_NOW) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown error"
            throw KokoroError.engine("Kokoro's speech engine couldn't start (\(reason)).")
        }
        func symbol<T>(_ name: String, as type: T.Type) throws -> T {
            guard let pointer = dlsym(handle, name) else { throw KokoroError.engine("Kokoro's speech engine is missing \(name).") }
            return unsafeBitCast(pointer, to: type)
        }
        return API(create: try symbol("SherpaOnnxCreateOfflineTts", as: Create.self),
                   destroy: try symbol("SherpaOnnxDestroyOfflineTts", as: Destroy.self),
                   generate: try symbol("SherpaOnnxOfflineTtsGenerateWithConfig", as: Generate.self),
                   free: try symbol("SherpaOnnxDestroyOfflineTtsGeneratedAudio", as: Free.self))
    }

    private func scheduleUnload() {
        idleTask?.cancel()
        idleTask = Task { [idleLimit] in
            try? await Task.sleep(for: .seconds(idleLimit))
            guard !Task.isCancelled else { return }
            self.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        guard let tts, Date().timeIntervalSince(lastUse) >= idleLimit - 1 else { return }
        api?.destroy(tts)
        self.tts = nil
    }

    /// Frees the model now (it's being deleted).
    func unload() {
        idleTask?.cancel()
        if let tts { api?.destroy(tts) }
        tts = nil
    }
}
