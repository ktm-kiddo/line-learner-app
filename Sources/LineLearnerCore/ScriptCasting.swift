import Foundation

/// Assigns every character a distinct, fitting voice.
///
/// Each character's casting note is read for how they should sound (deep, gentle, nervous,
/// commanding, an accent…) and matched against what's known of each voice, along with gender,
/// age and quality. The play is then cast as a whole by `CastingDirector`: leads get first pick,
/// and characters who talk to each other are kept from sounding alike. When voices run out (a
/// cast of 20 with 6 system voices), reused voices are pitch-shifted so no two sound identical.
public enum ScriptCasting {
    /// A voice on offer.
    public struct Voice: Sendable {
        public var id: String
        public var name: String
        public var gender: Gender
        public var age: AgeGroup
        /// 0 default, 1 enhanced, 2 premium: better voices are preferred.
        public var quality: Int
        /// "en-GB": where its accent is from.
        public var locale: String
        /// How it sounds, in words ("deep authoritative"), read like a casting note.
        public var description: String

        public init(id: String, name: String, gender: Gender, age: AgeGroup = .unknown, quality: Int = 0, locale: String = "", description: String = "") {
            (self.id, self.name, self.gender, self.age, self.quality, self.locale, self.description) = (id, name, gender, age, quality, locale, description)
        }

        public var character: VoiceCharacter {
            var character = CastingNote.read(description)
            if locale.count >= 5 { character.region = String(locale.suffix(2)) }
            return character
        }
    }

    public struct Result: Sendable {
        public var voices: [UUID: VoiceSelection]
        public var narrator: VoiceSelection?
    }

    public static func cast(
        script: Script,
        voices: [Voice],
        providerID: String,
        model: String? = nil,
        supportsPitch: Bool,
        onlyUncast: Bool = false,
        homeRegion: String? = Locale.current.region?.identifier
    ) -> Result {
        guard !voices.isEmpty else { return Result(voices: [:], narrator: script.narrator) }
        let offered = voices.map { CastingDirector.Voice(id: $0.id, gender: $0.gender, age: $0.age, quality: $0.quality, character: $0.character) }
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
                                          homeRegion: homeRegion)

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

            result[role.id] = selection(best, for: part, reuse: reuse, providerID: providerID, model: model, supportsPitch: supportsPitch)
        }

        // Narrator: calm, high quality, and ideally a voice no character uses.
        let narratorVoice = voices.max { a, b in
            // Reuse is penalised hard: the narrator must never sound like a character.
            let sa = Double(a.quality) * 2 + accentBonus(a, homeRegion) - Double(uses[a.id, default: 0]) * 20 + (a.gender == .unknown ? 0.5 : 0)
            let sb = Double(b.quality) * 2 + accentBonus(b, homeRegion) - Double(uses[b.id, default: 0]) * 20 + (b.gender == .unknown ? 0.5 : 0)
            return sa < sb
        }
        let narrator = narratorVoice.map {
            VoiceSelection(providerID: providerID, voiceID: $0.id, displayName: $0.name, model: model, rate: 1.08, pitch: 1)
        }
        return Result(voices: result, narrator: narrator)
    }

    /// A voice as one character would have it: as it is, at its own pitch and speed. Age and
    /// the casting note choose the voice; they don't bend it (shifting a voice to sound like a
    /// child or an old man only made it sound processed). The one change: a voice shared because
    /// the cast outnumbers the voices is pitched a little apart for each extra character who has
    /// it (`reuse` of them so far), so no two sound the same.
    static func selection(_ voice: Voice, for part: CastingDirector.Part, reuse: Int, providerID: String, model: String?,
                          supportsPitch: Bool) -> VoiceSelection {
        var pitch = 1.0
        if supportsPitch, reuse > 0 {
            // Alternately up and down, in widening steps.
            let step = Double((reuse + 1) / 2) * 0.09
            pitch += reuse.isMultiple(of: 2) ? -step : step
        }
        return VoiceSelection(providerID: providerID, voiceID: voice.id, displayName: voice.name, model: model,
                              pitch: min(2, max(0.5, pitch)))
    }

    // MARK: Auditions

    /// The voices to audition for one character, best first: those that suit them, allowing for
    /// who else already has each voice and how much the two talk to each other. The voice they
    /// have now comes first, so there's always something to compare the others with.
    public static func auditions(
        for roleID: UUID,
        in script: Script,
        voices: [Voice],
        providerID: String,
        model: String? = nil,
        supportsPitch: Bool,
        count: Int = 3,
        homeRegion: String? = Locale.current.region?.identifier
    ) -> [VoiceSelection] {
        guard let role = script.character(roleID) else { return [] }
        let part = CastingDirector.part(for: role)
        let together = CastingDirector.conversations(in: script)
        let characters = Dictionary(voices.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Who else has which voice.
        let others = script.characters.filter { $0.isIndividual && $0.id != roleID }
            .compactMap { other in other.voice.flatMap { $0.providerID == providerID ? (other.id, $0.voiceID) : nil } }
        func score(_ voice: Voice) -> Double {
            let offered = CastingDirector.Voice(id: voice.id, gender: voice.gender, age: voice.age, quality: voice.quality, character: voice.character)
            var total = CastingDirector.fit(offered, for: part, homeRegion: homeRegion)
            for (other, theirs) in others {
                let talk = together[[roleID, other]] ?? 0
                if theirs == voice.id {
                    total -= 5 + 12 * talk
                } else if let their = characters[theirs], their.gender == voice.gender {
                    total -= 2.5 * talk * voice.character.likeness(to: their.character)
                }
            }
            return total
        }
        let current = role.voice.flatMap { $0.providerID == providerID ? $0 : nil }
        let ranked = voices.filter { $0.id != current?.voiceID }.sorted { score($0) > score($1) }
        let fresh = ranked.prefix(max(0, count - (current == nil ? 0 : 1))).map { voice in
            selection(voice, for: part, reuse: others.filter { $0.1 == voice.id }.count, providerID: providerID, model: model, supportsPitch: supportsPitch)
        }
        return [current].compactMap { $0 } + fresh
    }

    /// The line to audition a character with: one of their own, long enough to hear the voice
    /// and short enough to hear three of them in a row.
    public static func auditionLine(for roleID: UUID, in script: Script) -> String? {
        let lines = script.blocks.filter { $0.kind == .dialogue && $0.characterID == roleID }.map(\.spokenText)
            .filter { $0.contains(where: \.isLetter) }
        func words(_ line: String) -> Int { line.split(separator: " ").count }
        // The first that's a good length; failing that, the one nearest to it.
        return lines.first { (8...24).contains(words($0)) } ?? lines.min { abs(words($0) - 14) < abs(words($1) - 14) }
    }

    /// Voices in the user's own accent come first (American voices for an American); other
    /// accents are used once those run out, rather than reusing a voice.
    static func accentBonus(_ voice: Voice, _ homeRegion: String?) -> Double {
        guard let homeRegion, voice.locale.count >= 5 else { return 0 }
        return voice.locale.hasSuffix(homeRegion) ? 2 : 0
    }
}
