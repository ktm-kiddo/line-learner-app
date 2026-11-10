import Foundation
import LineLearnerCore

/// Assigns every character a distinct, fitting voice.
///
/// Leads are cast first so they get the best matches. Each voice is scored on gender fit,
/// age fit and quality, with a heavy penalty for reuse. When voices run out (a cast of 20 with
/// 6 system voices), reused voices are pitch-shifted so no two characters sound identical.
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
        var uses: [String: Int] = [:]
        var result: [UUID: VoiceSelection] = [:]

        if onlyUncast {
            for role in script.characters { if let v = role.voice, v.providerID == providerID { uses[v.voiceID, default: 0] += 1 } }
        }

        let ranked = script.characters.filter(\.isIndividual).sorted { script.lineCount(for: $0.id) > script.lineCount(for: $1.id) }

        for role in ranked {
            if onlyUncast, role.voice != nil { continue }
            let best = voices.max { score($0, for: role, uses: uses) < score($1, for: role, uses: uses) }!
            let reuse = uses[best.id, default: 0]
            uses[best.id] = reuse + 1

            var pitch = 1.0, rate = 1.0
            if supportsPitch {
                switch role.age {
                case .child: pitch = 1.32; rate = 1.06
                case .teen: pitch = 1.12; rate = 1.03
                case .elder: pitch = 0.88; rate = 0.9
                default: break
                }
                // Differentiate reused voices: alternate up/down in widening steps.
                if reuse > 0 {
                    let step = Double((reuse + 1) / 2) * 0.09
                    pitch += reuse.isMultiple(of: 2) ? -step : step
                }
            } else if role.age == .elder {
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

    static func score(_ voice: VoiceInfo, for role: Role, uses: [String: Int]) -> Double {
        var s = Double(voice.quality) * 1.5
        switch (role.gender, voice.gender) {
        case (.unknown, _): s += 0
        case (_, .unknown): s += 1
        case let (a, b) where a == b: s += 4
        default: s -= 6
        }
        // Children's voices sit high; a pitched-up female voice sounds far more natural than a male one.
        if role.gender == .unknown {
            if role.age == .child && voice.gender == .female { s += 2 }
            if role.age == .teen && voice.gender == .female { s += 0.5 }
        }
        if voice.age != .unknown {
            if voice.age == role.age { s += 2 } else if role.age == .child && voice.age == .teen { s += 1.5 }
        }
        s += accentBonus(voice)
        s -= Double(uses[voice.id, default: 0]) * 5
        // Deterministic tie-break so re-casting is stable.
        s += Double(voice.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }) / 1_000_000
        return s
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
