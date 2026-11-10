import Foundation

/// Infers gender / age / a short descriptor for each character from cheap textual signals,
/// so voices can be auto-cast sensibly without any network or model.
///
/// Signals, in increasing order of weight:
/// 1. Name words: MOM, KING, GIRL, GRANDPA, MRS…
/// 2. Cast-list descriptions: "KID — an eight-year-old boy"
/// 3. Age marks in stage directions: "KID (8) stands…"
/// 4. Pronouns in sentences that mention exactly one character: "PARENT sits… beside her."
public enum CharacterProfiler {
    static let femaleWords: Set<String> = [
        "MOM", "MOMMY", "MUM", "MUMMY", "MOTHER", "MA", "GIRL", "WOMAN", "LADY", "QUEEN", "PRINCESS", "MRS", "MS", "MISS",
        "SISTER", "SIS", "AUNT", "AUNTIE", "GRANDMA", "GRANDMOTHER", "GRANNY", "NANA", "WIFE", "DAUGHTER", "NIECE",
        "DUCHESS", "MADAM", "MADAME", "WITCH", "NUN", "BRIDE", "ACTRESS", "WAITRESS", "HOSTESS", "GODMOTHER", "STEPMOTHER",
        "FEMALE", "MAID", "EMPRESS", "GODDESS", "SEÑORA", "SENORA", "GRANDDAUGHTER", "GIRLFRIEND", "WIDOW", "HEROINE",
    ]
    static let maleWords: Set<String> = [
        "DAD", "DADDY", "FATHER", "PA", "BOY", "MAN", "GUY", "KING", "PRINCE", "MR", "SIR", "LORD", "BROTHER", "BRO",
        "UNCLE", "GRANDPA", "GRANDFATHER", "GRAMPS", "HUSBAND", "SON", "NEPHEW", "DUKE", "WIZARD", "MONK", "GROOM",
        "WAITER", "HOST", "STEPFATHER", "MALE", "EMPEROR", "GOD", "SEÑOR", "SENOR", "FRIAR", "BARON", "GRANDSON",
        "BOYFRIEND", "WIDOWER", "GENTLEMAN",
    ]
    // No pronouns in these lists: in a cast list "her grandson" or "his wife" describes someone
    // else. Pronouns count only in stage directions that mention one character (below).
    static let childWords: Set<String> = ["KID", "CHILD", "BOY", "GIRL", "BABY", "TODDLER", "SON", "DAUGHTER", "LITTLE", "YOUNG", "JUNIOR", "STUDENT", "PUPIL"]
    static let teenWords: Set<String> = ["TEEN", "TEENAGER", "TEENAGE", "ADOLESCENT", "YOUTH"]
    static let elderWords: Set<String> = ["GRANDMA", "GRANDPA", "GRANDMOTHER", "GRANDFATHER", "GRANNY", "GRAMPS", "NANA", "OLD", "ELDERLY", "ELDER", "AGED", "ANCIENT"]

    static let firstNamesFemale: Set<String> = [
        "MARY", "EMMA", "OLIVIA", "AVA", "SOPHIA", "ISABELLA", "MIA", "AMELIA", "HARPER", "EVELYN", "ABIGAIL", "EMILY",
        "ELIZABETH", "SOFIA", "ELLA", "GRACE", "CHLOE", "LILY", "HANNAH", "ZOE", "SARAH", "ANNA", "ALICE", "JANE", "JULIET",
        "OPHELIA", "PORTIA", "ROSALIND", "VIOLA", "HERMIA", "HELENA", "TITANIA", "BEATRICE", "WENDY", "DOROTHY", "LUCY",
        "SUSAN", "KATE", "KATHERINE", "LAURA", "RACHEL", "JESSICA", "JENNY", "JULIA", "MAYA", "NORA", "RUTH", "ROSE",
    ]
    static let firstNamesMale: Set<String> = [
        "JOHN", "JAMES", "ROBERT", "MICHAEL", "WILLIAM", "DAVID", "JOSEPH", "THOMAS", "CHARLES", "DANIEL", "MATTHEW",
        "ANTHONY", "MARK", "PAUL", "PETER", "GEORGE", "JACK", "HARRY", "OLIVER", "NOAH", "LIAM", "ETHAN", "LUCAS", "MAX",
        "SAM", "BEN", "TOM", "HAMLET", "ROMEO", "MACBETH", "OTHELLO", "LEAR", "OBERON", "PUCK", "BOTTOM", "LYSANDER",
        "DEMETRIUS", "BENVOLIO", "MERCUTIO", "TYBALT", "HORATIO", "BRUTUS", "CAESAR", "PROSPERO", "EDMUND", "MALVOLIO",
    ]

