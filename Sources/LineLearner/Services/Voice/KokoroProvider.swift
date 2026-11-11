import AVFoundation
import Foundation
import KokoroVoice
import LineLearnerCore

/// Kokoro-82M, run on this Mac by the app's own engine (see `KokoroEngine`). Free, private, offline.
///
/// Speed is rendered in natively (Kokoro's own speaking rate sounds better than stretching),
/// and pitch is applied afterwards like Apple voices: set by hand in the Cast panel, or by casting
/// to tell apart characters who have to share a voice.
nonisolated struct KokoroProvider: SpeechProvider {
    static let providerID = KokoroVoices.providerID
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
        guard KokoroVoices.voice(voice.voiceID) != nil else { throw KokoroError.unknownVoice(voice.voiceID) }
        if abs(voice.pitch - 1) < 0.01 {
            try await KokoroEngine.shared.render(request.text, voice: voice.voiceID, speed: voice.rate, to: url)
        } else {
            let plain = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
            defer { try? FileManager.default.removeItem(at: plain) }
            // Uncompressed: it's only a step on the way, so the clip is encoded once.
            try await KokoroEngine.shared.render(request.text, voice: voice.voiceID, speed: voice.rate, to: plain, compressed: false)
            try await AudioEffects.convert(plain, to: url, pitch: voice.pitch)
        }
    }

    // MARK: Voices

    /// How each voice comes across to the ear, for casting (see `VoiceCasting`).
    static let styles = Dictionary(uniqueKeysWithValues: KokoroVoices.all.map { ($0.id, $0.style) })

    static let voices: [VoiceInfo] = KokoroVoices.all.map { voice in
        VoiceInfo(id: voice.id, name: voice.name, gender: voice.isFemale ? .female : .male, age: .adult,
                  locale: voice.locale, quality: voice.quality,
                  detail: "\(voice.isBritish ? "British" : "American") · grade \(voice.grade)")
    }
}
