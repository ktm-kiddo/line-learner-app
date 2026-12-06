import Foundation

/// What a voice is told about how to say a line, kept apart from the words it must say.
///
/// Voice models that take direction want very little of it: a few words on tone. Long notes, and
/// anything about who the speaker is (age, gender, accent: the voice already has those), make the
/// voice drift. And whatever is sent as the line itself is liable to be read aloud. So the line
/// goes as written and the direction is boiled down to a short note of its own.
public enum Delivery {
    /// The longest note worth sending.
    static let longestNote = 120

    /// The note for one line: how its parentheticals say to deliver it, or failing that the
    /// character's usual manner from their casting note.
    public static func style(direction: String?, castingNote: String?) -> String? {
        note(fromDirection: direction) ?? castingNote.flatMap(manner)
    }

    /// A line's parentheticals as an acting note, without the parts that aren't about the voice:
    /// "to MARTHA, whispering; beat; crossing to the door" → "whispering".
    public static func note(fromDirection direction: String?) -> String? {
        guard let direction else { return nil }
        var kept: [String] = []
        for piece in direction.split(whereSeparator: { ";,".contains($0) }) {
            let part = piece.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".()[]<>")))
            guard !part.isEmpty, !isStaging(part) else { continue }
            let note = part.lowercased()
            if !kept.contains(note) { kept.append(note) }
        }
        let joined = kept.joined(separator: ", ").filter { !"<>[]{}\n".contains($0) }
        guard joined.contains(where: \.isLetter) else { return nil }
        return clipped(joined)
    }

    /// How a character habitually sounds, from the temperament words in their casting note:
    /// "a gruff, very impatient old sea captain" → "gruff, very impatient". Nothing about who
    /// they are is kept.
    public static func manner(of castingNote: String) -> String? {
        let words = castingNote.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        var kept: [String] = []
        for (i, word) in words.enumerated() where temperament.contains(word) {
            let before = i > 0 ? words[i - 1] : ""
            if ["not", "never", "isn't", "no", "hardly"].contains(before) { continue }
            let note = ["very", "extremely", "slightly", "rather", "somewhat"].contains(before) ? "\(before) \(word)" : word
            if !kept.contains(note) { kept.append(note) }
            if kept.count == 4 { break }
        }
        return kept.isEmpty ? nil : kept.joined(separator: ", ")
    }

    /// Timing, movement and who the line is to: business for the actor's body, not their voice.
    static func isStaging(_ part: String) -> Bool {
        let words = part.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard let first = words.first else { return true }
        if words.allSatisfy({ timingWords.contains($0) }) { return true }
        // "O.S.", "V.O.": where the voice comes from.
        if ["os", "vo", "oc"].contains(words.joined()) { return true }
        // "to himself" and "to the audience" are ways of speaking; "to MARTHA" is who hears it.
        if first == "to" { return !words.dropFirst().contains { ["himself", "herself", "themselves", "themself", "self", "audience", "nobody"].contains($0) } }
        if ["re", "cont'd", "contd", "continued", "continuing", "continues", "overlapping", "overlaps", "os", "vo", "off", "offstage", "offscreen"].contains(first) { return true }
        // "she sits", "he turns away".
        let verb = ["he", "she", "they"].contains(first) && words.count > 1 ? words[1] : first
        return movement.contains(verb)
    }

    private static func clipped(_ note: String) -> String {
        guard note.count > longestNote else { return note }
        let cut = note.prefix(longestNote)
        return String(cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)]).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
    }

    static let timingWords: Set<String> = ["a", "the", "beat", "beats", "pause", "pauses", "pausing", "silence", "moment", "long", "short", "brief",
                                           "slight", "then", "after", "another"]

    static let movement: Set<String> = [
        "crosses", "crossing", "cross", "enters", "entering", "enter", "exits", "exiting", "exit", "sits", "sitting", "stands", "standing",
        "rises", "rising", "turns", "turning", "walks", "walking", "moves", "moving", "goes", "going", "picks", "picking", "takes", "taking",
        "holds", "holding", "hands", "handing", "points", "pointing", "looks", "looking", "opens", "opening", "closes", "closing", "puts",
        "putting", "grabs", "grabbing", "pulls", "pulling", "pushes", "pushing", "nods", "nodding", "shrugs", "shrugging", "gestures",
        "gesturing", "kneels", "kneeling", "leaves", "leaving", "runs", "running", "steps", "stepping", "pours", "pouring", "writes", "writing",
    ]

    /// Words for a temper or a mood. Not for a kind of voice ("deep", "gravelly") or a kind of
    /// person ("old", "king"): those are the voice's own, chosen in casting.
    static let temperament: Set<String> = [
        "soft", "gentle", "quiet", "hushed", "tender", "mild", "warm", "kind", "loving", "caring", "friendly", "motherly", "fatherly",
        "nurturing", "sympathetic", "patient", "cheerful", "happy", "sunny", "jolly", "merry", "upbeat", "bubbly", "bouncy", "chirpy",
        "playful", "energetic", "lively", "excitable", "excited", "eager", "enthusiastic", "restless", "impatient", "mischievous", "cheeky",
        "sly", "cunning", "calm", "serene", "steady", "relaxed", "thoughtful", "wise", "dreamy", "easygoing", "casual", "tired", "weary",
        "sleepy", "slow", "lazy", "bored", "gloomy", "sad", "melancholy", "mournful", "nervous", "anxious", "timid", "shy", "worried",
        "frightened", "scared", "meek", "fearful", "hesitant", "stern", "strict", "firm", "commanding", "authoritative", "bossy", "proud",
        "regal", "imperious", "pompous", "confident", "bold", "brave", "fearless", "cold", "cruel", "menacing", "sinister", "wicked",
        "threatening", "icy", "ruthless", "grumpy", "cranky", "cross", "angry", "bitter", "sour", "sarcastic", "surly", "irritable",
        "gruff", "dry", "wry", "blunt", "brisk", "breathless", "flustered", "haughty", "earnest", "sincere", "solemn", "grave", "deadpan",
        "world-weary", "jaded", "sweet", "smug", "flirtatious", "dramatic", "theatrical", "neutral",
    ]
}

