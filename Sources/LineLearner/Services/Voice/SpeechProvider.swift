import Foundation
import LineLearnerCore

/// A voice a provider offers.
nonisolated struct VoiceInfo: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var gender: Gender = .unknown
    var age: AgeGroup = .unknown
    var locale: String = ""
    /// 0 default, 1 enhanced, 2 premium — used to prefer better voices when casting.
    var quality: Int = 0
    var detail: String = ""
}

/// One line to render.
nonisolated struct SpeechRequest: Hashable, Sendable {
    var text: String
    var voice: VoiceSelection
    /// Acting direction for providers that take instructions ("without looking up; whispering").
    var direction: String?
    /// Who is speaking ("anxious 8-year-old boy"), for providers that take instructions.
    var persona: String?

    /// Speed is rendered into the audio only for on-device voices, where re-rendering is free and
    /// the synthesiser's own speaking rate sounds most natural. Cloud voices render at normal speed
    /// and are sped up at playback, so moving a speed slider never costs money or discards audio.
    var rendersSpeed: Bool { [AppleSpeechProvider.providerID, KokoroProvider.providerID, KokoroProvider.legacyProviderID].contains(voice.providerID) }
    /// Made on this Mac (Apple, Kokoro, a recording): free, and limited by this Mac's CPU.
    var isOnDevice: Bool {
        [AppleSpeechProvider.providerID, KokoroProvider.providerID, KokoroProvider.legacyProviderID, BreezeProvider.providerID, RecordingProvider.providerID]
            .contains(voice.providerID)
    }
    /// The speed baked into the rendered file.
    var renderedRate: Double { rendersSpeed ? voice.rate : 1 }
    /// The speed to apply on top of the file when playing or exporting it.
    var playbackRate: Double { rendersSpeed ? 1 : voice.rate }

    /// Stable identity for the audio cache. Anything that changes the rendered sound must be in here.
    var cacheKey: String {
        [voice.providerID, voice.model ?? "", voice.voiceID, String(format: "%.2f", renderedRate), String(format: "%.2f", voice.pitch),
         direction ?? "", persona ?? "", text].joined(separator: "\u{1F}")
    }
}

/// Anything that can turn text into an audio file.
///
/// Every provider — including Apple's on-device voices — renders to a file. That single decision
/// unifies playback, caching, prefetching and export into one pipeline.
nonisolated protocol SpeechProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var fileExtension: String { get }
    /// The file type this request renders to, when it can differ by model.
    func fileExtension(for request: SpeechRequest) -> String
    /// Whether the persona and acting direction reach the voice (only instruction-following
    /// models). When they don't, they're left out of the cache key: editing a casting note or a
    /// parenthetical then doesn't re-render (and re-charge) lines that would sound the same.
    func usesInstructions(for request: SpeechRequest) -> Bool
    /// The request as the audio cache should see it: only what changes the rendered sound.
    func keyed(_ request: SpeechRequest) -> SpeechRequest
    /// Whether this provider is set up (signed in, or its model is downloaded).
    var isReady: Bool { get }
    /// The menu item that gets it ready ("Download Kokoro…", "Sign In to OpenRouter…").
    var setupLabel: String { get }
    var supportsPitch: Bool { get }
    func voices() async throws -> [VoiceInfo]
    func synthesize(_ request: SpeechRequest, to url: URL) async throws
}

nonisolated extension SpeechProvider {
    var supportsPitch: Bool { false }
    var setupLabel: String { "Set Up \(displayName)…" }
    func fileExtension(for request: SpeechRequest) -> String { fileExtension }
    func usesInstructions(for request: SpeechRequest) -> Bool { false }
    func keyed(_ request: SpeechRequest) -> SpeechRequest {
        guard !usesInstructions(for: request) else { return request }
        var keyed = request
        keyed.persona = nil
        keyed.direction = nil
        return keyed
    }
}
