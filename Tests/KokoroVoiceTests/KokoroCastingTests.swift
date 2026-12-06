import Foundation
import Testing
import LineLearnerCore
@testable import KokoroVoice

struct KokoroCastingTests {
    private func script() -> Script {
        let result = ScriptParser().parse(SampleScript.fountain)
        return Script(title: "The Box", author: "", characters: result.characters, blocks: result.blocks, sourceText: SampleScript.fountain)
    }

    @Test func everyCharacterGetsADifferentKokoroVoice() {
        let script = script()
        let cast = KokoroVoices.cast(script)
        let roles = script.characters.filter(\.isIndividual)
        #expect(!roles.isEmpty)
        let voices = roles.compactMap { cast.voices[$0.id] }
        #expect(voices.count == roles.count)
        #expect(Set(voices.map(\.voiceID)).count == voices.count)
        #expect(voices.allSatisfy { KokoroVoices.isKokoro($0) })
        // The narrator never sounds like a character.
        #expect(cast.narrator.map { narrator in !voices.contains { $0.voiceID == narrator.voiceID } } == true)
    }

    @Test func auditionsStartWithTheVoiceTheyHaveAndOfferOthers() throws {
        var script = script()
        let cast = KokoroVoices.cast(script)
        for i in script.characters.indices { script.characters[i].voice = cast.voices[script.characters[i].id] }
        let role = try #require(script.characters.first { $0.isIndividual })
        let found = ScriptCasting.auditions(for: role.id, in: script, voices: KokoroVoices.offered, providerID: KokoroVoices.providerID,
                                            supportsPitch: true, count: 4)
        #expect(found.count == 4)
        #expect(found.first == role.voice)
        #expect(Set(found.map(\.voiceID)).count == 4)
        // The suggestions aren't voices someone else in the scene already has.
        let taken = Set(script.characters.filter { $0.id != role.id }.compactMap { $0.voice?.voiceID })
        #expect(found.dropFirst().allSatisfy { !taken.contains($0.voiceID) })
    }

    @Test func auditionLineIsOneOfTheirOwn() throws {
        let script = script()
        let role = try #require(script.characters.first { $0.isIndividual })
        let line = try #require(ScriptCasting.auditionLine(for: role.id, in: script))
        #expect(script.blocks.contains { $0.characterID == role.id && $0.spokenText == line })
    }

    @Test func voicesFromOtherProvidersArentKokoro() {
        #expect(!KokoroVoices.isKokoro(VoiceSelection(providerID: "apple", voiceID: "af_heart", displayName: "x")))
        #expect(!KokoroVoices.isKokoro(VoiceSelection(providerID: "kokoro", voiceID: "nobody", displayName: "x")))
        #expect(KokoroVoices.isKokoro(VoiceSelection(providerID: "custom", voiceID: "bm_george", displayName: "George")))
        #expect(!KokoroVoices.isKokoro(nil))
    }
}
