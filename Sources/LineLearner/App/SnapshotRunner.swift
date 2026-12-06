import AppKit
import AVFoundation
import Speech
import SwiftUI
import LineLearnerCore

/// `LineLearner --snapshot <dir>` renders key screens to PNGs using a throwaway library,
/// entirely off-screen, then exits. Used for visual review and README screenshots.
enum SnapshotRunner {
    static func run(outputDirectory: URL) {
        // LL_APPEARANCE=light|dark renders in that appearance regardless of the system setting.
        switch ProcessInfo.processInfo.environment["LL_APPEARANCE"] {
        case "light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case "dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        Headless.run { await render(to: outputDirectory) }
    }

    /// `LineLearner --selftest`: exercises the real audio pipeline headlessly (no playback, no UI):
    /// voice catalog → auto-casting → Apple rendering → cache → export mix. Prints a report and exits.
    static func selfTest() {
        Headless.run {
            let checks = Checklist()
            let check = checks.check
            let library = FileManager.default.temporaryDirectory.appendingPathComponent("linelearner-selftest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: library) }
            let model = AppModel(storeDirectory: library)

            print("Sign-in")
            // The browser's part is played by a request from here, and the code goes nowhere.
            if let callback = try? LoopbackCallback(), let port = try? await callback.start() {
                _ = try? await URLSession.shared.data(from: URL(string: "http://localhost:\(port)/favicon.ico")!)
                let page = try? await URLSession.shared.data(from: URL(string: "http://localhost:\(port)\(LoopbackCallback.path)?code=abc&state=xyz")!)
                let query = try? await callback.query()
                check(query == ["code": "abc", "state": "xyz"], "the browser's return to this Mac is heard, past a favicon request")
                check(page.map { String(decoding: $0.0, as: UTF8.self).contains("signed in") } == true, "and answered with a page saying so")
                let closed = try? LoopbackCallback()
                closed?.stop()
                let stopped: Bool
                do { _ = try await closed?.query(); stopped = false } catch { stopped = error is CancellationError }
                check(stopped, "a cancelled sign-in stops waiting")
            } else {
                check(false, "sign-in listener starts")
            }

            print("Voices")
            let voices = await model.voices.loadVoices(AppleSpeechProvider.providerID)
            check(!voices.isEmpty, "\(voices.count) Apple voices; best: \(voices.prefix(3).map(\.name).joined(separator: ", "))")
            check(!voices.contains { AppleSpeechProvider.legacyVoices.contains($0.name) }, "legacy voices excluded")
            let neural = voices.filter(AppleSpeechProvider.isNeural).count
            let everything = (try? await AppleSpeechProvider(includeStandardVoices: true).voices()) ?? []
            check(neural < AppleSpeechProvider.enoughNeuralVoices ? voices.count == everything.count : neural == voices.count,
                  "\(voices.count) listed: neural voices only when there are enough (\(everything.count) with standard voices shown)")

            print("Siri voices")
            let siri = voices.filter { AppleSpeechProvider.isSiriVoice($0.id) }
            let usingService = siri.contains { SiriAssistantVoices.isSiriAssistantVoice($0.id) }
            check(siri.count >= 6, "\(siri.count) Siri voices via \(usingService ? "Siri's speech service" : "NSSpeechSynthesizer"): \(siri.map { $0.name.replacingOccurrences(of: "Siri · ", with: "") }.joined(separator: ", "))")
            let siriLine = "Just a second, sweetie. Let me finish this email."
            // Four at a time, as Prepare Audio does, to prove the service handles parallel renders.
            await withTaskGroup(of: (VoiceInfo, URL?, String).self) { group in
                var pending = siri.makeIterator()
                func add() {
                    guard let voice = pending.next() else { return }
                    group.addTask {
                        let request = SpeechRequest(text: siriLine, voice: VoiceSelection(providerID: AppleSpeechProvider.providerID, voiceID: voice.id, displayName: voice.name), direction: nil, persona: nil)
                        do { return (voice, try await model.voices.clip(for: request), "") } catch { return (voice, nil, error.localizedDescription) }
                    }
                }
                for _ in 0..<4 { add() }
                for await (voice, url, error) in group {
                    if let url {
                        let heard = (try? await Transcriber.transcribe(url)) ?? ""
                        let recall = VoiceTest.wordRecall(expected: siriLine, heard: heard)
                        check(ClipPlayer.duration(of: url) > 1.5 && recall > 0.8,
                              String(format: "%@: %.2fs, %.0f%% of words heard", voice.name, ClipPlayer.duration(of: url), recall * 100))
                    } else {
                        check(false, "\(voice.name) failed: \(error)")
                    }
                    add()
                }
            }
            if let voice = siri.first {
                let request = SpeechRequest(text: siriLine, voice: VoiceSelection(providerID: AppleSpeechProvider.providerID, voiceID: voice.id, displayName: voice.name, pitch: 1.3), direction: nil, persona: nil)
                let url = try? await model.voices.clip(for: request)
                check(url.map(ClipPlayer.duration) ?? 0 > 1.5, "\(voice.name) renders pitch-shifted")
            }

            print("Importing files")
            do {
                let dir = library.appendingPathComponent("import-tests")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let cp1252 = dir.appendingPathComponent("windows.txt")
                try "JOSÉ: It's “fine”.\nMARÍA: ¿Sí?".data(using: .windowsCP1252)!.write(to: cp1252)
                let text = try await ScriptImporter.text(from: cp1252)
                check(text.hasPrefix("JOSÉ: It's"), "Windows-1252 text file reads correctly: \(text.prefix(18))")
                let fdx = dir.appendingPathComponent("dual.fdx")
                try """
                <?xml version="1.0"?><FinalDraft><Content>
                <Paragraph Type="Character"><Text>MOM</Text></Paragraph><Paragraph Type="Dialogue"><Text>Dinner!</Text></Paragraph>
                <Paragraph><DualDialogue><Paragraph Type="Character"><Text>KID</Text></Paragraph><Paragraph Type="Dialogue"><Text>Coming!</Text></Paragraph>
                <Paragraph Type="Character"><Text>DAD</Text></Paragraph><Paragraph Type="Dialogue"><Text>Huh?</Text></Paragraph></DualDialogue></Paragraph>
                </Content><TitlePage><Content><Paragraph Type="Text"><Text>THE BOX</Text></Paragraph><Paragraph Type="Text"><Text>Written by Sam</Text></Paragraph></Content></TitlePage></FinalDraft>
                """.write(to: fdx, atomically: true, encoding: .utf8)
                let fdxText = try await ScriptImporter.text(from: fdx)
                check(fdxText.components(separatedBy: "Huh?").count == 2 && !fdxText.contains("Written by"),
                      "Final Draft: dual dialogue once, title page left out")
            } catch {
                check(false, "import tests failed: \(error)")
            }

            print("Concurrent rendering integrity")
            if let apple = voices.first {
                let texts = ["Talk?", "About what?", "Anything. The weather. Dad.", "I know. I heard it."]
                let sequentialVoice = VoiceSelection(providerID: AppleSpeechProvider.providerID, voiceID: apple.id, displayName: apple.name)
                var concurrentVoice = sequentialVoice
                concurrentVoice.rate = 1.01 // distinct cache keys, same sound
                var sequential: [Double] = []
                for t in texts {
                    let url = try? await model.voices.clip(for: SpeechRequest(text: t, voice: sequentialVoice, direction: nil, persona: nil))
                    sequential.append(url.map(ClipPlayer.duration) ?? 0)
                }
                // Start all four renders at once, as prefetching does.
                let tasks = texts.map { t in
                    Task { try? await model.voices.clip(for: SpeechRequest(text: t, voice: concurrentVoice, direction: nil, persona: nil)) }
                }
                var concurrent: [Double] = []
                for task in tasks { concurrent.append(await task.value.map(ClipPlayer.duration) ?? 0) }
                let worst = zip(sequential, concurrent).map { abs($0 - $1) / max($0, 0.01) }.max() ?? 0
                print("    sequential: \(sequential.map { String(format: "%.2f", $0) }) concurrent: \(concurrent.map { String(format: "%.2f", $0) })")
                check(worst < 0.1, "concurrent renders match sequential ones")
            }

            print("Playback (muted)")
            if let apple = voices.first {
                let player = ClipPlayer()
                player.muted = true
                let voice = VoiceSelection(providerID: AppleSpeechProvider.providerID, voiceID: apple.id, displayName: apple.name)
                for (text, pauseBefore) in [("Fuck it.", 0.0), ("Talk?", 2.4), ("About what?", 0.35)] {
                    guard let url = try? await model.voices.clip(for: SpeechRequest(text: text, voice: voice, direction: nil, persona: nil)) else { continue }
                    try? await Task.sleep(for: .seconds(pauseBefore))
                    let full = ClipPlayer.duration(of: url)
                    let speech = AudioEffects.analyse(url)?.speech
                    let expected = speech.map { Double($0.count) / (try! AVAudioFile(forReading: url)).processingFormat.sampleRate } ?? full
                    let started = Date()
                    try? await player.play([url])
                    let took = Date().timeIntervalSince(started)
                    // "Finished" means heard, so the output device's latency counts (Bluetooth adds a lot).
                    let latency = player.outputLatency
                    check(took >= expected * 0.95 && took < expected + 0.6 + 2 * latency,
                          String(format: "“%@” after %.1fs pause: clip %.2fs, speech %.2fs (%.2fs of padding trimmed), played %.2fs", text, pauseBefore, full, expected, full - expected, took))
                }
            }

            print("What a cloud voice is sent")
            do {
                let cloud = OpenRouterProvider(apiKey: nil, model: "google/gemini-3.1-flash-tts-preview")
                func request(_ text: String, _ direction: String?, _ persona: String?, model: String? = nil) -> SpeechRequest {
                    SpeechRequest(text: text, voice: VoiceSelection(providerID: OpenRouterProvider.providerID, voiceID: "Kore", displayName: "Kore", model: model),
                                  direction: direction, persona: persona)
                }
                let directed = cloud.body(for: request("Get <out>.", "to MARTHA, whispering; beat", "a gruff old sea captain"), text: "Get <out>.")
                check(directed["model"] as? String == OpenRouterSpeechCatalog.defaultModel, "the 3.1 preview renders with its successor: \(directed["model"] ?? "")")
                check(directed["input"] as? String == "Get out.", "the line goes alone, as written: “\(directed["input"] ?? "")”")
                check(directed["instructions"] as? String == "whispering", "its direction goes apart, without the staging: “\(directed["instructions"] ?? "")”")
                let plain = cloud.body(for: request("Get out.", "beat", "a gruff old sea captain"), text: "Get out.")
                check(plain["instructions"] as? String == "gruff", "an undirected line gets the character's manner: “\(plain["instructions"] ?? "")”")
                let deaf = cloud.body(for: request("Get out.", "whispering", "gruff", model: "deepgram/aura-2"), text: "Get out.")
                check(deaf["instructions"] == nil, "nothing but the line goes to a model that would read direction aloud")
                let a = model.voices.fileURL(for: request("Get out.", "to MARTHA, whispering", "a gruff old sea captain", model: OpenRouterSpeechCatalog.defaultModel))
                let b = model.voices.fileURL(for: request("Get out.", "whispering; crossing left", "a gruff, tall sea captain", model: "google/gemini-3.1-flash-tts-preview"))
                let c = model.voices.fileURL(for: request("Get out.", "shouting", "a gruff old sea captain", model: OpenRouterSpeechCatalog.defaultModel))
                check(a == b && a != c, "clips are cached by what was sent: edits that change nothing audible don't re-render")
            }

            print("OpenRouter catalog (public, no key needed)")
            do {
                let models = try await OpenRouterSpeechCatalog.models()
                check(models.contains { $0.id == OpenRouterSpeechCatalog.defaultModel }, "default model \(OpenRouterSpeechCatalog.defaultModel) is listed (\(models.count) speech models)")
                let orVoices = try await OpenRouterSpeechCatalog.voices(for: OpenRouterSpeechCatalog.defaultModel)
                let female = orVoices.filter { $0.gender == .female }.count, male = orVoices.filter { $0.gender == .male }.count
                check(orVoices.count >= 20, "\(orVoices.count) voices (\(female) female, \(male) male), e.g. \(orVoices.prefix(4).map { "\($0.name) (\($0.detail))" }.joined(separator: ", "))")
                if let m = models.first(where: { $0.id == OpenRouterSpeechCatalog.defaultModel }) {
                    print("    price ≈ $\(Int(m.dollarsPerMillionCharacters ?? 0)) per 1M characters")
                }
                for other in ["hexgrad/kokoro-82m", "deepgram/aura-2", "minimax/speech-2.8-hd", "x-ai/grok-voice-tts-1.0"] {
                    let v = (try? await OpenRouterSpeechCatalog.voices(for: other)) ?? []
                    let known = v.filter { $0.gender != .unknown }.count
                    print("    \(other): \(v.count) voices, \(known) with gender — \(v.prefix(3).map(\.name).joined(separator: ", "))")
                }
                var sample = Script(title: "t", characters: sampleRoles())
                sample.blocks = []
                let cast = VoiceCasting.cast(script: sample, voices: orVoices, providerID: OpenRouterProvider.providerID, model: OpenRouterSpeechCatalog.defaultModel, supportsPitch: false)
                check(Set(cast.voices.values.map(\.voiceID)).count == cast.voices.count, "casting 6 roles gives 6 distinct voices: \(cast.voices.values.map(\.displayName).sorted().joined(separator: ", "))")
            } catch {
                check(false, "catalog failed: \(error.localizedDescription)")
            }

            print("Casting")
            await model.loadSample()
            guard let script = model.selectedScript else { print("  ✘ sample failed to load"); exit(1) }
            for role in script.characters {
                print("    \(role.name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(role.gender.rawValue)/\(role.age.rawValue) → \(role.voice?.displayName ?? "none") pitch \(role.voice.map { String(format: "%.2f", $0.pitch) } ?? "-")")
            }
            let solo = script.characters.filter(\.isIndividual)
            check(solo.allSatisfy { $0.voice != nil }, "every character has a voice")
            check(Set(solo.compactMap { $0.voice.map { "\($0.voiceID)|\($0.pitch)" } }).count == solo.count, "voices are distinct")
            check(script.narrator != nil, "narrator cast: \(script.narrator?.displayName ?? "-")")

            print("Rendering")
            let line = script.blocks.first { $0.kind == .dialogue }!
            let request = model.voices.requests(for: .character(line.characterID!), text: line.spokenText, direction: nil, in: script)[0]
            let start = Date()
            do {
                let url = try await model.voices.clip(for: request)
                let duration = ClipPlayer.duration(of: url)
                check(duration > 0.2, String(format: "rendered “%@” → %.2fs audio in %.2fs", line.spokenText, duration, Date().timeIntervalSince(start)))
                let again = Date()
                _ = try await model.voices.clip(for: request)
                check(Date().timeIntervalSince(again) < 0.05, "second request served from cache")

                // Cloud voices keep one render at any speed; the speed is applied afterwards.
                var cloud = request
                cloud.voice = VoiceSelection(providerID: OpenRouterProvider.providerID, voiceID: "Kore", displayName: "Kore", rate: 1)
                var faster = cloud
                faster.voice.rate = 1.5
                check(cloud.cacheKey == faster.cacheKey && faster.playbackRate == 1.5, "cloud voice speed doesn't change the cache key")
                var appleFaster = request
                appleFaster.voice.rate = 1.5
                check(appleFaster.cacheKey != request.cacheKey && appleFaster.playbackRate == 1, "Apple voice speed is rendered in")
                let sped = FileManager.default.temporaryDirectory.appendingPathComponent("ll-speed-\(UUID().uuidString).caf")
                defer { try? FileManager.default.removeItem(at: sped) }
                try await AudioEffects.convert(url, to: sped, pitch: 1, rate: 1.5)
                let spedDuration = ClipPlayer.duration(of: sped)
                check(abs(spedDuration - duration / 1.5) < 0.1, String(format: "offline 1.5× speed: %.2fs → %.2fs", duration, spedDuration))
                // Rehearsal speed: a stretched copy made once, then reused; 1× plays the clip itself.
                let fast = try await model.voices.playable(url, rate: 1.15)
                check(abs(ClipPlayer.duration(of: fast) - duration / 1.15) < 0.05 && fast != url,
                      String(format: "1.15× rehearsal copy: %.2fs → %.2fs", duration, ClipPlayer.duration(of: fast)))
                let again1 = Date()
                let reused = try await model.voices.playable(url, rate: 1.15)
                check(reused == fast && Date().timeIntervalSince(again1) < 0.05, "sped-up copy is reused")
                check(try await model.voices.playable(url, rate: 1) == url, "1× plays the original clip")
            } catch {
                check(false, "render failed: \(error)")
            }

            print("Export")
            var trimmed = script
            trimmed.blocks = Array(script.blocks.prefix(8))
            trimmed.myCharacterIDs = [script.characters.first { $0.name == "KID" }!.id]
            let out = library.appendingPathComponent("rehearsal.m4a")
            do {
                try await AudioExporter.export(script: trimmed, options: .init(kind: .rehearsalTrack), voices: model.voices, to: out) { _, _ in }
                let duration = ClipPlayer.duration(of: out)
                check(duration > 3, String(format: "rehearsal track: %.1fs m4a", duration))
                // Both formats of the same read-through; LL_KEEP_EXPORTS keeps them for listening/measuring.
                let keep = ProcessInfo.processInfo.environment["LL_KEEP_EXPORTS"].map { URL(fileURLWithPath: $0) } ?? library
                for format in AudioExporter.Format.allCases {
                    let file = keep.appendingPathComponent("read-through.\(format.fileExtension)")
                    try await AudioExporter.export(script: trimmed, options: .init(kind: .readThrough, format: format), voices: model.voices, to: file) { _, _ in }
                    let d = ClipPlayer.duration(of: file)
                    let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                    check(d > 3, String(format: "read-through %@: %.1fs, %@", format.fileExtension, d, fileSize(Int64(size))))
                }
            } catch {
                check(false, "export failed: \(error)")
            }

            print("Export settings")
            do {
                // Ensemble lines mix every voice, overlapping (as at playback), not one after another.
                if let group = script.characters.first(where: { !$0.isIndividual && !$0.isChorus }),
                   let block = script.blocks.first(where: { $0.characterID == group.id }) {
                    var ensemble = script
                    ensemble.blocks = [block]
                    ensemble.myCharacterIDs = []
                    let requests = model.voices.requests(for: .character(group.id), text: block.spokenText, direction: nil, in: ensemble)
                    var clips: [Double] = []
                    for r in requests { clips.append(ClipPlayer.duration(of: try await model.voices.clip(for: r))) }
                    var o = AudioExporter.Options()
                    o.lineGap = 0
                    o.trimSilence = false
                    let file = library.appendingPathComponent("ensemble.wav")
                    o.format = .wav
                    try await AudioExporter.export(script: ensemble, options: o, voices: model.voices, to: file) { _, _ in }
                    let d = ClipPlayer.duration(of: file)
                    check(requests.count > 1 && d >= clips.max()! - 0.05 && d < clips.reduce(0, +) - 0.1,
                          String(format: "ensemble line: %d voices together, %.2fs (longest %.2fs, end to end %.2fs)", requests.count, d, clips.max() ?? 0, clips.reduce(0, +)))
                } else {
                    check(false, "sample has an ensemble line")
                }

                var o = AudioExporter.Options()
                o.format = .wav
                let normal = library.appendingPathComponent("speed-1.wav"), fast = library.appendingPathComponent("speed-1.5.wav")
                try await AudioExporter.export(script: trimmed, options: o, voices: model.voices, to: normal) { _, _ in }
                o.speed = 1.5
                try await AudioExporter.export(script: trimmed, options: o, voices: model.voices, to: fast) { _, _ in }
                let ratio = ClipPlayer.duration(of: normal) / ClipPlayer.duration(of: fast)
                check(abs(ratio - 1.5) < 0.15, String(format: "1.5× export runs %.2f× shorter", ratio))
                // The length shown before exporting, against the real thing for the whole sample.
                let whole = library.appendingPathComponent("whole.wav")
                try await AudioExporter.export(script: script, options: o, voices: model.voices, to: whole) { _, _ in }
                let estimate = AudioExporter.estimatedDuration(of: script, options: o)
                check(abs(estimate / ClipPlayer.duration(of: whole) - 1) < 0.2,
                      String(format: "length estimate %.0fs for a %.0fs file", estimate, ClipPlayer.duration(of: whole)))

                // Stereo: the busiest character stands left of centre, so their line is louder on the left.
                o = AudioExporter.Options()
                o.format = .wav
                o.stereo = true
                var solo = trimmed
                let lead = AudioExporter.stagePositions(for: script).min { $0.value < $1.value }!
                solo.blocks = [script.blocks.first { $0.characterID == lead.key && $0.kind == .dialogue }!]
                let wide = library.appendingPathComponent("stereo.wav")
                try await AudioExporter.export(script: solo, options: o, voices: model.voices, to: wide) { _, _ in }
                let stereo = try AVAudioFile(forReading: wide)
                let buffer = AVAudioPCMBuffer(pcmFormat: stereo.processingFormat, frameCapacity: AVAudioFrameCount(stereo.length))!
                try stereo.read(into: buffer)
                func rms(_ c: Int) -> Float {
                    let data = buffer.floatChannelData![c]
                    return sqrt((0..<Int(buffer.frameLength)).reduce(Float(0)) { $0 + data[$1] * data[$1] } / Float(max(1, buffer.frameLength)))
                }
                check(stereo.fileFormat.channelCount == 2 && rms(0) > rms(1) * 1.5,
                      String(format: "stereo: %d channels, character at %.2f is %.1f dB louder on the left", stereo.fileFormat.channelCount, lead.value, 20 * log10(rms(0) / max(rms(1), 1e-6))))

                // A chime before each of your lines, and the time left for them, change only the gaps.
                o = AudioExporter.Options(kind: .rehearsalTrack, format: .wav)
                let plain = library.appendingPathComponent("rehearsal-plain.wav"), chimed = library.appendingPathComponent("rehearsal-chime.wav")
                try await AudioExporter.export(script: trimmed, options: o, voices: model.voices, to: plain) { _, _ in }
                o.toneBeforeMyLines = true
                o.myLineTime = 2
                try await AudioExporter.export(script: trimmed, options: o, voices: model.voices, to: chimed) { _, _ in }
                let mine = AudioExporter.steps(for: trimmed, options: o).filter { if case .gap = $0.action { true } else { false } }
                let gaps = mine.reduce(0.0) { total, step in if case .gap(let s) = step.action { total + s } else { total } }
                let added = ClipPlayer.duration(of: chimed) - ClipPlayer.duration(of: plain)
                check(!mine.isEmpty && abs(added - (gaps + Double(mine.count) * 0.4)) < 0.1,
                      String(format: "chime + twice the time for %d lines adds %.2fs (expected %.2fs)", mine.count, added, gaps + Double(mine.count) * 0.4))

                // Settings survive a relaunch, and settings saved by an older build still load.
                var saved = AudioExporter.Options(kind: .cueTrack, format: .wav)
                saved.speed = 1.3
                saved.stereo = true
                saved.range = 0..<3
                let decoded = try JSONDecoder().decode(AudioExporter.Options.self, from: JSONEncoder().encode(saved))
                saved.range = nil
                let older = try JSONDecoder().decode(AudioExporter.Options.self, from: Data(#"{"kind":"rehearsalTrack","lineGap":0.6}"#.utf8))
                check(decoded == saved && older.kind == .rehearsalTrack && older.lineGap == 0.6 && older.speed == 1 && !older.stereo,
                      "export settings save and load (part of the script is never saved)")
                check(ExportView.safeFileName("01 Scene 2: Home/Away.") == "01 Scene 2 – Home-Away", "scene file names are safe for Finder")
            } catch {
                check(false, "export settings failed: \(error)")
            }

            print("Prepare all audio + package round trip")
            if var script = model.selectedScript {
                script.myCharacterIDs = []
                let summary = model.preparer.summary(for: script, settings: model.settings)
                model.preparer.start(summary.missing, scriptID: script.id)
                while model.preparer.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
                let after = model.preparer.summary(for: script, settings: model.settings)
                check(after.missing.isEmpty, "prepared \(summary.missing.count) missing of \(summary.total) lines; now \(after.cached)/\(after.total) ready")

                let package = library.appendingPathComponent("test.\(ScriptPackage.fileExtension)")
                do {
                    let requests = model.audioRequests(for: script)
                    var stages: [String] = [], last: ScriptPackage.ExportProgress?
                    let count = try await ScriptPackage.export(script, requests: requests, voices: model.voices, to: package) { p in
                        let name = p.stage == .gathering ? "gathering" : "compressing"
                        if stages.last != name { stages.append(name) }
                        last = p
                    }
                    try? await Task.sleep(for: .milliseconds(200)) // let the last progress report land
                    check(stages == ["gathering", "compressing"] && last.map { $0.total > 0 && $0.done == $0.total } == true,
                          "export reports progress: \(stages.joined(separator: " → ")), \(last.map { "\($0.done) of \($0.total) bytes" } ?? "none")")
                    // Cancelling part-way leaves no half-written package behind.
                    let cancelled = library.appendingPathComponent("cancelled.\(ScriptPackage.fileExtension)")
                    let job = Task { try await ScriptPackage.export(script, requests: requests, voices: model.voices, to: cancelled) }
                    job.cancel()
                    let outcome = await job.result
                    check((try? outcome.get()) == nil && !FileManager.default.fileExists(atPath: cancelled.path), "cancelling an export leaves no file")
                    let size = (try? package.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    check(count == requests.count, "package has \(count) audio files, \(fileSize(Int64(size)))")
                    let otherMacCache = library.appendingPathComponent("other-mac-cache")
                    let (imported, copied) = try await ScriptPackage.unpack(package, cacheDirectory: otherMacCache)
                    let names = requests.compactMap { model.voices.cachedURL(for: $0)?.lastPathComponent }
                    let present = names.filter { FileManager.default.fileExists(atPath: otherMacCache.appendingPathComponent($0).path) }.count
                    check(imported.blocks.count == script.blocks.count && present == names.count,
                          "unpacked on “another Mac”: \(imported.blocks.count) blocks, \(copied) audio files, \(present)/\(names.count) lines playable without rendering")
                } catch {
                    check(false, "package round trip failed: \(error)")
                }
            }

            print("Recordings")
            if let script = model.selectedScript,
               let line = script.blocks.first(where: { $0.kind == .dialogue && $0.characterID != nil && !$0.spokenText.isEmpty }),
               let take = model.voices.recordingRequest(forBlock: line) {
                let speaker = line.characterID!
                // A stand-in take: any real audio file will do.
                @MainActor func makeTake(_ words: String) async throws -> URL {
                    let voice = model.voices.requests(for: .character(speaker), text: words, direction: nil, in: script)[0]
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).caf")
                    try FileManager.default.copyItem(at: try await model.voices.clip(for: voice), to: copy)
                    return copy
                }
                do {
                    try model.voices.saveRecording(try await makeTake("This is my own take."), for: take)
                    let saved = model.voices.cachedURL(for: take)
                    check(saved?.deletingLastPathComponent().standardizedFileURL == VoiceService.recordingsDirectory.standardizedFileURL,
                          "take saved in Application Support, not the cache")
                    let asked = model.voices.requests(for: .character(speaker), text: line.spokenText, direction: nil, in: script)
                    check(asked == [take], "the line plays the take instead of the voice")
                    let summary = model.preparer.summary(for: script, settings: model.settings)
                    check(summary.all.contains(take) && !summary.missing.contains(take), "Prepare Audio counts the take as ready")
                    let fast = try await model.voices.playable(saved!, rate: 1.2)
                    check(FileManager.default.fileExists(atPath: fast.path), "sped-up copy of the take")
                    try model.voices.saveRecording(try await makeTake("A second take."), for: take)
                    check(!FileManager.default.fileExists(atPath: fast.path), "recording again drops the old sped-up copy")
                    model.voices.deleteAudio(for: model.voices.allRequests(for: script, readDirections: true, readHeadings: true))
                    check(model.voices.cachedURL(for: take) != nil, "deleting the script's audio keeps the take")
                    let package = library.appendingPathComponent("takes.\(ScriptPackage.fileExtension)")
                    let requests = model.audioRequests(for: script)
                    _ = try await ScriptPackage.export(script, requests: requests, voices: model.voices, to: package)
                    // Another Mac: the package unpacks into the cache; the take is filed when first asked for.
                    let name = model.voices.cachedURL(for: take)!.lastPathComponent
                    let unpacked = library.appendingPathComponent("unpacked")
                    _ = try await ScriptPackage.unpack(package, cacheDirectory: unpacked)
                    check(FileManager.default.fileExists(atPath: unpacked.appendingPathComponent(name).path), "shared packages include the take")
                    try FileManager.default.moveItem(at: model.voices.cachedURL(for: take)!, to: model.voices.cacheDirectory.appendingPathComponent(name))
                    check(model.voices.cachedURL(for: take)?.deletingLastPathComponent().standardizedFileURL == VoiceService.recordingsDirectory.standardizedFileURL,
                          "an unpacked take is filed with the recordings")
                    var edited = script
                    edited.blocks[edited.index(ofBlock: line.id)!].segments = [.spoken(line.spokenText + " Changed.")]
                    let changed = model.voices.requests(for: .character(speaker), text: edited.blocks[edited.index(ofBlock: line.id)!].spokenText, direction: nil, in: edited)
                    check(changed.first?.voice.providerID != RecordingProvider.providerID, "changing the words goes back to the voice")
                    if let other = script.characters.first(where: { $0.id != speaker && !$0.isChorus }) {
                        model.voices.moveRecordings(of: script.blocks, from: speaker, to: other.id)
                        let moved = model.voices.recordingRequest(for: .character(other.id), text: line.spokenText)
                        check(model.voices.cachedURL(for: moved) != nil && model.voices.cachedURL(for: take) == nil, "merging characters keeps the take")
                        model.voices.deleteRecording(for: moved)
                    }
                    model.voices.deleteRecording(for: take)
                    check(model.voices.cachedURL(for: take) == nil, "removing the take")
                } catch {
                    check(false, "recording pipeline failed: \(error)")
                    model.voices.deleteRecording(for: take)
                }
            }

            print("Search and adding lines")
            if let script = model.selectedScript {
                let hits = ScriptSearch.matches(for: "sweetie", in: script)
                check(hits.first?.block.plainText.contains("sweetie") == true, "“sweetie” finds \(hits.count) line(s)")
                let curly = ScriptSearch.matches(for: "it’s NOT about", in: script)
                check(curly.contains { $0.block.plainText.contains("It's not about") }, "search ignores case and curly quotes")
                let kid = script.characters.first { $0.name == "KID" }!
                let byName = ScriptSearch.matches(for: "kid", in: script)
                check(!byName.isEmpty && byName.contains { $0.block.characterID == kid.id } && byName.allSatisfy { ($0.speaker?.name ?? "").contains("KID") || $0.block.plainText.lowercased().contains("kid") }, "a character's name finds their lines")
                let first = script.blocks.first { $0.kind == .dialogue }!
                model.insertLine(near: first.id, in: script.id)
                let added = model.editingBlockID
                let withNew = model.selectedScript!
                let newIndex = added.flatMap { withNew.index(ofBlock: $0) }
                check(newIndex == withNew.index(ofBlock: first.id)! + 1 && withNew.blocks[newIndex!].characterID != nil && withNew.blocks[newIndex!].characterID != first.characterID,
                      "Add Line Below: an empty line for the other speaker, opened for typing")
                model.editingBlockID = nil
                check(model.selectedScript!.blocks.count == script.blocks.count, "closing it empty removes it again")
                model.insertLine(near: first.id, above: true, in: script.id)
                let kept = model.editingBlockID!
                model.update(script.id) { s in s.blocks[s.index(ofBlock: kept)!].segments = [.spoken("A brand new line.")] }
                model.editingBlockID = nil
                let after = model.selectedScript!
                check(after.index(ofBlock: kept) == after.index(ofBlock: first.id)! - 1, "a typed line is kept, above")
                let newcomer = model.character(named: "Stranger", in: script.id)
                check(newcomer != nil && model.selectedScript!.character(newcomer)?.name == "STRANGER", "a new character can be added from the editor")
                check(model.character(named: "kid", in: script.id) == kid.id, "typing an existing name reuses that character")

                print("Picking up where you left off")
                let later = script.blocks.filter { $0.kind == .dialogue }[5]
                model.engine.mode = .listen
                model.engine.jump(to: later.id, in: script.id)
                let reopened = AppModel(storeDirectory: library)
                check(reopened.selectedScriptID == script.id && reopened.engine.currentBlockID == later.id && reopened.engine.scriptID == script.id,
                      "reopening the app lands on the line you were on")

                print("Narrator casting note")
                let direction = "The lights fade."
                let before = model.voices.requests(for: .narrator, text: direction, direction: nil, in: model.selectedScript!)
                check(before.first?.persona == "a calm, neutral stage narrator", "without a note, the narrator sounds as before (saved audio still matches)")
                model.update(script.id) { $0.narratorNote = "warm, older British storyteller" }
                let noted = model.voices.requests(for: .narrator, text: direction, direction: nil, in: model.selectedScript!)
                let decoded = try? ScriptStore.decoder.decode(Script.self, from: ScriptStore.encoder.encode(model.selectedScript!))
                check(noted.first?.persona == "warm, older British storyteller" && decoded?.narratorNote == "warm, older British storyteller",
                      "the narrator's note shapes their voice and is saved with the script")
            }

            print("Speech")
            let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            check(recognizer?.supportsOnDeviceRecognition == true, "on-device recognition available")

            checks.finish()
        }
    }

    /// `LineLearner --layoutcheck <variant>`: hosts a real SwiftUI hierarchy (toolbar bridging
    /// included) in an off-screen window for a few seconds, to catch layout feedback loops.
    static func layoutCheck(variant: String) {
        UserDefaults.standard.set(false, forKey: "NSApplicationCrashOnExceptions")
        Headless.run {
            let library = FileManager.default.temporaryDirectory.appendingPathComponent("linelearner-layout-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: library) }
            let model = AppModel(storeDirectory: library)
            let liveLoad = variant.hasPrefix("live")
            if !liveLoad { await model.loadSample() }
            let script = model.selectedScript ?? Script(title: "")
            let root: AnyView = switch variant {
            case "live", "live-import": AnyView(RootView().frame(minHeight: 620))
            case "workspace": AnyView(NavigationStack { ScriptWorkspace(script: script) })
            case "reader": AnyView(ScriptReaderView(script: script))
            case "bar": AnyView(RehearsalBar(script: script))
            case "inspector": AnyView(CastInspector(script: script))
            case "header": AnyView(ScrollView { ScriptHeader(script: script) })
            default: AnyView(RootView())
            }
            let controller = NSHostingController(rootView: root.environment(model))
            controller.sceneBridgingOptions = [.toolbars, .title]
            controller.sizingOptions = [.minSize] // as the app's `.windowResizability(.contentMinSize)`
            let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: 1300, height: 860),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.contentViewController = controller
            window.toolbarStyle = .unified
            window.setFrame(CGRect(x: -30_000, y: -30_000, width: 1300, height: 860), display: true)
            window.orderFrontRegardless()
            /// The smallest the window's content can be: it must never open or shrink below this.
            func reportMinimum(_ label: String) {
                let min = controller.sizeThatFits(in: CGSize(width: 1, height: 1))
                print("layoutcheck min \(label): \(Int(min.width))×\(Int(min.height)), window \(Int(window.contentLayoutRect.width))×\(Int(window.contentLayoutRect.height))")
            }
            try? await Task.sleep(for: .seconds(2))
            if variant == "live-import" {
                // The real flow: import sheet open over the welcome screen, then Create Script.
                print("layoutcheck: presenting import sheet")
                model.showImport = true
                try? await Task.sleep(for: .seconds(1.5))
                let result = ScriptParser().parse(SampleScript.fountain)
                await model.createScript(from: result, title: "Imported", author: "", source: SampleScript.fountain)
                model.showImport = false
                print("layoutcheck: created script, dismissed sheet")
            } else if liveLoad {
                print("layoutcheck: loading sample into live window")
                await model.loadSample()
            }
            try? await Task.sleep(for: .seconds(2))
            if let script = model.selectedScript, let kid = script.characters.first(where: { $0.name == "KID" }) {
                await exerciseLayout(model, playing: kid, in: script, pause: .seconds(0.6))
            }
            try? await Task.sleep(for: .seconds(1))
            reportMinimum("cast panel shown")
            window.setContentSize(CGSize(width: 900, height: 700)) // exercise a resize below the minimum too
            try? await Task.sleep(for: .seconds(2))
            reportMinimum("after shrinking to 900")
            model.showInspector = false
            try? await Task.sleep(for: .seconds(1))
            window.setContentSize(CGSize(width: 600, height: 700))
            try? await Task.sleep(for: .seconds(1))
            reportMinimum("cast panel hidden, shrunk")
            model.showInspector = true
            try? await Task.sleep(for: .seconds(1.5))
            reportMinimum("cast panel shown again")
            print("layoutcheck \(variant): survived")
        }
    }

    /// Everything that changes the rehearsal bar's or the cast panel's size: playing a character,
    /// Perform mode mid-line with a prompt showing, and the cast panel hidden and shown again.
    static func exerciseLayout(_ model: AppModel, playing role: Role, in script: Script, pause: Duration) async {
        guard let line = script.blocks.first(where: { $0.characterID == role.id }) else { return }
        model.toggleMe(role.id)
        model.engine.mode = .perform
        try? await Task.sleep(for: pause)
        model.engine.simulateListening(scriptID: script.id, blockID: line.id, transcript: "Mom", hintWords: 3)
        try? await Task.sleep(for: pause)
        model.showInspector.toggle()
        try? await Task.sleep(for: pause)
        model.showInspector.toggle()
        model.engine.stop()
        model.engine.mode = .listen
    }

    private static func render(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let library = FileManager.default.temporaryDirectory.appendingPathComponent("linelearner-snapshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: library) }

        let model = AppModel(storeDirectory: library)
        await snap(WelcomeView(), model: model, size: CGSize(width: 1100, height: 720), name: "welcome", in: dir)
        if ProcessInfo.processInfo.environment["LL_SNAPSHOT_STRESS"] != nil {
            await stress(model: model, dir: dir)
            return
        }

        await model.loadSample()
        guard let script = model.selectedScript,
              let kid = script.characters.first(where: { $0.name == "KID" }) else { return }
        model.update { $0.myCharacterIDs = [kid.id] }

        // Listen mode, cursor on the parent's first line.
        let parentLine = script.blocks.first { $0.plainText.contains("sweetie") }!
        model.engine.mode = .listen
        model.engine.jump(to: parentLine.id, in: script.id)
        await snap(RootView(), model: model, size: CGSize(width: 1440, height: 920), name: "listen", in: dir)
        // LL_SNAPSHOT_THEMES=1: the window and the Theme settings in each theme, and the tutorial.
        if ProcessInfo.processInfo.environment["LL_SNAPSHOT_THEMES"] != nil {
            for theme in AppTheme.allCases {
                for appearance in [AppTheme.Appearance.light, .dark] {
                    appearance.apply()
                    let name = "theme-\(theme.rawValue)-\(appearance.rawValue)"
                    await snap(RootView(), model: model, size: CGSize(width: 1200, height: 760), name: name, in: dir, theme: theme)
                    await snap(SettingsView(tab: SettingsView.themeTab), model: model, size: CGSize(width: 600, height: 560),
                               name: name + "-settings", in: dir, theme: theme)
                }
            }
            NSApp.appearance = nil
            await snap(TutorialView(), model: model, size: CGSize(width: 560, height: 440), name: "tutorial", in: dir)
            return
        }
        // Scrolled away from the current line: the bar offers a way back.
        let lastLine = script.blocks.last { $0.kind == .dialogue }!
        model.engine.jump(to: lastLine.id, in: script.id)
        await snap(RootView(), model: model, size: CGSize(width: 1100, height: 640), name: "current-line", in: dir) {
            model.scrollTarget = script.blocks.first?.id
        }
        model.engine.jump(to: parentLine.id, in: script.id)

        // Perform mode, mid-line with first-letter prompting and a hint.
        let kidLine = script.blocks.first { $0.plainText.contains("Grandpa helped") }!
        model.engine.mode = .perform
        model.settings.memoryLevel = .firstLetters
        model.engine.simulateListening(scriptID: script.id, blockID: kidLine.id, transcript: "Grandpa helped with the tape but the", hintWords: 3)
        await snap(RootView(), model: model, size: CGSize(width: 1440, height: 920), name: "perform", in: dir)

        model.engine.stop()
        // A line being edited in place on the page.
        model.engine.mode = .listen
        model.engine.jump(to: parentLine.id, in: script.id)
        model.editingBlockID = parentLine.id
        await snap(RootView(), model: model, size: CGSize(width: 1440, height: 920), name: "editing", in: dir)
        model.editingBlockID = nil
        model.engine.stop()
        await snap(ImportView(initialText: SampleScript.fountain), model: model, size: CGSize(width: 1000, height: 680), name: "import", in: dir)
        for tab in SettingsView.allTabs {
            await snap(SettingsView(tab: tab), model: model, size: CGSize(width: 600, height: 560), name: tab == 0 ? "settings" : "settings-\(tab)", in: dir)
        }
        var packing = AppModel.PackageExport(title: "The Box", destination: URL(fileURLWithPath: "/tmp/The Box.linelearnerpack"))
        (packing.stage, packing.done, packing.total, packing.files) = (.compressing, 610_000_000, 1_420_000_000, 212)
        await snap(PackageExportView(export: packing), model: model, size: CGSize(width: 440, height: 340), name: "share-compressing", in: dir)
        packing.stage = .done(lines: 212, of: 220, size: 1_390_000_000)
        await snap(PackageExportView(export: packing), model: model, size: CGSize(width: 440, height: 340), name: "share-done", in: dir)
        packing.stage = .failed("Couldn't create the package: No space left on device.")
        await snap(PackageExportView(export: packing), model: model, size: CGSize(width: 440, height: 300), name: "share-failed", in: dir)
        let kokoro = LocalModelCatalog.kokoro, breeze = LocalModelCatalog.breeze
        let before = (model.localModels.state(kokoro), model.localModels.state(breeze))
        for (name, k, b) in [("not-installed", LocalModels.State.notInstalled, LocalModels.State.notInstalled),
                             ("downloading", .downloading(part: "Kokoro v1.0 voices", done: 142_000_000, total: 349_906_910, bytesPerSecond: 21_400_000),
                              .downloading(part: "Breeze TTS 2 model", done: 1_900_000_000, total: 4_602_694_423, bytesPerSecond: 27_100_000)),
                             ("installed", .installed(bytes: 446_000_000), .installed(bytes: 5_290_000_000)),
                             ("failed", .failed("The download server answered 503."), .installing(part: "Breeze speech engine"))] {
            model.localModels.show(k, for: kokoro)
            model.localModels.show(b, for: breeze)
            await snap(VoiceSettings(), model: model, size: CGSize(width: 600, height: 1100), name: "local-voices-\(name)", in: dir)
        }
        model.localModels.show(before.0, for: kokoro)
        model.localModels.show(before.1, for: breeze)
        await snap(ExportView(script: model.selectedScript!), model: model, size: CGSize(width: 560, height: 860), name: "export", in: dir)
        if let script = model.selectedScript {
            model.goToScene(script.scenes[1], in: script)
            await snap(List { SceneOutline(script: script) }, model: model, size: CGSize(width: 260, height: 200), name: "scenes", in: dir)
            // A play in acts: scenes nest under each act.
            let text = "PROLOGUE\n\nMOM: Once.\n\nACT ONE\n\nSCENE 1: The Kitchen\n\nKID: Mom?\nMOM: Yes?\n\nSCENE 2\n\nKID: Hi.\n\n"
                + "ACT TWO\n\nSCENE 1\n\nKID: Again?\nMOM: Again.\n\nSCENE 2\n\nMOM: Bye.\n\nEPILOGUE\n\nKID: The end."
            let parsed = ScriptParser().parse(text)
            let play = await model.createScript(from: parsed, title: "Acts", author: "", source: text)
            if let second = play.acts.first(where: \.isAct)?.scenes.last { model.goToScene(second, in: play) }
            await snap(List { SceneOutline(script: model.store.script(play.id)!) }, model: model, size: CGSize(width: 260, height: 420), name: "acts", in: dir)
            model.selectedScriptID = script.id
        }
        await snap(PrepareAudioView(script: model.selectedScript!), model: model, size: CGSize(width: 520, height: 560), name: "audio", in: dir)
        await snap(CastInspector(script: model.selectedScript!), model: model, size: CGSize(width: 320, height: 700), name: "cast", in: dir)
        if let script = model.selectedScript, let line = script.blocks.filter({ $0.kind == .dialogue }).dropFirst(2).first {
            await snap(RecordLinesView(session: RecordingSession(scriptID: script.id, startBlockID: line.id)), model: model,
                       size: CGSize(width: 600, height: 420), name: "record", in: dir)
            model.findQuery = "box"
            await snap(ScriptSearch(script: script, close: {}), model: model,
                       size: CGSize(width: 440, height: 300), name: "search", in: dir)
        }
        await snap(Form { SavedAudioSection() }.formStyle(.grouped), model: model, size: CGSize(width: 560, height: 420), name: "saved-audio", in: dir)
    }

    /// Awkward scripts and sizes: empty, a single line, no scenes, a huge cast with long names,
    /// a very long speech, and a narrow window.
    private static func stress(model: AppModel, dir: URL) async {
        func make(_ text: String, _ title: String) async -> Script? {
            let result = ScriptParser().parse(text)
            await model.createScript(from: result, title: title, author: "", source: text)
            return model.selectedScript
        }
        _ = await make("HELLO\nHi.", "One Line")
        await snap(RootView(), model: model, size: CGSize(width: 1200, height: 800), name: "stress-one-line", in: dir)

        var big = ""
        let names = ["ALEXANDRA-JOSEPHINE VAN DER BERG", "SIR BARTHOLOMEW PENNYWORTH III", "THE GHOST OF CHRISTMAS YET TO COME", "O'MALLEY", "MRS. DUBOIS", "KID #2"]
            + (1...30).map { "EXTRA \($0)" }
        for (i, n) in names.enumerated() { big += "\(n)\n" + (i == 0 ? String(repeating: "This speech goes on and on without ever seeming to end, as speeches in plays sometimes do. ", count: 25) : "Line number \(i).") + "\n\n" }
        if let script = await make(big, "A Very Long Title For A Play That Nobody Could Possibly Remember In Full") {
            model.update { $0.myCharacterIDs = Set(script.characters.prefix(2).map(\.id)) }
            await snap(RootView(), model: model, size: CGSize(width: 1200, height: 800), name: "stress-big-cast", in: dir)
            await snap(RootView(), model: model, size: CGSize(width: 820, height: 560), name: "stress-narrow", in: dir)
            await snap(CastInspector(script: model.selectedScript!), model: model, size: CGSize(width: 320, height: 900), name: "stress-cast-panel", in: dir)
            await snap(PrepareAudioView(script: model.selectedScript!), model: model, size: CGSize(width: 520, height: 700), name: "stress-audio", in: dir)
        }
        let empty = Script(title: "Empty")
        model.store.add(empty)
        model.selectedScriptID = empty.id
        await snap(RootView(), model: model, size: CGSize(width: 1200, height: 800), name: "stress-empty", in: dir)
    }

    /// `then` runs once the view is up (to scroll it, say), with another pause before the picture.
    /// `theme`: drawn in that theme rather than the model's.
    private static func snap(_ view: some View, model: AppModel, size: CGSize, name: String, in dir: URL,
                             theme: AppTheme? = nil, then: (() -> Void)? = nil) async {
        // Sheets draw no background of their own (the window does), so give them one here.
        let hosting = NSHostingView(rootView: view.environment(model).themed(theme ?? model.theme).frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        hosting.frame = CGRect(origin: .zero, size: size)
        // Far off any display: the window exists (so views appear and lay out) but is never visible.
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = hosting
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1.2))
        if let then {
            then()
            try? await Task.sleep(for: .seconds(1.6))
        }
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }
}

/// Six roles of mixed gender and age, for casting checks.
private func sampleRoles() -> [Role] {
    [Role(name: "MOM", gender: .female, age: .adult), Role(name: "DAD", gender: .male, age: .adult),
     Role(name: "KID", gender: .unknown, age: .child), Role(name: "GRANDPA", gender: .male, age: .elder),
     Role(name: "TEEN", gender: .female, age: .teen), Role(name: "NARRATOR", gender: .unknown, age: .adult)]
}
