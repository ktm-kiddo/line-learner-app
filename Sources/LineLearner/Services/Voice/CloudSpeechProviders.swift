import Foundation
import LineLearnerCore

/// Cloud voices through OpenRouter, which speaks the OpenAI `/audio/speech` protocol and carries
/// many makers' voices (ElevenLabs, Google, Deepgram…) on the one account.
///
/// What each call carries is kept strictly apart: `input` is the line and nothing else, and how to
/// say it goes as a few words in `instructions`, only to models that take them as direction
/// rather than as more text to read. Every clip is then checked against its line and rendered
/// again if the voice added to it, cut it short or returned silence.
nonisolated struct OpenRouterProvider: SpeechProvider {
    static let providerID = "openrouter"
    static let baseURL = URL(string: "https://openrouter.ai/api/v1")!

    var apiKey: String?
    var model: String
    /// The language clips are listened to in when checking them ("en-US"); nil to go by length alone.
    var listeningLocale: String?

    var id: String { Self.providerID }
    var displayName: String { "OpenRouter (online)" }
    var setupLabel: String { "Sign In to OpenRouter…" }
    var fileExtension: String { "mp3" }
    var isReady: Bool { !(apiKey ?? "").isEmpty }

    /// Most models return mp3; Gemini and HeyGen only return raw PCM, which is saved as WAV.
    static func responseFormat(for model: String) -> String {
        model.hasPrefix("google/gemini") || model.hasPrefix("heygen/") ? "pcm" : "mp3"
    }

    /// Kokoro on OpenRouter speaks only the first sentence of its input (found by `--voicetest`),
    /// so its lines are rendered a sentence at a time and joined.
    static func speaksOneSentence(_ model: String) -> Bool { model.hasPrefix("hexgrad/kokoro") }

    /// The model a request renders with: the one its voice was cast from, or its successor.
    func modelID(for request: SpeechRequest) -> String {
        OpenRouterSpeechCatalog.current(request.voice.model ?? model)
    }

    func usesInstructions(for request: SpeechRequest) -> Bool {
        OpenRouterSpeechCatalog.takesDirection(modelID(for: request))
    }

    /// The note on delivery sent with a line, for models that take one: what its parentheticals
    /// say about the voice, or else the character's usual manner. "whispering"; "gruff, impatient".
    func style(for request: SpeechRequest) -> String? {
        guard OpenRouterSpeechCatalog.takesDirection(modelID(for: request)) else { return nil }
        return Delivery.style(direction: request.direction, castingNote: request.persona)
    }

    /// Cached by what is actually sent: the note, not the whole casting note and parentheticals it
    /// was drawn from, so editing those re-renders (and re-charges) only lines that would change.
    func keyed(_ request: SpeechRequest) -> SpeechRequest {
        var keyed = request
        keyed.persona = nil
        keyed.direction = style(for: request)
        if let cast = request.voice.model { keyed.voice.model = OpenRouterSpeechCatalog.current(cast) }
        return keyed
    }

    func fileExtension(for request: SpeechRequest) -> String {
        let modelID = modelID(for: request)
        return Self.responseFormat(for: modelID) == "pcm" || Self.speaksOneSentence(modelID) ? "wav" : "mp3"
    }

    func voices() async throws -> [VoiceInfo] {
        try await OpenRouterSpeechCatalog.voices(for: OpenRouterSpeechCatalog.current(model))
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        if (apiKey ?? "").isEmpty { throw VoiceError.signedOut(displayName) }
        if let old = request.voice.model, OpenRouterSpeechCatalog.retiredModels.contains(old) {
            throw VoiceError.unavailable("This voice used a model OpenRouter no longer offers. Press Cast in the Cast panel to recast with \(model).")
        }
        let modelID = modelID(for: request)
        let sentences = SpeechText.sentences(request.text)
        guard Self.speaksOneSentence(modelID), sentences.count > 1 else {
            // Voices now and then say more than the line, stop short or return silence. A clip
            // that can't be its line is rendered again, and the best of the attempts is kept.
            var best: (audio: Data, severity: Double)?
            for attempt in 1...Self.attempts {
                let audio = try await fetch(request, text: request.text)
                try await write(audio, for: request, to: url)
                guard let problem = await ClipVerifier.problem(with: url, text: request.text, locale: listeningLocale) else { return }
                if best == nil || problem.severity < best!.severity { best = (audio, problem.severity) }
                if attempt == Self.attempts, let best, best.audio != audio { try await write(best.audio, for: request, to: url) }
            }
            return
        }
        let parts = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (i, sentence) in sentences.enumerated() {
                group.addTask { (i, try await fetch(request, text: sentence)) }
            }
            var parts = [Data](repeating: Data(), count: sentences.count)
            for try await (i, data) in group { parts[i] = data }
            return parts
        }
        try await AudioEffects.join(parts, to: url)
    }

    /// How many times a line is rendered at most, when the clips keep failing their check.
    static let attempts = 3

    private func write(_ audio: Data, for request: SpeechRequest, to url: URL) async throws {
        if fileExtension(for: request) == "wav", AudioData.sniff(audio) == .mp3 {
            // A one-sentence Kokoro line still lands in a .wav file.
            try await AudioEffects.join([audio], to: url)
        } else {
            try audio.write(to: url, options: .atomic)
        }
    }

    /// The JSON sent for one line.
    func body(for request: SpeechRequest, text: String) -> [String: Any] {
        let modelID = modelID(for: request)
        var body: [String: Any] = [
            "model": modelID,
            // Gemini reads angle brackets as sound tags ("<laugh>"); a script's own are just marks.
            "input": modelID.hasPrefix("google/gemini") ? text.filter { !"<>".contains($0) } : text,
            "response_format": Self.responseFormat(for: modelID),
        ]
        // Some models take no preset voice (the "Default" entry has an empty ID).
        if !request.voice.voiceID.isEmpty { body["voice"] = request.voice.voiceID }
        if let style = style(for: request) { body["instructions"] = style }
        return body
    }

    /// Playable audio for one piece of text. The voice servers fail now and then for no reason of
    /// ours (Google's returns text instead of audio once in a while, which arrives as a 500), and
    /// failed calls aren't billed: those are tried again before giving up.
    private func fetch(_ request: SpeechRequest, text: String) async throws -> Data {
        var pause = 1.0
        for _ in 1..<Self.attempts {
            do { return try await send(request, text: text) } catch where Self.isPassing(error) {
                try await Task.sleep(for: .seconds(pause))
                pause *= 3
            }
        }
        return try await send(request, text: text)
    }

    /// Whether a failure is the server's passing trouble, worth another go.
    static func isPassing(_ error: Error) -> Bool {
        switch error {
        case VoiceError.http(let code, _): code >= 500 || code == 429 || code == 408
        case VoiceError.noAudio: true
        case let error as URLError: [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code)
        default: false
        }
    }

    /// One `/audio/speech` call.
    private func send(_ request: SpeechRequest, text: String) async throws -> Data {
        var http = URLRequest(url: Self.baseURL.appendingPathComponent("audio/speech"))
        http.httpMethod = "POST"
        http.timeoutInterval = 90
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { http.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        HTTP.addOpenRouterAttribution(to: &http)
        let modelID = modelID(for: request)
        http.httpBody = try JSONSerialization.data(withJSONObject: body(for: request, text: text))

        let (data, response) = try await URLSession.shared.data(for: http)
        try HTTP.check(response, data)
        guard data.count > 256 else { throw VoiceError.noAudio }
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        return try AudioData.normalise(data, contentType: contentType, requested: Self.responseFormat(for: modelID), model: modelID)
    }
}

