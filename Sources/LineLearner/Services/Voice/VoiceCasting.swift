import Foundation
import LineLearnerCore

/// Assigns every character a distinct, fitting voice.
///
/// Each character's casting note is read for how they should sound (deep, gentle, nervous,
/// commanding, an accent…) and matched against what's known of each voice, along with gender,
/// age and quality. The play is then cast as a whole by `CastingDirector`: leads get first pick,
/// and characters who talk to each other are kept from sounding alike. When voices run out (a
/// cast of 20 with 6 system voices), reused voices are pitch-shifted so no two sound identical.
nonisolated enum VoiceCasting {
    struct Result {
        var voices: [UUID: VoiceSelection]
        var narrator: VoiceSelection?
    }

    static func cast(
        script: Script,
        voices: [VoiceInfo],
        providerID: String,
        model: String? = nil,
        supportsPitch: Bool,
        onlyUncast: Bool = false
    ) -> Result {
        guard !voices.isEmpty else { return Result(voices: [:], narrator: script.narrator) }
        let offered = voices.map { CastingDirector.Voice(id: $0.id, gender: $0.gender, age: $0.age, quality: $0.quality, character: character(of: $0, providerID: providerID)) }
        let known = Set(voices.map(\.id))
        let roles = script.characters.filter(\.isIndividual)
        let parts = roles.compactMap { role -> CastingDirector.Part? in
            var part = CastingDirector.part(for: role)
            if onlyUncast, let voice = role.voice {
                // Already cast: they keep their voice, and the others are cast around them.
                guard voice.providerID == providerID, known.contains(voice.voiceID) else { return nil }
                part.fixedVoice = voice.voiceID
            }
            return part
        }
        let lines = Dictionary(uniqueKeysWithValues: roles.map { ($0.id, script.lineCount(for: $0.id)) })
        let chosen = CastingDirector.cast(parts: parts, voices: offered, lines: lines, together: CastingDirector.conversations(in: script),
                                          homeRegion: Locale.current.region?.identifier)

        var uses: [String: Int] = [:]
        for part in parts { if let voice = part.fixedVoice { uses[voice, default: 0] += 1 } }
        var result: [UUID: VoiceSelection] = [:]
        let byID = Dictionary(voices.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let wanted = Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0) })
        // Leads first, so it's the smaller parts whose shared voices are shifted.
        for role in roles.sorted(by: { (lines[$0.id] ?? 0) > (lines[$1.id] ?? 0) }) {
            guard let id = chosen[role.id], let best = byID[id], let part = wanted[role.id] else { continue }
            let reuse = uses[best.id, default: 0]
            uses[best.id] = reuse + 1

            var pitch = 1.0, rate = 1.0
            if supportsPitch {
                switch part.age {
                case .child: pitch = 1.32; rate = 1.06
                case .teen: pitch = 1.12; rate = 1.03
                case .elder: pitch = 0.88; rate = 0.9
                default: break
                }
                // Nudge the voice towards the note where it falls short: deeper for a giant, quicker for an excitable child.
                let has = character(of: best, providerID: providerID)
                pitch += 0.07 * max(-1, min(1, part.character.pitch - has.pitch))
                rate += 0.04 * max(-1, min(1, part.character.energy - has.energy))
                // Differentiate reused voices: alternate up/down in widening steps.
                if reuse > 0 {
                    let step = Double((reuse + 1) / 2) * 0.09
                    pitch += reuse.isMultiple(of: 2) ? -step : step
                }
            } else if part.age == .elder {
                rate = 0.92
            }
            result[role.id] = VoiceSelection(providerID: providerID, voiceID: best.id, displayName: best.name, model: model,
                                             rate: rate, pitch: min(2, max(0.5, pitch)))
        }

        // Narrator: calm, high quality, and ideally a voice no character uses.
        let narratorVoice = voices.max { a, b in
            // Reuse is penalised hard: the narrator must never sound like a character.
            let sa = Double(a.quality) * 2 + accentBonus(a) - Double(uses[a.id, default: 0]) * 20 + (a.gender == .unknown ? 0.5 : 0)
            let sb = Double(b.quality) * 2 + accentBonus(b) - Double(uses[b.id, default: 0]) * 20 + (b.gender == .unknown ? 0.5 : 0)
            return sa < sb
        }
        let narrator = narratorVoice.map {
            VoiceSelection(providerID: providerID, voiceID: $0.id, displayName: $0.name, model: model, rate: 1.08, pitch: 1)
        }
        return Result(voices: result, narrator: narrator)
    }

    /// How a voice sounds, from its provider's description of it and where its accent is from.
    static func character(of voice: VoiceInfo, providerID: String) -> VoiceCharacter {
        var text = voice.detail
        if [KokoroProvider.providerID, KokoroProvider.legacyProviderID].contains(providerID), let style = KokoroProvider.styles[voice.id] {
            text += " " + style
        }
        var character = CastingNote.read(text)
        if voice.locale.count >= 5 { character.region = String(voice.locale.suffix(2)) }
        return character
    }

    /// Voices in the user's own accent come first (American Siri voices on an American Mac);
    /// other accents are used once those run out, rather than reusing a voice.
    static func accentBonus(_ voice: VoiceInfo) -> Double {
        guard let region = Locale.current.region?.identifier, voice.locale.count >= 5 else { return 0 }
        return voice.locale.hasSuffix(region) ? 2 : 0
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
