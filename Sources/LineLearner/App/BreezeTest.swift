import AVFoundation
import AppKit
import Foundation
import LineLearnerCore

/// `LL_MODELS_DIR=<scratch> LineLearner --breezetest`: Breeze TTS 2 for real — the licence gate,
/// cancel, the full download (~4.7 GB) and private Python setup, voices designed from casting
/// notes (checked by pitch), lines cloned from them (checked by transcribing them back),
/// directions, casting, and deletion. `LL_KEEP_MODEL=1` keeps the model afterwards.
enum BreezeTest {
    static func run() {
        Headless.run {
            let checks = Checklist()
            let check = checks.check
            guard ProcessInfo.processInfo.environment["LL_MODELS_DIR"] != nil else {
                print("Set LL_MODELS_DIR to a scratch folder first."); exit(2)
            }
            let models = LocalModels()
            let breeze = LocalModelCatalog.breeze
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("breezetest-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: out) }

            print("Licence")
            let accepted = models.hasAcceptedLicense(breeze)
            models.acceptLicense(breeze, false)
            models.install(breeze)
            try? await Task.sleep(for: .milliseconds(300))
            check(models.state(breeze) == .notInstalled || LocalModelCatalog.isInstalled(breeze), "nothing downloads until the licence is accepted")
            models.acceptLicense(breeze, true)

            if !LocalModelCatalog.isInstalled(breeze) {
                print("Cancel")
                models.install(breeze)
                try? await Task.sleep(for: .seconds(4))
                models.cancel(breeze)
                for _ in 0..<100 where models.state(breeze) != .notInstalled { try? await Task.sleep(for: .milliseconds(100)) }
                let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: LocalModelCatalog.directory.path)) ?? []).filter { $0.hasPrefix(".download") }
                let halfBuilt = FileManager.default.fileExists(atPath: LocalModelCatalog.folder(LocalModelCatalog.breezeRuntime).path)
                    && !LocalModelCatalog.isInstalled(LocalModelCatalog.breezeRuntime)
                check(models.state(breeze) == .notInstalled && leftovers.isEmpty && !halfBuilt, "cancelling stops and leaves nothing half-done")
            }

