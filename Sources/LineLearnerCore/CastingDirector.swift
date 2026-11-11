import Foundation

/// How a voice sounds, or how a casting note asks one to sound. Each quality runs from −1 to 1,
/// with 0 meaning "nothing said about it".
public struct VoiceCharacter: Hashable, Sendable {
    /// Deep (−1) to high (1).
    public var pitch = 0.0
    /// Gruff or cold (−1) to warm and gentle (1).
    public var warmth = 0.0
    /// Calm or weary (−1) to lively (1).
    public var energy = 0.0
    /// Timid (−1) to commanding (1).
    public var authority = 0.0
    /// Where the accent is from, as a region code ("GB", "US"), if that's known.
    public var region: String?
    /// What the words say about who is speaking, when they say it.
    public var gender = Gender.unknown
    public var age = AgeGroup.unknown

    public init() {}

    var qualities: [Double] { [pitch, warmth, energy, authority] }

    /// How well a voice suits a note: agreement on what the note asks for counts for it, the
    /// opposite counts against it, and what either leaves unsaid counts for nothing.
    func agreement(with voice: VoiceCharacter) -> Double {
        zip(qualities, voice.qualities).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// How alike two voices sound, 0 to 1, going by what's known of both.
    func likeness(to other: VoiceCharacter) -> Double {
        let gap = zip(qualities, other.qualities).reduce(0) { $0 + abs($1.0 - $1.1) }
        return max(0, 1 - gap / 2.5)
    }
}

/// Reads a casting note ("a gruff old sea captain with a Scottish accent"), or a voice's own
/// description ("Deep, authoritative"), for how it should sound.
public enum CastingNote {
    public static func read(_ text: String) -> VoiceCharacter {
        var result = VoiceCharacter()
        var totals = [0.0, 0.0, 0.0, 0.0]
        var female = 0, male = 0
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        for (i, word) in words.enumerated() {
            // "An 8-year-old" isn't old.
            if word == "old", i > 0, ["year", "years"].contains(words[i - 1]) { continue }
            // "not shy", "never loud": the opposite of what the word says.
            let negated = i > 0 && ["not", "never", "isn't", "no", "hardly"].contains(words[i - 1])
            // "very stern" counts for more, "a bit nervous" for less.
            let degree = i > 0 ? (["very", "extremely", "really", "terribly"].contains(words[i - 1]) ? 1.4
                : ["slightly", "bit", "little", "somewhat", "rather"].contains(words[i - 1]) ? 0.6 : 1) : 1
            if let q = qualities[word] ?? qualities[stem(word)] {
                for k in 0..<4 { totals[k] += q[k] * (negated ? -0.7 : degree) }
            }
            if let place = accents[word] { result.region = place }
            // "Her grandson" and "his wife" are about someone else, so pronouns don't count.
            let upper = word.uppercased()
            if CharacterProfiler.femaleWords.contains(upper) { female += 1 }
            if CharacterProfiler.maleWords.contains(upper) { male += 1 }
            if result.age == .unknown {
                if CharacterProfiler.elderWords.contains(upper) || ["elder", "retired", "wizened"].contains(word) { result.age = .elder }
                else if CharacterProfiler.teenWords.contains(upper) { result.age = .teen }
                else if ["KID", "CHILD", "BOY", "GIRL", "TODDLER"].contains(upper) { result.age = .child }
            }
        }
        // "South African", "New Zealand": two words.
        let joined = words.joined(separator: " ")
        for (phrase, place) in [("south african", "ZA"), ("new zealand", "NZ"), ("new york", "US"), ("deep south", "US")] where joined.contains(phrase) {
            result.region = place
        }
        // A number is an age: "an anxious 8-year-old", "in her seventies".
        if let years = text.firstMatch(of: #/\b(\d{1,3})s?\b/#).flatMap({ Int($0.1) }) {
            result.age = years < 13 ? .child : years < 20 ? .teen : years < 65 ? .adult : .elder
        } else if ["sixties", "seventies", "eighties", "nineties"].contains(where: joined.contains) {
            result.age = .elder
        }
        if female != male { result.gender = female > male ? .female : .male }
        (result.pitch, result.warmth, result.energy, result.authority) = (clamp(totals[0]), clamp(totals[1]), clamp(totals[2]), clamp(totals[3]))
        return result
    }

