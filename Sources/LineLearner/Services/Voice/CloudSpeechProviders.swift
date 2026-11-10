import Foundation
import LineLearnerCore

/// A service that speaks the OpenAI `/audio/speech` protocol: OpenRouter, or OpenAI itself.
nonisolated struct OpenAICompatibleSpeechProvider: SpeechProvider {
    static let openRouterID = Flavor.openRouter.rawValue
    static let openAIID = Flavor.openAI.rawValue

    enum Flavor: String, Sendable {
        case openRouter = "openrouter", openAI = "openai"

        var baseURL: URL {
            switch self {
            case .openRouter: URL(string: "https://openrouter.ai/api/v1")!
            case .openAI: URL(string: "https://api.openai.com/v1")!
            }
        }
    }

    var flavor: Flavor
    var apiKey: String?
    var model: String
    /// Send acting directions as `instructions` (supported by gpt-4o-mini-tts family).
    var sendInstructions: Bool

    var id: String { flavor.rawValue }
    var displayName: String {
        switch flavor {
        case .openRouter: "OpenRouter"
        case .openAI: "OpenAI"
        }
    }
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

    /// Voices of the OpenAI TTS family, with casting hints.
    static let openAIVoices: [VoiceInfo] = [
        ("alloy", Gender.unknown, "Balanced, neutral"), ("ash", .male, "Warm, clear"), ("ballad", .male, "Soft, lyrical"),
        ("coral", .female, "Bright, friendly"), ("echo", .male, "Calm, resonant"), ("fable", .male, "Storyteller, British"),
        ("nova", .female, "Energetic, youthful"), ("onyx", .male, "Deep, authoritative"), ("sage", .female, "Gentle, thoughtful"),
        ("shimmer", .female, "Light, expressive"), ("verse", .male, "Dynamic, versatile"), ("marin", .female, "Natural, conversational"),
        ("cedar", .male, "Natural, grounded"),
    ].map { VoiceInfo(id: $0.0, name: $0.0.capitalized, gender: $0.1, quality: 2, detail: $0.2) }

    func voices() async throws -> [VoiceInfo] {
        if flavor == .openRouter { return try await OpenRouterSpeechCatalog.voices(for: model) }
        return Self.openAIVoices
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        if (apiKey ?? "").isEmpty { throw LLMError.missingKey(displayName) }
        if flavor == .openRouter, let old = request.voice.model, OpenRouterSpeechCatalog.retiredModels.contains(old) {
            throw LLMError.unavailable("This voice used a model OpenRouter no longer offers. Press Cast in the Cast panel to recast with \(model).")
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
        var http = URLRequest(url: flavor.baseURL.appendingPathComponent("audio/speech"))
        http.httpMethod = "POST"
        http.timeoutInterval = 90
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { http.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        if flavor == .openRouter { HTTP.addOpenRouterAttribution(to: &http) }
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
        guard data.count > 256 else { throw LLMError.unavailable("The voice server returned no audio.") }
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

/// ElevenLabs — the most expressive voices, with age/gender labels that make auto-casting excellent.
nonisolated struct ElevenLabsProvider: SpeechProvider {
    static let providerID = "elevenlabs"
    var apiKey: String?
    var model: String

    var id: String { Self.providerID }
    var displayName: String { "ElevenLabs" }
    var fileExtension: String { "mp3" }
    var isReady: Bool { !(apiKey ?? "").isEmpty }

    func voices() async throws -> [VoiceInfo] {
        guard let apiKey, !apiKey.isEmpty else { throw LLMError.missingKey(displayName) }
        var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/voices")!)
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        let (data, response) = try await URLSession.shared.data(for: request)
        try HTTP.check(response, data)

        struct List: Decodable {
            struct Voice: Decodable { var voice_id: String; var name: String; var labels: [String: String]? }
            var voices: [Voice]
        }
        return try JSONDecoder().decode(List.self, from: data).voices.map { v in
            let labels = v.labels ?? [:]
            let age: AgeGroup = switch labels["age"]?.lowercased() ?? "" {
            case let a where a.contains("young") || a.contains("child"): .teen
            case let a where a.contains("old"): .elder
            case let a where a.contains("middle"): .adult
            default: .unknown
            }
            return VoiceInfo(
                id: v.voice_id,
                name: v.name,
                gender: labels["gender"] == "female" ? .female : labels["gender"] == "male" ? .male : .unknown,
                age: age,
                quality: 2,
                detail: [labels["accent"], labels["description"] ?? labels["descriptive"], labels["age"]].compactMap { $0 }.joined(separator: " · ")
            )
        }
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        guard let apiKey, !apiKey.isEmpty else { throw LLMError.missingKey(displayName) }
        var components = URLComponents(string: "https://api.elevenlabs.io/v1/text-to-speech/\(request.voice.voiceID)")!
        components.queryItems = [URLQueryItem(name: "output_format", value: "mp3_44100_128")]
        var http = URLRequest(url: components.url!)
        http.httpMethod = "POST"
        http.timeoutInterval = 90
        http.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let modelID = request.voice.model ?? model
        let body: [String: Any] = [
            "text": request.text,
            "model_id": modelID,
            // v3 only takes stability 0 (Creative), 0.5 (Natural) or 1 (Robust).
            "voice_settings": ["stability": modelID.hasPrefix("eleven_v3") ? 0.5 : 0.45, "similarity_boost": 0.75],
        ]
        http.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: http)
        try HTTP.check(response, data)
        try data.write(to: url, options: .atomic)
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
            throw LLMError.unavailable("\(model) sent audio in a format Line Learner can't play (\(contentType.isEmpty ? kind.rawValue : contentType)). Choose another model in Settings → Voices.")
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
