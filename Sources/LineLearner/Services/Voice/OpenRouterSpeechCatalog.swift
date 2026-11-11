import Foundation
import LineLearnerCore

/// OpenRouter's text-to-speech models and their voices, fetched live from the public models API
/// (`/api/v1/models?output_modalities=speech` publishes each model's `supported_voices`).
///
/// OpenRouter doesn't say which voice is which gender or style, so this also carries casting
/// hints: Google's published descriptions for Gemini voices, plus name patterns for the rest.
nonisolated enum OpenRouterSpeechCatalog {
    /// High quality, inexpensive, and 30 distinct voices, so a whole cast can each get their own.
    /// It also says the line exactly as written and takes its direction separately, where the
    /// 3.1 preview before it read both from one prompt and now and then spoke more than the line.
    static let defaultModel = "google/gemini-3.8-flash-tts"

    /// Roughly what's spoken by the other characters in a full-length play (about two hours).
    static let charactersInAPlay = 100_000

    /// Earlier defaults that OpenRouter no longer offers; settings holding these are migrated.
    static let retiredModels: Set<String> = ["openai/gpt-4o-mini-tts-2025-12-15", "openai/gpt-4o-mini-tts"]

    /// Models with a better successor that has the same voices. Settings and castings holding one
    /// use the successor instead, so nobody needs to recast.
    static let superseded = ["google/gemini-3.1-flash-tts-preview": "google/gemini-3.8-flash-tts"]

    /// The model to render with for one saved in settings or a casting.
    static func current(_ model: String) -> String { superseded[model] ?? model }

    /// Whether a model takes a short note on delivery ("whispering", "gruff, impatient") apart
    /// from the words to say. The rest would ignore it or, worse, read it out.
    static func takesDirection(_ model: String) -> Bool {
        let model = current(model)
        return model.hasPrefix("google/gemini") || model.hasPrefix("fish-audio/")
    }

    struct Model: Decodable, Identifiable, Hashable, Sendable {
        var id: String
        var name: String?
        var description: String?
        var pricing: [String: String]?
        var supportedVoices: [String]?

        enum CodingKeys: String, CodingKey {
            case id, name, description, pricing
            case supportedVoices = "supported_voices"
        }

        /// Display name without the "Provider: " prefix.
        var shortName: String {
            guard let name else { return id }
            return name.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? name
        }

        /// Approximate USD per million characters of script. Includes generated-audio pricing where
        /// the model bills it (≈1.8 audio tokens per character of speech), which usually dominates.
        var dollarsPerMillionCharacters: Double? {
            let prompt = pricing?["prompt"].flatMap(Double.init) ?? 0
            let completion = pricing?["completion"].flatMap(Double.init) ?? 0
            guard prompt > 0 || completion > 0 else { return nil }
            return (prompt + completion * 1.8) * 1_000_000
        }

        var isFree: Bool { id.hasSuffix(":free") }
    }

    // MARK: Fetching (cached)

    private actor Cache {
        var models: [Model] = []
        var fetchedAt = Date.distantPast
        func get() -> [Model]? { Date().timeIntervalSince(fetchedAt) < 600 && !models.isEmpty ? models : nil }
        func set(_ m: [Model]) { models = m; fetchedAt = .now }
    }
    private static let cache = Cache()

    static func models() async throws -> [Model] {
        if let cached = await cache.get() { return cached }
        let url = URL(string: "https://openrouter.ai/api/v1/models?output_modalities=speech")!
        let (data, response) = try await URLSession.shared.data(from: url)
        try HTTP.check(response, data)
        struct List: Decodable { var data: [Model] }
        let models = try JSONDecoder().decode(List.self, from: data).data
        await cache.set(models)
        return models
    }

    // MARK: Voices

    /// The voices for a model, English (or the user's language) first, with casting hints.
    static func voices(for modelID: String) async throws -> [VoiceInfo] {
        guard let model = try await models().first(where: { $0.id == modelID }) else {
            throw VoiceError.unavailable("OpenRouter doesn't list a speech model called “\(modelID)”. Choose one in Settings → Voices.")
        }
        // Sesame's "conversational" voices improvise around the text ("I told you, right, you know…"),
        // which is no use for learning exact lines; its "read speech" voices say what's written.
        let names = (model.supportedVoices ?? []).filter { !(model.id.hasPrefix("sesame/") && $0.hasPrefix("conversational")) }
        // Some models (e.g. Fish Audio) take no preset voice: offer a single default.
        guard !names.isEmpty else {
            return [VoiceInfo(id: "", name: "Default", quality: 3, detail: model.shortName)]
        }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return names
            .filter { spokenLanguage(of: $0).map { $0 == language || $0 == "en" } ?? true }
            .map { info(for: $0, model: model) }
    }

    static func info(for voice: String, model: Model) -> VoiceInfo {
        if let hint = geminiVoices[voice] {
            return VoiceInfo(id: voice, name: voice, gender: hint.gender, age: hint.age, quality: 3, detail: hint.style)
        }
        let (gender, age) = guessGenderAndAge(voice)
        return VoiceInfo(id: voice, name: prettyName(voice), gender: gender, age: age, quality: 3, detail: model.shortName)
    }

    /// Google's published character for each Gemini TTS voice.
    static let geminiVoices: [String: (gender: Gender, age: AgeGroup, style: String)] = [
        "Zephyr": (.female, .unknown, "Bright"), "Puck": (.male, .unknown, "Upbeat"), "Charon": (.male, .unknown, "Informative"),
        "Kore": (.female, .unknown, "Firm"), "Fenrir": (.male, .unknown, "Excitable"), "Leda": (.female, .teen, "Youthful"),
        "Orus": (.male, .unknown, "Firm"), "Aoede": (.female, .unknown, "Breezy"), "Callirrhoe": (.female, .unknown, "Easy-going"),
        "Autonoe": (.female, .unknown, "Bright"), "Enceladus": (.male, .unknown, "Breathy"), "Iapetus": (.male, .unknown, "Clear"),
        "Umbriel": (.male, .unknown, "Easy-going"), "Algieba": (.male, .unknown, "Smooth"), "Despina": (.female, .unknown, "Smooth"),
        "Erinome": (.female, .unknown, "Clear"), "Algenib": (.male, .elder, "Gravelly"), "Rasalgethi": (.male, .unknown, "Informative"),
        "Laomedeia": (.female, .unknown, "Upbeat"), "Achernar": (.female, .unknown, "Soft"), "Alnilam": (.male, .unknown, "Firm"),
        "Schedar": (.male, .unknown, "Even"), "Gacrux": (.female, .elder, "Mature"), "Pulcherrima": (.female, .unknown, "Forward"),
        "Achird": (.male, .unknown, "Friendly"), "Zubenelgenubi": (.male, .unknown, "Casual"), "Vindemiatrix": (.female, .unknown, "Gentle"),
        "Sadachbia": (.male, .unknown, "Lively"), "Sadaltager": (.male, .unknown, "Knowledgeable"), "Sulafat": (.female, .unknown, "Warm"),
    ]

    static let femaleNames: Set<String> = [
        "tara", "leah", "jess", "mia", "eve", "ara", "harper", "valeria", "soleil", "thalia", "amalthea", "andromeda", "asteria",
        "athena", "aurora", "callista", "cora", "cordelia", "delia", "electra", "harmonia", "helena", "hera", "iris", "janus", "juno",
        "luna", "minerva", "ophelia", "pandora", "phoebe", "selene", "theia", "vesta", "alexis", "bree", "brittany", "brooke",
        "bella", "heart", "jessica", "kore", "nicole", "nova", "sarah", "sky", "emma", "isabella", "alice", "lily", "aoede", "river",
    ]
    static let maleNames: Set<String> = [
        "leo", "dan", "zac", "rex", "sal", "klaus", "paul", "bruce", "cliff", "cole", "colin", "apollo", "arcas", "aries", "atlas",
        "draco", "hermes", "hyperion", "jupiter", "mars", "neptune", "odysseus", "orion", "orpheus", "pluto", "saturn", "zeus",
        "adam", "echo", "eric", "fenrir", "liam", "michael", "onyx", "puck", "santa", "george", "lewis", "daniel", "fable",
    ]

    /// Gender/age from voice naming conventions: Kokoro "af_…/bm_…", MiniMax "English_radiant_girl",
    /// Deepgram "aura-2-thalia-en", or a plain first name.
    static func guessGenderAndAge(_ voice: String) -> (Gender, AgeGroup) {
        let lower = voice.lowercased()
        if let m = lower.wholeMatch(of: #/[abefhijpz]([fm])_[a-z0-9]+/#) { return (m.1 == "f" ? .female : .male, .unknown) }
        let words = Set(lower.split(whereSeparator: { !$0.isLetter }).map(String.init))
        let age: AgeGroup = !words.isDisjoint(with: ["girl", "boy", "kid", "child", "young"]) ? .teen
            : !words.isDisjoint(with: ["old", "elder", "grandpa", "grandma", "senior"]) ? .elder : .unknown
        if !words.isDisjoint(with: ["girl", "woman", "lady", "female", "queen", "mom", "sister"]) { return (.female, age) }
        if !words.isDisjoint(with: ["boy", "man", "guy", "bloke", "male", "gentleman", "king", "dad", "brother"]) { return (.male, age) }
        if !words.isDisjoint(with: femaleNames) { return (.female, age) }
        if !words.isDisjoint(with: maleNames) { return (.male, age) }
        return (.unknown, age)
    }

    /// "es-MX-Valeria:MAI-Voice-2" → "es"; "aura-2-agathe-fr" → "fr"; "en_paul_sad" → "en"; unknown → nil.
    static func spokenLanguage(of voice: String) -> String? {
        // Kokoro: first letter is the language (a American, b British, j Japanese…), second the gender.
        let kokoro: [Character: String] = ["a": "en", "b": "en", "e": "es", "f": "fr", "h": "hi", "i": "it", "j": "ja", "p": "pt", "z": "zh"]
        if voice.wholeMatch(of: #/[abefhijpz][fm]_[a-z0-9]+/#) != nil, let first = voice.first { return kokoro[first] }
        if let m = voice.firstMatch(of: #/^([a-z]{2})-[A-Z]{2}-/#) { return String(m.1) }
        if let m = voice.firstMatch(of: #/-([a-z]{2})$/#) { return String(m.1) }
        if let m = voice.firstMatch(of: #/^([a-z]{2})_[a-z]+_/#) { return String(m.1) }
        if voice.hasPrefix("English_") { return "en" }
        return nil
    }

    /// "aura-2-thalia-en" → "Thalia", "English_radiant_girl" → "Radiant Girl", "en-US-Harper:MAI-Voice-2" → "Harper".
    static func prettyName(_ voice: String) -> String {
        var v = voice
        if let colon = v.firstIndex(of: ":") { v = String(v[..<colon]) }
        v = v.replacing(#/^(aura-2-|flux-)/#, with: "")
            .replacing(#/-(en|fr|es|de|it|ja|nl|pt)$/#, with: "")
            .replacing(#/^[a-z]{2}-[A-Z]{2}-/#, with: "")
            .replacing(#/^English_/#, with: "")
            .replacing(#/^[abefhijpz][fm]_/#, with: "")
        return v.split(whereSeparator: { $0 == "_" || $0 == "-" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
