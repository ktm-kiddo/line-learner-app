import AVFoundation
import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

/// The phone making a script's voices for the watch, and the watch's rehearsal taking them in.
@Suite("Watch audio") @MainActor
struct WatchAudioMakerTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("ll-watchaudio-\(UUID().uuidString)")

    /// A second of tone between half-seconds of silence.
    private func tone() throws -> URL {
        let url = root.appendingPathComponent("tone.caf")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<44_100 { samples[i] = (11_025..<33_075).contains(i) ? 0.1 * sin(Float(i) * 0.12) : 0 }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    @Test func clipsBecomeSmallTrimmedAAC() async throws {
        let source = try tone()
        let clip = await WatchAudioMaker.clip(of: source)
        #expect(clip.name.hasSuffix(".m4a"))
        let out = root.appendingPathComponent(clip.name)
        try clip.data.write(to: out)
        let file = try AVAudioFile(forReading: out)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        // The silence around it is gone, and it's far smaller than the original.
        #expect(seconds > 0.8 && seconds < 1.6)
        #expect(clip.data.count < (try Data(contentsOf: source)).count / 4)
        // Named by what it was made from.
        #expect(await WatchAudioMaker.clip(of: source).name == clip.name)
    }

    @Test(.timeLimit(.minutes(2))) func aScriptsVoicesReachTheWatchsRehearsal() async throws {
        let model = PhoneModel(root: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let kid = Role(name: "KID", colorIndex: 0), parent = Role(name: "PARENT", colorIndex: 1)
        var script = Script(title: "The Box", characters: [kid, parent], blocks: [
            Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
            Block(kind: .dialogue, text: "Yes?", characterID: parent.id),
        ])
        let maker = WatchAudioMaker(voices: model.voices)
        let plan = maker.plan(for: script)
        #expect(plan.lines.map(\.text) == ["Mom?", "Yes?"])
        #expect(plan.bundles == [0..<2])
        #expect(maker.plan(for: script).version == plan.version)
        let bundle = try await maker.bundle(0, of: plan, for: script)
        let files = try #require(WatchAudio.Bundle.unpack(bundle))
        #expect(files.first?.name == WatchAudio.indexName)

        // On the watch.
        let watch = LocalRehearsal(root: root.appendingPathComponent("watch"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                   cacheDirectory: root.appendingPathComponent("watch-caches"))
        watch.adopt([script])
        #expect(!watch.hasAudio(script.id))
        #expect(watch.addAudio(bundle, to: script.id))
        #expect(watch.hasAudio(script.id))
        #expect(!watch.addAudio(Data("nonsense".utf8), to: script.id))
        watch.removeAudio(for: script.id)
        #expect(!watch.hasAudio(script.id))

        // New words, new audio.
        script.blocks[1] = Block(kind: .dialogue, text: "Yes, love?", characterID: parent.id)
        #expect(maker.plan(for: script).version != plan.version)
    }
}