            print("Download and set up")
            let started = Date()
            models.install(breeze)
            var lastPrint = Date.distantPast, lastPhase = ""
            while true {
                let state = models.state(breeze)
                switch state {
                case let .downloading(part, done, total, rate):
                    if Date().timeIntervalSince(lastPrint) > 15 || lastPhase != part {
                        print(String(format: "    %@: %.0f of %.0f MB, %.1f MB/s", part, Double(done) / 1e6, Double(total) / 1e6, rate / 1e6))
                        lastPrint = Date(); lastPhase = part
                    }
                case let .installing(part):
                    if lastPhase != "i" + part { print("    setting up \(part)…"); lastPhase = "i" + part }
                default: break
                }
                if case .installed = state { break }
                if case .failed(let message) = state { check(false, "install failed: \(message)"); exit(1) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if case let .installed(bytes) = models.state(breeze) {
                check(bytes > 4_500_000_000, String(format: "installed: %.1f GB in %.0f s", Double(bytes) / 1e9, Date().timeIntervalSince(started)))
            }
            let provider = BreezeProvider()
            check(provider.isReady, "Breeze is ready")
            let offered = (try? await provider.voices()) ?? []
            check(offered.map(\.name) == [BreezeProvider.designedVoiceName], "one voice offered: “\(offered.first?.name ?? "-")”, not a list")

            print("Voices designed from casting notes")
            let designed = VoiceSelection(providerID: BreezeProvider.providerID, voiceID: BreezeProvider.designedVoiceID,
                                          displayName: BreezeProvider.designedVoiceName)
            var boy = Role(name: "TOMMY", gender: .male, age: .child, descriptor: "her grandson, 8, full of beans")
            var gran = Role(name: "MARGARET", gender: .female, age: .elder, descriptor: "a retired teacher, dry sense of humour")
            // Same description, different people: they must not sound alike.
            var sister1 = Role(name: "ANNE", gender: .female, age: .adult)
            var sister2 = Role(name: "BETH", gender: .female, age: .adult)
            boy.voice = designed; gran.voice = designed; sister1.voice = designed; sister2.voice = designed
            let voices = VoiceService(settings: AppSettings())
            let lines: [(Role, String, String?)] = [
                (boy, "Grandma? Grandma, where are you? I caught a beetle!", nil),
                (gran, "Not near my roses, you don't.", "without looking up"),
                (boy, "Can I keep him? Please? I'll look after him every single day.", nil),
                (gran, "Oh, stop it. You know I can't say no to you.", "laughing"),
                (sister1, "I told you we'd be late.", nil),
                (sister2, "And I told you I didn't care.", nil),
            ]
            let s1 = voices.voice(for: sister1, text: "x", direction: nil), s2 = voices.voice(for: sister2, text: "x", direction: nil)
            check(s1.persona == s2.persona && s1.voice.voiceID != s2.voice.voiceID
                    && BreezeProvider.seed(for: s1.voice.voiceID) != BreezeProvider.seed(for: s2.voice.voiceID),
                  "two characters with the same description get their own designs")
            let again = voices.voice(for: boy, text: "x", direction: nil).voice.voiceID
            check(again == voices.voice(for: boy, text: "y", direction: nil).voice.voiceID
                    && BreezeProvider.seed(for: again) == BreezeProvider.seed(for: again), "a character's design is the same every time")
            var rerolled = boy
            rerolled.voice = BreezeProvider.nextVariant(designed)
            check(voices.voice(for: rerolled, text: "x", direction: nil).voice.voiceID != again
                    && rerolled.voice?.displayName == BreezeProvider.designedVoiceName, "↻ gives a different design, still called “From casting note”")
            var pitches: [String: [Double]] = [:]
            var rendered: [String: URL] = [:]
            for (i, (role, text, direction)) in lines.enumerated() {
                let request = voices.voice(for: role, text: text, direction: direction)
                let url = out.appendingPathComponent("\(i).wav")
                let t0 = Date()
                do {
                    try await provider.synthesize(request, to: url)
                    rendered[role.name] = url
                    let seconds = ClipPlayer.duration(of: url)
                    let heard = (try? await Transcriber.transcribe(url)) ?? ""
                    let recall = VoiceTest.wordRecall(expected: text, heard: heard)
                    let f0 = pitch(of: url)
                    pitches[role.name, default: []].append(f0)
                    check(seconds > 0.8 && recall >= 0.8, String(format: "%@%@: %.1fs of audio in %.0fs, %.0f Hz, %.0f%% of words heard back (“%@”)",
                                                               role.name, direction.map { " (\($0))" } ?? "", seconds, Date().timeIntervalSince(t0), f0, recall * 100, heard))
                } catch {
                    check(false, "\(role.name) failed: \(error.localizedDescription)")
                }
            }
            let references = ((try? FileManager.default.contentsOfDirectory(atPath: BreezeProvider.voicesDirectory.path)) ?? []).filter { $0.hasSuffix(".wav") }
            check(references.count == 4, "each character's voice designed once, then reused (\(references.count) designs for 6 lines)")
            let boyPitch = (pitches["TOMMY"] ?? [0]).min() ?? 0, granPitch = (pitches["MARGARET"] ?? [0]).max() ?? 0
            check(boyPitch > granPitch, String(format: "the 8-year-old sounds higher than the grandmother (%.0f Hz vs %.0f Hz)", boyPitch, granPitch))
            if let a = rendered["ANNE"], let b = rendered["BETH"] {
                print(String(format: "    sisters, same description: %.0f Hz and %.0f Hz", pitch(of: a), pitch(of: b)))
            }
            check(BreezeProvider.designPrompt(VoiceCasting.persona(for: boy, voice: designed)).hasPrefix("Young boy; her grandson, 8"),
                  "the design prompt carries age, gender and the casting note")

            print("Casting")
            let parsed = ScriptParser().parse(SampleScript.fountain)
            let script = Script(title: "Sample", characters: parsed.characters, blocks: parsed.blocks)
            let cast = VoiceCasting.cast(script: script, voices: offered, providerID: BreezeProvider.providerID, supportsPitch: false)
            check(!cast.voices.isEmpty && cast.voices.values.allSatisfy { $0.displayName == BreezeProvider.designedVoiceName },
                  "casting gives everyone “From casting note”")

            print("Engine")
            check(await BreezeEngine.shared.isRunning, "the engine stays loaded between lines")
            await BreezeEngine.shared.stop()
            check(await !BreezeEngine.shared.isRunning, "and stops on request")

            print("Delete")
            if ProcessInfo.processInfo.environment["LL_KEEP_MODEL"] == nil {
                await models.delete(breeze)
                let left = ((try? FileManager.default.contentsOfDirectory(atPath: LocalModelCatalog.directory.path)) ?? [])
                    .filter { !$0.hasPrefix(".") && !$0.hasSuffix(".log") }
                check(!LocalModelCatalog.isInstalled(breeze) && left.isEmpty, "deleting removes everything (\(left))")
            } else {
                print("    kept (LL_KEEP_MODEL)")
            }
            if !accepted { models.acceptLicense(breeze, false) }
            checks.finish()
        }
    }

    /// Median voice pitch, by autocorrelation over voiced frames.
    static func pitch(of url: URL) -> Double {
        guard let buffer = AudioEffects.read(url), let data = buffer.floatChannelData?[0] else { return 0 }
        let rate = buffer.format.sampleRate, count = Int(buffer.frameLength)
        let frame = Int(0.04 * rate), hop = Int(0.01 * rate)
        let lo = Int(rate / 500), hi = Int(rate / 70)
        var values: [Double] = []
        var start = 0
        while start + frame + hi < count {
            var energy: Float = 0
            for i in 0..<frame { energy += data[start + i] * data[start + i] }
            if sqrt(energy / Float(frame)) > 0.02 {
                var best = 0, bestValue: Float = 0
                for lag in lo..<hi {
                    var sum: Float = 0
                    for i in 0..<frame { sum += data[start + i] * data[start + i + lag] }
                    if sum > bestValue { bestValue = sum; best = lag }
                }
                if best > 0, bestValue > 0.3 * energy { values.append(rate / Double(best)) }
            }
            start += hop
        }
        return values.isEmpty ? 0 : values.sorted()[values.count / 2]
    }
}
