import Foundation
import LineLearnerCore

/// Cloud voices through OpenRouter, which speaks the OpenAI `/audio/speech` protocol and carries
/// many makers' voices (ElevenLabs, Google, Deepgram…) on the one account.
nonisolated struct OpenRouterProvider: SpeechProvider {
    static let providerID = "openrouter"
    static let baseURL = URL(string: "https://openrouter.ai/api/v1")!

    var apiKey: String?
    var model: String
    /// Send acting directions as `instructions` (supported by gpt-4o-mini-tts family).
    var sendInstructions: Bool

    var id: String { Self.providerID }
    var displayName: String { "OpenRouter" }
    var setupLabel: String { "Sign In to OpenRouter…" }
    var fileExtension: String { "mp3" }
    var isReady: Bool { !(apiKey ?? "").isEmpty }

    /// Most models return mp3; Gemini only returns raw PCM, which is saved as WAV.
    static func responseFormat(for model: String) -> String {
        model.hasPrefix("google/gemini") ? "pcm" : "mp3"
    }

    /// Kokoro on OpenRouter speaks only the first sentence of its input (found by `--voicetest`),
    /// so its lines are rendered a sentence at a time and joined.
    static func speaksOneSentence(_ model: String) -> Bool { model.hasPrefix("hexgrad/kokoro") }

    func usesInstructions(for request: SpeechRequest) -> Bool {
        sendInstructions && Self.instructions(for: request) != nil
    }

    func fileExtension(for request: SpeechRequest) -> String {
        let modelID = request.voice.model ?? model
        return Self.responseFormat(for: modelID) == "pcm" || Self.speaksOneSentence(modelID) ? "wav" : "mp3"
    }

    func voices() async throws -> [VoiceInfo] {
        try await OpenRouterSpeechCatalog.voices(for: model)
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        if (apiKey ?? "").isEmpty { throw VoiceError.signedOut(displayName) }
        if let old = request.voice.model, OpenRouterSpeechCatalog.retiredModels.contains(old) {
            throw VoiceError.unavailable("This voice used a model OpenRouter no longer offers. Press Cast in the Cast panel to recast with \(model).")
        }
        let modelID = request.voice.model ?? model
        let sentences = SpeechText.sentences(request.text)
        guard Self.speaksOneSentence(modelID), sentences.count > 1 else {
            let (audio, _) = try await fetch(request, text: request.text)
            if fileExtension(for: request) == "wav", AudioData.sniff(audio) == .mp3 {
                // A one-sentence Kokoro line still lands in a .wav file.
                try await AudioEffects.join([audio], to: url)
            } else {
                try audio.write(to: url, options: .atomic)
            }
            return
        }
        let parts = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (i, sentence) in sentences.enumerated() {
                group.addTask { (i, try await fetch(request, text: sentence).0) }
            }
            var parts = [Data](repeating: Data(), count: sentences.count)
            for try await (i, data) in group { parts[i] = data }
            return parts
        }
        try await AudioEffects.join(parts, to: url)
    }

    /// One `/audio/speech` call, returning playable audio bytes and their kind.
    private func fetch(_ request: SpeechRequest, text: String) async throws -> (Data, AudioData.Kind) {
        var http = URLRequest(url: Self.baseURL.appendingPathComponent("audio/speech"))
        http.httpMethod = "POST"
        http.timeoutInterval = 90
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { http.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        HTTP.addOpenRouterAttribution(to: &http)
        let modelID = request.voice.model ?? model
        let format = Self.responseFormat(for: modelID)
        var body: [String: Any] = [
            "model": modelID,
            "input": text,
            "response_format": format,
        ]
        // Some models take no preset voice (the "Default" entry has an empty ID).
        if !request.voice.voiceID.isEmpty { body["voice"] = request.voice.voiceID }
        if sendInstructions, let instructions = Self.instructions(for: request) { body["instructions"] = instructions }
        http.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: http)
        try HTTP.check(response, data)
        guard data.count > 256 else { throw VoiceError.unavailable("The voice server returned no audio.") }
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        let audio = try AudioData.normalise(data, contentType: contentType, requested: format, model: modelID)
        return (audio, AudioData.sniff(audio))
    }

    /// "Voice: an anxious 8-year-old boy. Delivery: without looking up."
    static func instructions(for request: SpeechRequest) -> String? {
        var parts: [String] = []
        if let persona = request.persona, !persona.isEmpty { parts.append("Voice: \(persona).") }
        if let direction = request.direction, !direction.isEmpty { parts.append("Delivery: \(direction).") }
        guard !parts.isEmpty else { return nil }
        return (parts + ["This is a line from a play; perform it naturally, like an actor in rehearsal."]).joined(separator: " ")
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
