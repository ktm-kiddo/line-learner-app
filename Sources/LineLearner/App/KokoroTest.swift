import AVFoundation
import AppKit
import Foundation
import KokoroVoice
import LineLearnerCore

/// `LL_MODELS_DIR=<scratch> LineLearner --kokorotest`: the whole local-voice path for real —
/// download (with progress and cancel), checksum, unpack, speech in American and British voices
/// (checked by transcribing it back), speed and pitch, casting, and deletion. Downloads ~360 MB.
enum KokoroTest {
    /// `[LL_KOKORO_THREADS=2] LineLearner --kokorobench <model folder>`: how fast a model renders,
    /// as audio seconds made per second, and the memory it takes. The folder is named as
    /// `KokoroModel` names it ("kokoro-v1.0", "kokoro-v1.0-int8").
    static func bench(model: URL) {
        Headless.run {
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("kokorobench-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: out) }
            let lines = [
                "Talk?",
                "I only wanted to see what was inside the box, that's all.",
                "You can't just open it. It isn't ours, and you know perfectly well what happened the last time somebody in this family went poking about in things that didn't belong to them.",
                "Fine. But if it starts ticking, I'm leaving, and I'm taking the good chairs with me.",
            ]
            func memory() -> Double {
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
                _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
                return Double(info.phys_footprint) / 1e6
            }
            let before = memory()
            var loadTime = 0.0, audio = 0.0, time = 0.0
            for (i, line) in lines.enumerated() {
                let url = out.appendingPathComponent("\(i).caf")
                let start = Date()
                do {
                    try await KokoroEngine.shared.render(line, voice: i.isMultiple(of: 2) ? "af_heart" : "bm_george", speed: 1, to: url, model: model)
                } catch {
                    print("failed: \(error.localizedDescription)"); exit(1)
                }
                let took = Date().timeIntervalSince(start)
                let seconds = (try? AVAudioFile(forReading: url)).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
                if i == 0 { loadTime = took } else { audio += seconds; time += took }
                print(String(format: "  %5.2f s for %5.2f s of audio  %@", took, seconds, String(line.prefix(40))))
            }
            print(String(format: "%@: first line (with loading) %.2f s; then %.1f× real time; memory +%.0f MB",
                         model.lastPathComponent, loadTime, audio / max(time, 0.001), memory() - before))
        }
    }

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
            check(sawProgress || already, "download progress reported")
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
            check(abs(ClipPlayer.duration(of: pitchURL) - normal) < 0.3, "pitch shifted, same length")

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
                check(!LocalModelCatalog.isInstalled(kokoro) && !FileManager.default.fileExists(atPath: LocalModelCatalog.folder(LocalModelCatalog.kokoroVoices).path),
                      "deleting removes the voices")
                check((try? await provider.voices()) == nil, "Kokoro is no longer offered")
            } else {
                print("    kept (LL_KEEP_MODEL)")
            }
            checks.finish()
        }
    }
}