    public static func profile(_ characters: inout [Role], blocks: [Block], castHints: [String: String]) {
        let keys = characters.map { CharacterKey.make($0.name) }
        var pronounScores = Array(repeating: (female: 0, male: 0), count: characters.count)
        var ageMarks: [Int: Int] = [:]

        for block in blocks where block.kind == .direction {
            for sentence in block.plainText.split(whereSeparator: { ".!?;".contains($0) }) {
                let upper = sentence.uppercased()
                let mentioned = keys.indices.filter { !keys[$0].isEmpty && containsWord(upper, keys[$0]) }
                for idx in mentioned {
                    if let m = String(sentence).firstMatch(of: try! Regex("(?i)\\b\(NSRegularExpression.escapedPattern(for: keys[idx]))\\s*\\((\\d{1,2})s?\\)")),
                       let age = Int(m.output[1].substring ?? "") {
                        ageMarks[idx] = age
                    }
                }
                guard mentioned.count == 1, let idx = mentioned.first else { continue }
                let words = upper.split(whereSeparator: { !$0.isLetter }).map(String.init)
                pronounScores[idx].female += words.filter { ["SHE", "HER", "HERS", "HERSELF"].contains($0) }.count
                pronounScores[idx].male += words.filter { ["HE", "HIM", "HIS", "HIMSELF"].contains($0) }.count
            }
        }

        for i in characters.indices where characters[i].isIndividual {
            let key = keys[i]
            // Exact name, else the longest cast-list name that prefixes it (deterministic, unlike
            // taking whichever match a dictionary happens to yield first).
            let hint = castHints[key] ?? castHints.filter { key.hasPrefix($0.key) || $0.key.hasPrefix(key) }
                .max { ($0.key.count, $0.key) < ($1.key.count, $1.key) }?.value ?? ""
            let words = Set((key + " " + hint.uppercased()).split(whereSeparator: { !$0.isLetter }).map(String.init))
            let nameWords = Set(key.split(whereSeparator: { !$0.isLetter }).map(String.init))

            var female = Double(words.intersection(femaleWords).count) * 2 + Double(nameWords.intersection(firstNamesFemale).count) * 2
            var male = Double(words.intersection(maleWords).count) * 2 + Double(nameWords.intersection(firstNamesMale).count) * 2
            female += Double(pronounScores[i].female)
            male += Double(pronounScores[i].male)
            if female > male { characters[i].gender = .female } else if male > female { characters[i].gender = .male }

            if let age = ageMarks[i] ?? firstAge(in: hint) {
                characters[i].age = age < 13 ? .child : age < 20 ? .teen : age < 65 ? .adult : .elder
            } else if !words.isDisjoint(with: elderWords) {
                characters[i].age = .elder
            } else if !words.isDisjoint(with: teenWords) {
                characters[i].age = .teen
            } else if !nameWords.isDisjoint(with: childWords) || !words.isDisjoint(with: childWords.subtracting(["SON", "DAUGHTER", "STUDENT"])) {
                characters[i].age = .child
            } else {
                characters[i].age = .adult
            }

            if characters[i].descriptor.isEmpty {
                characters[i].descriptor = hint.isEmpty ? defaultDescriptor(characters[i], markedAge: ageMarks[i]) : hint
            }
        }
    }

    public static func defaultDescriptor(_ c: Role, markedAge: Int?) -> String {
        let who: String = switch (c.age, c.gender) {
        case (.child, .female): "young girl"
        case (.child, .male): "young boy"
        case (.child, _): "young child"
        case (.teen, .female): "teenage girl"
        case (.teen, .male): "teenage boy"
        case (.teen, _): "teenager"
        case (.elder, .female): "older woman"
        case (.elder, .male): "older man"
        case (.elder, _): "older adult"
        case (_, .female): "woman"
        case (_, .male): "man"
        default: "adult"
        }
        if let markedAge { return "\(who), \(markedAge) years old" }
        return who
    }

    static func containsWord(_ haystack: String, _ word: String) -> Bool {
        var searchRange = haystack.startIndex..<haystack.endIndex
        while let r = haystack.range(of: word, range: searchRange) {
            let beforeOK = r.lowerBound == haystack.startIndex || !haystack[haystack.index(before: r.lowerBound)].isLetter
            let afterOK = r.upperBound == haystack.endIndex || !haystack[r.upperBound].isLetter
            if beforeOK && afterOK { return true }
            searchRange = r.upperBound..<haystack.endIndex
        }
        return false
    }

    static let numberWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                              "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
                              "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30,
                              "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    static func firstAge(in text: String) -> Int? {
        // "KID (8)", "aged 12", "12 years old", "in her 40s" — but not "mother of 3 boys".
        if let m = text.firstMatch(of: #/(?i)\b(\d{1,2})s?\b(?!\s*(?!years?\b|yrs?\b|yo\b|y\.o\.)[a-z])/#), let n = Int(m.1) { return n }
        let lower = text.lowercased()
        // Longest first so "seventeen" wins over "seven".
        for (word, n) in numberWords.sorted(by: { $0.key.count > $1.key.count }) {
            let pattern = "\\b(of|aged|age)\\s+\(word)\\b|\\b\(word)[- ]years?\\b|\\b\(word)ies\\b|\\b\(word)[- ]year[- ]old\\b"
            if lower.contains(try! Regex(pattern)) { return n }
        }
        return nil
    }
}