    private static func clamp(_ value: Double) -> Double { min(1, max(-1, value)) }

    /// "gruffly" → "gruff", "commanding" → "command", "worried" → "worri" is no word, so only
    /// endings that leave a listed word are worth trying.
    private static func stem(_ word: String) -> String {
        for ending in ["ly", "ing", "ed", "s", "y"] where word.count > ending.count + 2 && word.hasSuffix(ending) {
            let cut = String(word.dropLast(ending.count))
            if qualities[cut] != nil { return cut }
        }
        return word
    }

    static let accents: [String: String] = [
        "british": "GB", "posh": "GB", "cockney": "GB", "london": "GB", "londoner": "GB", "scottish": "GB", "scots": "GB",
        "welsh": "GB", "yorkshire": "GB", "england": "GB", "american": "US", "southern": "US", "texan": "US", "texas": "US",
        "brooklyn": "US", "californian": "US", "midwestern": "US", "cowboy": "US", "irish": "IE", "dublin": "IE",
        "australian": "AU", "aussie": "AU", "indian": "IN", "kiwi": "NZ", "canadian": "CA",
    ]

    /// What a word says about pitch, warmth, energy and authority.
    static let qualities: [String: [Double]] = {
        var table: [String: [Double]] = [:]
        func add(_ words: String, _ pitch: Double, _ warmth: Double, _ energy: Double, _ authority: Double) {
            for word in words.split(separator: " ") { table[String(word)] = [pitch, warmth, energy, authority] }
        }
        // How the voice itself sounds.
        add("deep low bass baritone rumbling resonant", -0.8, 0, 0, 0.3)
        add("booming thunderous", -0.8, 0, 0.5, 0.7)
        add("gravelly gruff raspy rough hoarse husky growling grizzled", -0.6, -0.6, 0, 0.3)
        add("high squeaky shrill piping tiny small", 0.8, 0, 0.2, -0.3)
        add("light bright breezy airy sweet", 0.5, 0.4, 0.3, 0)
        add("soft gentle quiet breathy hushed tender mild", 0.1, 0.7, -0.5, -0.4)
        add("smooth silky mellow", -0.2, 0.5, -0.3, 0.1)
        add("clear crisp even neutral balanced informative", 0, 0, 0, 0.2)
        // Temperament.
        add("warm kind loving caring friendly motherly fatherly nurturing sympathetic patient", 0, 0.8, 0, 0)
        add("cheerful happy sunny jolly merry upbeat bubbly bouncy chirpy playful", 0.3, 0.6, 0.7, 0)
        add("energetic lively excitable excited hyper eager enthusiastic restless impatient dynamic", 0.2, 0.1, 0.9, 0)
        add("mischievous cheeky sly cunning trickster", 0.2, -0.1, 0.5, 0.1)
        add("calm serene steady relaxed thoughtful wise dreamy easygoing easy casual", -0.1, 0.4, -0.6, 0.1)
        add("tired weary sleepy slow lazy bored gloomy sad melancholy mournful", -0.2, 0, -0.8, -0.2)
        add("nervous anxious timid shy worried frightened scared meek fearful hesitant", 0.3, 0.2, 0.1, -0.9)
        add("stern strict firm commanding authoritative bossy proud regal imperious pompous forward", -0.2, -0.3, 0.1, 0.9)
        add("confident bold brave heroic fearless", -0.1, 0.1, 0.4, 0.6)
        add("cold cruel menacing sinister evil wicked villainous threatening icy ruthless", -0.4, -0.9, -0.1, 0.6)
        add("grumpy cranky cross angry bitter sour sarcastic surly irritable", -0.3, -0.7, 0.1, 0.3)
        add("youthful young", 0.4, 0.2, 0.4, -0.1)
        add("mature old elderly", -0.3, 0.1, -0.3, 0.2)
        // Who they are.
        add("king queen emperor empress general captain judge headmaster headmistress lord duke duchess boss", -0.2, -0.2, 0, 0.9)
        add("villain witch ogre monster wolf dragon tyrant bully", -0.4, -0.8, 0.2, 0.7)
        add("giant bear troll", -1, 0, -0.1, 0.5)
        add("mouse fairy elf pixie sprite bird kitten", 0.9, 0.4, 0.5, -0.3)
        add("narrator storyteller", 0, 0.3, -0.3, 0.3)
        add("teacher professor doctor wizard", -0.1, 0.2, -0.2, 0.6)
        add("clown jester fool", 0.3, 0.3, 0.9, -0.2)
        add("servant maid butler", 0, 0.2, -0.2, -0.5)
        add("hero heroine knight soldier", -0.1, 0.1, 0.4, 0.6)
        add("santa", -0.7, 0.8, 0.4, 0.3)
        return table
    }()
}

/// Casts a whole play at once, the way a director would: everyone gets the voice that fits them,
/// leads get first pick, and people who share scenes are kept from sounding alike.
public enum CastingDirector {
    public struct Part: Sendable {
        public var id: UUID
        public var gender: Gender
        public var age: AgeGroup
        public var character: VoiceCharacter
        /// The voice this part already has and keeps.
        public var fixedVoice: String?

