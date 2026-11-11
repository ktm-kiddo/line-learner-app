import Foundation
import Testing
@testable import LineLearnerCore

@Suite("Casting from the note")
struct CastingTests {
    private func voice(_ id: String, _ gender: Gender, _ description: String, quality: Int = 2, age: AgeGroup = .unknown, region: String? = nil) -> CastingDirector.Voice {
        var character = CastingNote.read(description)
        if let region { character.region = region }
        return CastingDirector.Voice(id: id, gender: gender, age: age, quality: quality, character: character)
    }

    private func part(_ name: String, _ note: String, gender: Gender = .unknown, age: AgeGroup = .unknown) -> CastingDirector.Part {
        CastingDirector.part(for: Role(name: name, gender: gender, age: age, descriptor: note))
    }

    @Test func notesAreReadForHowTheySound() {
        let captain = CastingNote.read("a gruff old sea captain with a Scottish accent")
        #expect(captain.pitch < -0.3 && captain.warmth < -0.3 && captain.authority > 0.5)
        #expect(captain.region == "GB" && captain.age == .elder)

        let kid = CastingNote.read("an anxious 8-year-old boy")
        #expect(kid.authority < -0.5 && kid.age == .child && kid.gender == .male)
        // "Year-old" says nothing about sounding old.
        #expect(kid.pitch > 0)

        #expect(CastingNote.read("not shy at all").authority > 0)
        #expect(CastingNote.read("very stern").authority >= CastingNote.read("a bit stern").authority)
        #expect(CastingNote.read("speaks gruffly").warmth < 0)
        #expect(CastingNote.read("a kind woman in her 70s").age == .elder)
        // Someone else's pronoun isn't theirs.
        #expect(CastingNote.read("her grandson").gender == .male)
    }

    @Test func aNameAloneSaysSomething() {
        let giant = part("GIANT", "")
        #expect(giant.character.pitch < -0.3)
        #expect(part("QUEEN", "").gender == .female)
    }

    @Test func theNoteChoosesAmongVoicesOfOneGender() {
        let voices = [voice("deep", .male, "Deep, authoritative"), voice("soft", .male, "Soft, lyrical"), voice("bright", .male, "Upbeat, excitable")]
        let king = part("KING", "a stern, booming king", gender: .male)
        let poet = part("POET", "a gentle, quiet dreamer", gender: .male)
        let jester = part("JESTER", "a bouncy, excitable clown", gender: .male)
        let cast = CastingDirector.cast(parts: [king, poet, jester], voices: voices)
        #expect(cast[king.id] == "deep")
        #expect(cast[poet.id] == "soft")
        #expect(cast[jester.id] == "bright")
    }

    @Test func anAccentInTheNoteBeatsTheListenersOwn() {
        let voices = [voice("us", .female, "", quality: 3, region: "US"), voice("gb", .female, "", quality: 2, region: "GB")]
        let nanny = part("NANNY", "a prim British nanny", gender: .female)
        let mum = part("MUM", "", gender: .female)
        let cast = CastingDirector.cast(parts: [nanny, mum], voices: voices, homeRegion: "US")
        #expect(cast[nanny.id] == "gb")
        #expect(cast[mum.id] == "us")
    }

    @Test func theLeadGetsTheVoiceTwoPartsWant() {
        let voices = [voice("deep", .male, "Deep"), voice("plain", .male, "")]
        let lead = part("OGRE", "a deep-voiced ogre", gender: .male)
        let extra = part("GUARD", "a deep-voiced guard", gender: .male)
        // The smaller part is listed first, and still gives way.
        let cast = CastingDirector.cast(parts: [extra, lead], voices: voices, lines: [lead.id: 80, extra.id: 3])
        #expect(cast[lead.id] == "deep")
        #expect(cast[extra.id] == "plain")
    }

    @Test func scenePartnersDontShareAVoiceWhenOthersCan() {
        // Two voices, three women: the two who talk to each other must differ.
        let voices = [voice("a", .female, "", quality: 3), voice("b", .female, "", quality: 1)]
        let x = part("ANNA", "", gender: .female), y = part("BETH", "", gender: .female), z = part("CLEO", "", gender: .female)
        let cast = CastingDirector.cast(parts: [x, y, z], voices: voices, lines: [x.id: 20, y.id: 20, z.id: 5],
                                        together: [[x.id, y.id]: 1, [y.id, z.id]: 0.2])
        #expect(cast[x.id] != cast[y.id])
        #expect(cast[z.id] == cast[x.id])
    }

    @Test func fixedPartsKeepTheirVoiceAndOthersCastAroundThem() {
        let voices = [voice("a", .male, "Deep", quality: 3), voice("b", .male, "")]
        var kept = part("DAD", "", gender: .male)
        kept.fixedVoice = "a"
        let new = part("GIANT", "a deep giant", gender: .male)
        let cast = CastingDirector.cast(parts: [kept, new], voices: voices, together: [[kept.id, new.id]: 1])
        #expect(cast[kept.id] == nil)
        #expect(cast[new.id] == "b")
    }

    @Test func conversationsCountNeighbouringLines() {
        var script = Script(title: "T")
        let a = Role(name: "A"), b = Role(name: "B"), c = Role(name: "C")
        script.characters = [a, b, c]
        func line(_ role: Role) -> Block { Block(kind: .dialogue, text: "Hello.", characterID: role.id) }
        script.blocks = [line(a), line(b), line(a), line(b), Block(kind: .sceneHeading, text: "SCENE 2"), line(c), line(a)]
        let together = CastingDirector.conversations(in: script)
        #expect(together[[a.id, b.id]] == 1)
        #expect(together[[b.id, c.id]] == nil)
        #expect((together[[a.id, c.id]] ?? 0) > 0)
    }

    @Test func castingIsTheSameEveryTime() {
        let voices = (0..<8).map { voice("v\($0)", $0 % 2 == 0 ? .female : .male, "") }
        let parts = (0..<12).map { part("P\($0)", "", gender: $0 % 2 == 0 ? .female : .male) }
        #expect(CastingDirector.cast(parts: parts, voices: voices) == CastingDirector.cast(parts: parts, voices: voices))
    }
}