/// A service earlier versions reached with the person's own API key (ElevenLabs, OpenAI). Lines
/// already rendered with it still play; anything new needs the character recast.
nonisolated struct RetiredProvider: SpeechProvider {
    static let names = ["elevenlabs": "ElevenLabs", "openai": "OpenAI"]

    var id: String
    var displayName: String { Self.names[id] ?? id }
    var fileExtension: String { "mp3" }
    var isReady: Bool { false }

    func voices() async throws -> [VoiceInfo] { [] }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        throw VoiceError.unavailable("This voice came straight from \(displayName), which Greenroom no longer connects to. Press Cast in the Cast panel to give the character a new voice.")
    }
}

/// Checks what a voice server actually sent back and turns it into a file macOS can play.
nonisolated enum AudioData {
    enum Kind: String { case mp3, wav, pcm, ogg, flac, aac, unknown }

    static func sniff(_ data: Data) -> Kind {
        let b = [UInt8](data.prefix(12))
        guard b.count >= 4 else { return .unknown }
        if b.starts(with: [0x49, 0x44, 0x33]) || (b[0] == 0xFF && b[1] & 0xE0 == 0xE0 && b[1] & 0x06 != 0) { return .mp3 } // ID3 or MPEG frame
        if b.starts(with: Array("RIFF".utf8)) { return .wav }
        if b.starts(with: Array("OggS".utf8)) { return .ogg }
        if b.starts(with: Array("fLaC".utf8)) { return .flac }
        if b[0] == 0xFF && b[1] & 0xF6 == 0xF0 { return .aac } // ADTS
        return .unknown
    }

    /// `audio/pcm;rate=24000;channels=1` → (24000, 1).
    static func pcmParameters(_ contentType: String) -> (rate: Int, channels: Int) {
        var rate = 24_000, channels = 1
        for part in contentType.split(separator: ";") {
            let kv = part.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard kv.count == 2, let n = Int(kv[1]) else { continue }
            if kv[0] == "rate" || kv[0] == "sample_rate" { rate = n }
            if kv[0] == "channels" { channels = n }
        }
        return (rate, channels)
    }

    static func normalise(_ data: Data, contentType: String, requested: String, model: String) throws -> Data {
        let kind = sniff(data)
        let isPCM = contentType.lowercased().hasPrefix("audio/pcm") || contentType.lowercased().hasPrefix("audio/l16")
        switch requested {
        case "pcm" where kind == .wav:
            return data
        // Raw PCM has no header and can start with bytes that look like an MP3 frame, so when PCM
        // was asked for, trust that unless the server says outright it sent something else.
        case "pcm" where isPCM || !contentType.lowercased().contains("mpeg"):
            let p = pcmParameters(contentType)
            return wav(pcm16: data, sampleRate: p.rate, channels: p.channels)
        case "mp3" where kind == .mp3:
            return data
        default:
            throw VoiceError.unavailable("\(model) sent audio in a format Greenroom can't play (\(contentType.isEmpty ? kind.rawValue : contentType)). Choose another model in Settings → Voices.")
        }
    }

    /// Wraps little-endian 16-bit PCM in a WAV header.
    static func wav(pcm16 pcm: Data, sampleRate: Int, channels: Int) -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        let body = pcm.count - pcm.count % (2 * channels)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + body)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(channels)
        u32(sampleRate); u32(sampleRate * channels * 2); u16(channels * 2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(body)
        d.append(pcm.prefix(body))
        return d
    }
}