        public init(id: UUID, gender: Gender, age: AgeGroup, character: VoiceCharacter, fixedVoice: String? = nil) {
            (self.id, self.gender, self.age, self.character, self.fixedVoice) = (id, gender, age, character, fixedVoice)
        }
    }

    public struct Voice: Sendable {
        public var id: String
        public var gender: Gender
        public var age: AgeGroup
        public var quality: Int
        public var character: VoiceCharacter

        public init(id: String, gender: Gender, age: AgeGroup, quality: Int, character: VoiceCharacter) {
            (self.id, self.gender, self.age, self.quality, self.character) = (id, gender, age, quality, character)
        }
    }

    /// The part for one character: what the script says of them, filled in from their casting
    /// note and (more faintly) their name, so GIANT is deep even with no note.
    public static func part(for role: Role) -> Part {
        var character = CastingNote.read(role.descriptor)
        let named = CastingNote.read(role.name)
        if character.qualities.allSatisfy({ $0 == 0 }) {
            (character.pitch, character.warmth, character.energy, character.authority) =
                (named.pitch * 0.6, named.warmth * 0.6, named.energy * 0.6, named.authority * 0.6)
        }
        return Part(id: role.id, gender: role.gender != .unknown ? role.gender : character.gender != .unknown ? character.gender : named.gender,
                    age: role.age != .unknown ? role.age : character.age, character: character)
    }

    /// How much each pair of characters talk to each other, 0 to 1: the share of the quieter
    /// one's lines that come next to the other's.
    public static func conversations(in script: Script) -> [Set<UUID>: Double] {
        var counts: [Set<UUID>: Double] = [:]
        var lines: [UUID: Double] = [:]
        var previous: UUID?
        for block in script.blocks {
            switch block.kind {
            case .sceneHeading: previous = nil
            case .dialogue:
                guard let speaker = block.characterID else { previous = nil; continue }
                lines[speaker, default: 0] += 1
                if let previous, previous != speaker { counts[[previous, speaker], default: 0] += 1 }
                previous = speaker
            default: break
            }
        }
        return counts.reduce(into: [:]) { result, pair in
            let fewest = pair.key.map { lines[$0] ?? 1 }.min() ?? 1
            result[pair.key] = min(1, pair.value / max(1, fewest))
        }
    }

    /// How well a voice fits a part on its own, before anyone else is considered.
    public static func fit(_ voice: Voice, for part: Part, homeRegion: String?) -> Double {
        var s = Double(voice.quality) * 1.5
        switch (part.gender, voice.gender) {
        case (.unknown, _): s += 0
        case (_, .unknown): s += 1
        case let (a, b) where a == b: s += 4
        default: s -= 6
        }
        // Children's voices sit high; a pitched-up female voice sounds far more natural than a male one.
        if part.gender == .unknown {
            if part.age == .child && voice.gender == .female { s += 2 }
            if part.age == .teen && voice.gender == .female { s += 0.5 }
        }
        if voice.age != .unknown, part.age != .unknown {
            if voice.age == part.age { s += 2.5 }
            else if part.age == .child && voice.age == .teen { s += 1.5 }
            // A grandfather's voice on a child, or the other way round, is the worst mismatch.
            else if (part.age == .elder) != (voice.age == .elder) { s -= 2 }
        }
        s += part.character.agreement(with: voice.character) * 3
        // An accent the note asks for outweighs the listener's own.
        if let wanted = part.character.region {
            if let has = voice.character.region { s += has == wanted ? 5 : -3 }
        } else if let homeRegion, voice.character.region == homeRegion {
            s += 2
        }
        // The same every time, so casting again changes nothing.
        s += Double(voice.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 }) / 1_000_000
        return s
    }