/// Whether a rendered clip can be the line it was asked for, going by how long the speech in it
/// lasts and (when it could be transcribed) how many words were heard. Voice models now and then
/// say more than the line, stop short, or return silence; a clip that fails is rendered again.
public enum ClipCheck {
    public enum Problem: Hashable, Sendable {
        case silent
        /// Speech far too brief for the text: cut off.
        case tooShort
        /// Speech (or dead air) far too long for the text.
        case tooLong
        /// More words heard than the line has: something was added.
        case extraWords
        /// Far fewer words heard than the line has: something was dropped.
        case missingWords
    }

    /// The first problem found, with how bad it is (bigger is worse), for choosing between attempts.
    public static func problem(text: String, speechSeconds: Double, clipSeconds: Double, heardWords: Int? = nil) -> (problem: Problem, severity: Double)? {
        let characters = Double(text.count(where: { $0.isLetter || $0.isNumber }))
        let words = Double(wordCount(text))
        guard characters > 0 else { return nil }
        guard speechSeconds > 0.05 else { return (.silent, 100) }
        if let heardWords {
            let heard = Double(heardWords)
            // Room for numbers and names heard as several words ("42" → "forty two").
            let most = words * 1.5 + 2
            if heard > most { return (.extraWords, 10 + heard - most) }
            if words >= 6, heard < words * 0.4 { return (.missingWords, 10 + words * 0.4 - heard) }
        }
        // Speech runs 12–20 characters a second. Slow, pause-filled deliveries get plenty of room;
        // beyond 4 a second (after a couple of seconds' grace) it isn't just the line.
        let longest = 2.5 + characters / 4
        if speechSeconds > longest { return (.tooLong, speechSeconds - longest) }
        // Dead air around the speech, which is billed and waited through.
        if clipSeconds > longest + 4 { return (.tooLong, clipSeconds - longest - 4) }
        if characters >= 12, speechSeconds < characters / 40 { return (.tooShort, characters / 40 - speechSeconds + 5) }
        return nil
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).count
    }
}
