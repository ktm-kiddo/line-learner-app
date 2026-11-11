import Foundation
import LineLearnerCore

/// Casts a script with one provider's voices (see `ScriptCasting`), and the words that direct
/// voices that take direction.
nonisolated enum VoiceCasting {
    typealias Result = ScriptCasting.Result

    static func cast(
        script: Script,
        voices: [VoiceInfo],
        providerID: String,
        model: String? = nil,
        supportsPitch: Bool,
        onlyUncast: Bool = false
    ) -> Result {
        let offered = voices.map {
            ScriptCasting.Voice(id: $0.id, name: $0.name, gender: $0.gender, age: $0.age, quality: $0.quality, locale: $0.locale,
                                description: description(of: $0, providerID: providerID))
        }
        return ScriptCasting.cast(script: script, voices: offered, providerID: providerID, model: model,
                                  supportsPitch: supportsPitch, onlyUncast: onlyUncast)
    }

    /// How a voice sounds, in its provider's words.
    static func description(of voice: VoiceInfo, providerID: String) -> String {
        var text = voice.detail
        if [KokoroProvider.providerID, KokoroProvider.legacyProviderID].contains(providerID), let style = KokoroProvider.styles[voice.id] {
            text += " " + style
        }
        return text
    }

    /// Persona text used to direct instruction-following voices.
    /// Used until the narrator is given a casting note of their own.
    static let defaultNarratorNote = "a calm, neutral stage narrator"

    static func narratorPersona(for script: Script) -> String {
        let note = script.narratorNote.trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? defaultNarratorNote : note
    }

    static func persona(for role: Role) -> String {
        if !role.descriptor.isEmpty { return role.descriptor }
        return CharacterProfiler.defaultDescriptor(role, markedAge: nil)
    }

    /// The persona for a particular voice. Breeze designs its voice from this text, so it gets
    /// both the age and gender the script implies and the casting note ("young boy; her grandson").
    static func persona(for role: Role, voice: VoiceSelection) -> String {
        guard voice.providerID == BreezeProvider.providerID else { return persona(for: role) }
        let who = CharacterProfiler.defaultDescriptor(role, markedAge: nil)
        let parts = [who == "adult" ? "" : who, role.descriptor.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
        return parts.isEmpty ? "a natural adult voice" : parts.joined(separator: "; ")
    }
}