    /// The voice for each part. `lines` is how much each part speaks, and `together` how much
    /// each pair talk to each other (see `conversations`).
    public static func cast(parts: [Part], voices: [Voice], lines: [UUID: Int] = [:], together: [Set<UUID>: Double] = [:],
                            homeRegion: String? = nil) -> [UUID: String] {
        guard !voices.isEmpty, !parts.isEmpty else { return [:] }
        let index = Dictionary(voices.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let most = Double(max(1, parts.map { lines[$0.id] ?? 0 }.max() ?? 1))
        // Leads matter most: when two parts want one voice, the bigger part gets it.
        let weight = parts.map { 1 + 1.5 * Double(lines[$0.id] ?? 0) / most }
        let fits = parts.indices.map { p in voices.map { fit($0, for: parts[p], homeRegion: homeRegion) * weight[p] } }
        let talk = parts.indices.map { a in parts.indices.map { b in a == b ? 0 : together[[parts[a].id, parts[b].id]] ?? 0 } }
        let alike = voices.indices.map { a in
            voices.indices.map { b in
                voices[a].gender == voices[b].gender ? voices[a].character.likeness(to: voices[b].character) : 0
            }
        }

        /// What it costs for two parts to have these two voices.
        func clash(_ a: Int, _ va: Int, _ b: Int, _ vb: Int) -> Double {
            // One voice for two people is bad anywhere, and far worse when they talk to each other.
            if va == vb { return 5 + 12 * talk[a][b] }
            // Two voices of a kind are fine apart, but hard to tell apart in conversation.
            return 2.5 * talk[a][b] * alike[va][vb]
        }
        func cost(of p: Int, as v: Int, in chosen: [Int?]) -> Double {
            var total = -fits[p][v]
            for other in parts.indices where other != p {
                if let w = chosen[other] { total += clash(p, v, other, w) }
            }
            return total
        }

        var chosen: [Int?] = parts.map { $0.fixedVoice.flatMap { index[$0] } }
        let free = parts.indices.filter { parts[$0].fixedVoice == nil }.sorted { (weight[$0], $1) > (weight[$1], $0) }
        // A first pass, leads first, each taking the best voice given those already cast…
        for p in free {
            chosen[p] = voices.indices.min { cost(of: p, as: $0, in: chosen) < cost(of: p, as: $1, in: chosen) }
        }
        // …then the cast is improved as a whole: give a part another voice, or have two parts
        // trade, for as long as that makes the play better overall.
        var improved = true
        var rounds = 0
        while improved, rounds < 40 {
            improved = false
            rounds += 1
            for p in free {
                guard let now = chosen[p] else { continue }
                let best = voices.indices.min { cost(of: p, as: $0, in: chosen) < cost(of: p, as: $1, in: chosen) }!
                if cost(of: p, as: best, in: chosen) < cost(of: p, as: now, in: chosen) - 1e-9 {
                    chosen[p] = best
                    improved = true
                }
            }
            for (i, a) in free.enumerated() {
                for b in free[(i + 1)...] {
                    guard let va = chosen[a], let vb = chosen[b], va != vb else { continue }
                    let before = cost(of: a, as: va, in: chosen) + cost(of: b, as: vb, in: chosen)
                    chosen[a] = vb
                    chosen[b] = va
                    let after = cost(of: a, as: vb, in: chosen) + cost(of: b, as: va, in: chosen)
                    if after < before - 1e-9 {
                        improved = true
                    } else {
                        chosen[a] = va
                        chosen[b] = vb
                    }
                }
            }
        }
        return free.reduce(into: [:]) { result, p in
            if let v = chosen[p] { result[parts[p].id] = voices[v].id }
        }
    }
}
