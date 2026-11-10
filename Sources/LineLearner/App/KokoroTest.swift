import AppKit
import Foundation
import LineLearnerCore

/// `LL_MODELS_DIR=<scratch> LineLearner --kokorotest`: the whole local-voice path for real —
/// download (with progress and cancel), checksum, unpack, speech in American and British voices
/// (checked by transcribing it back), speed and pitch, casting, and deletion. Downloads ~360 MB.
enum KokoroTest {
    static func run() {
        Headless.run {
            let checks = Checklist()
            let check = checks.check
            guard ProcessInfo.processInfo.environment["LL_MODELS_DIR"] != nil else {
                print("Set LL_MODELS_DIR to a scratch folder first."); exit(2)
            }
            let models = LocalModels()
            let kokoro = LocalModelCatalog.kokoro
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("kokorotest-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: out) }

            print("Cancel")
            if !LocalModelCatalog.isInstalled(kokoro) {
                models.install(kokoro)
                try? await Task.sleep(for: .seconds(1.5))
                models.cancel(kokoro)
                for _ in 0..<50 where models.state(kokoro) != .notInstalled { try? await Task.sleep(for: .milliseconds(100)) }
                let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: LocalModelCatalog.directory.path)) ?? []).filter { $0.hasPrefix(".download") }
                check(models.state(kokoro) == .notInstalled && leftovers.isEmpty, "cancelling stops the download and leaves nothing behind")
            }

            print("Download and install")
            let already = LocalModelCatalog.isInstalled(kokoro)
            let started = Date()
            models.install(kokoro)
            var sawProgress = false, sawInstalling = false, lastPrint = Date.distantPast
            while true {
                switch models.state(kokoro) {
                case let .downloading(part, done, total, rate):
                    if done > 0 { sawProgress = true }
                    if Date().timeIntervalSince(lastPrint) > 5 {
                        print(String(format: "    %@: %.0f of %.0f MB, %.1f MB/s", part, Double(done) / 1e6, Double(total) / 1e6, rate / 1e6))
                        lastPrint = Date()
                    }
                case .installing: sawInstalling = true
                case .installed, .failed, .notInstalled: break
                }
                if case .installed = models.state(kokoro) { break }
                if case .failed(let message) = models.state(kokoro) { check(false, "install failed: \(message)"); exit(1) }
                try? await Task.sleep(for: .milliseconds(200))
            }
            check(sawProgress || LocalModelCatalog.isInstalled(LocalModelCatalog.sherpa), "download progress reported")
            check(sawInstalling || already, already ? "already installed" : "checked and unpacked")
            if case let .installed(bytes) = models.state(kokoro) {
                check(bytes > 300_000_000, String(format: "installed: %.0f MB in %.0f s", Double(bytes) / 1e6, Date().timeIntervalSince(started)))
            }
            let provider = KokoroProvider()
            check(provider.isReady, "Kokoro is ready")
            let voices = (try? await provider.voices()) ?? []
            check(voices.count == 28, "\(voices.count) voices")

            print("Speech")
            let line = "Just a second, sweetie. Let me finish this email. Mr. Okafor lives at 42 Elm Street."
            var normal: Double = 0
            for voice in ["af_heart", "am_michael", "bf_emma", "bm_george"] {
                let url = out.appendingPathComponent("\(voice).caf")
                let request = SpeechRequest(text: line, voice: VoiceSelection(providerID: KokoroProvider.providerID, voiceID: voice, displayName: voice),
                                            direction: nil, persona: nil)
                let t0 = Date()
                do {
                    try await provider.synthesize(request, to: url)
                    let duration = ClipPlayer.duration(of: url)
                    if voice == "af_heart" { normal = duration }
                    let heard = (try? await Transcriber.transcribe(url)) ?? ""
                    let recall = VoiceTest.wordRecall(expected: line, heard: heard)
                    check(duration > 2 && recall >= 0.8, String(format: "%@: %.1fs of audio in %.1fs, %.0f%% of words heard back (“%@”)",
                                                               voice, duration, Date().timeIntervalSince(t0), recall * 100, heard))
                } catch {
                    check(false, "\(voice) failed: \(error.localizedDescription)")
                }
            }
            var fast = SpeechRequest(text: line, voice: VoiceSelection(providerID: KokoroProvider.providerID, voiceID: "af_heart", displayName: "Heart", rate: 1.3),
                                     direction: nil, persona: nil)
            check(fast.rendersSpeed && fast.playbackRate == 1, "speed is rendered by Kokoro itself")
            let fastURL = out.appendingPathComponent("fast.caf")
            try? await provider.synthesize(fast, to: fastURL)
            let fastDuration = ClipPlayer.duration(of: fastURL)
            check(fastDuration > 0 && fastDuration < normal * 0.85, String(format: "1.3× speed: %.1fs → %.1fs", normal, fastDuration))
            fast.voice.rate = 1
            fast.voice.pitch = 1.3
            let pitchURL = out.appendingPathComponent("pitch.caf")
            try? await provider.synthesize(fast, to: pitchURL)
            check(abs(ClipPlayer.duration(of: pitchURL) - normal) < 0.3, "pitched up for a child, same length")

            print("Casting")
            let parsed = ScriptParser().parse(SampleScript.fountain)
            let script = Script(title: "Sample", characters: parsed.characters, blocks: parsed.blocks)
            let cast = VoiceCasting.cast(script: script, voices: voices, providerID: KokoroProvider.providerID, supportsPitch: true)
            for role in script.characters where role.isIndividual {
                print("    \(role.name) \(role.gender.rawValue)/\(role.age.rawValue) → \(cast.voices[role.id]?.voiceID ?? "none") pitch \(String(format: "%.2f", cast.voices[role.id]?.pitch ?? 0))")
            }
            let picked = cast.voices.values.map(\.voiceID)
            check(Set(picked).count == picked.count && !picked.isEmpty, "every character gets a different Kokoro voice")
            check(cast.narrator.map { !picked.contains($0.voiceID) } ?? false, "narrator: \(cast.narrator?.voiceID ?? "-"), not a character's voice")

            print("Delete")
            if ProcessInfo.processInfo.environment["LL_KEEP_MODEL"] == nil {
                await models.delete(kokoro)
                check(!LocalModelCatalog.isInstalled(kokoro) && !FileManager.default.fileExists(atPath: LocalModelCatalog.folder(LocalModelCatalog.sherpa).path),
                      "deleting removes the model and the engine")
                check((try? await provider.voices()) == nil, "Kokoro is no longer offered")
            } else {
                print("    kept (LL_KEEP_MODEL)")
            }
            checks.finish()
        }
    }
}
