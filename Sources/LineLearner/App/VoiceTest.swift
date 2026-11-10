import AppKit
import AVFoundation
import Speech
import LineLearnerCore

/// `LineLearner --voicetest [model-substring]`: renders real lines with every OpenRouter speech
/// model through the app's own pipeline (catalog → request → format handling → cache → player),
/// then checks each clip: it opens, isn't silent, has a plausible length, plays, and — with
/// on-device speech recognition — actually says the words. Uses the saved OpenRouter key; costs
/// a few cents. Prints a report and exits.
enum VoiceTest {
    static let line = "I told you already, I'm not going back in there. Not tonight."
    /// Punctuation, a number, quotes, an em dash and a cut-off slash, and long enough to catch truncation.
    static let stressLine = "Wait — you said \"forty-two\" boxes? Forty-two! Mum's going to kill us, and the lorry's here at half past six, so either we move them now or we /"

    struct Result {
        var model: String
        var voice: String
        var ok = false
        var seconds = 0.0
        var bytes = 0
        var format = ""
        var duration = 0.0
        var peak: Float = 0
        var clippedRuns = 0
        var leveledGainDB: Float = 0
        var isStress = false
        var leadingSilence = 0.0
        var trailingSilence = 0.0
        var heard: Double?
        var transcript = ""
        var played: Double?
        var problem = ""
    }

    static func run(filter: String?) {
        Headless.run {
            let settings = AppSettings()
            let voices = VoiceService(settings: settings)
            guard !(APIKeys.get(.openRouter) ?? "").isEmpty else { print("No OpenRouter key saved."); exit(1) }
            let canTranscribe = SpeechTranscriber.isAvailable

            let models = (try? await OpenRouterSpeechCatalog.models()) ?? []
            var jobs: [(OpenRouterSpeechCatalog.Model, VoiceInfo, String)] = []
            for model in models where filter.map({ model.id.contains($0) }) ?? true {
                let list: [VoiceInfo]
                do { list = try await OpenRouterSpeechCatalog.voices(for: model.id) } catch { print("✘ \(model.id): voice list failed: \(error.localizedDescription)"); continue }
                let picked = model.id == OpenRouterSpeechCatalog.defaultModel || list.count <= 10
                    ? list : stride(from: 0, to: list.count, by: max(1, list.count / 8)).map { list[$0] } + [list[list.count - 1]]
                var seen = Set<String>()
                for (i, v) in picked.enumerated() where seen.insert(v.id).inserted {
                    jobs.append((model, v, line))
                    if i == 0 { jobs.append((model, v, stressLine)) }
                }
            }
            print("Testing \(jobs.count) clips across \(Set(jobs.map(\.0.id)).count) models…\n")

            let player = ClipPlayer()
            player.muted = true
            var results: [Result] = []
            await withTaskGroup(of: (Result, URL?).self) { group in
                var pending = jobs.makeIterator()
                func add() {
                    guard let (model, voice, text) = pending.next() else { return }
                    group.addTask { await render(model: model, voice: voice, text: text, voices: voices, transcribe: canTranscribe) }
                }
                for _ in 0..<5 { add() }
                for await (var result, url) in group {
                    // Play one clip per model through the real player (muted) and time it.
                    if let url, result.ok, !results.contains(where: { $0.model == result.model && $0.played != nil }) {
                        let start = Date()
                        try? await player.play([url], rate: 1)
                        result.played = Date().timeIntervalSince(start)
                        if let played = result.played, abs(played - result.duration) > 0.6 {
                            result.problem += String(format: " playback took %.1fs for %.1fs of audio;", played, result.duration)
                            result.ok = false
                        }
                    }
                    if let url { try? FileManager.default.removeItem(at: url) }
                    results.append(result)
                    print(summary(result))
                    add()
                }
            }

            print("\nBy model")
            for model in Set(results.map(\.model)).sorted() {
                let rs = results.filter { $0.model == model }
                let good = rs.filter(\.ok).count
                let heard = rs.compactMap(\.heard)
                let avg = heard.isEmpty ? "" : String(format: ", words heard %.0f%%", heard.reduce(0, +) / Double(heard.count) * 100)
                print("  \(good == rs.count ? "✔" : "✘") \(model): \(good)/\(rs.count) OK\(avg)")
            }
            let gains = results.filter { $0.duration > 0 }.map(\.leveledGainDB)
            if let lo = gains.min(), let hi = gains.max() {
                print(String(format: "\nLeveling: gains from %+.1f to %+.1f dB bring every voice to the same speech level.", lo, hi))
            }
            let failed = results.filter { !$0.ok }
            print(failed.isEmpty ? "\nAll \(results.count) clips OK." : "\n\(failed.count) of \(results.count) clips had problems.")
        }
    }

    private static func render(model: OpenRouterSpeechCatalog.Model, voice: VoiceInfo, text: String, voices: VoiceService, transcribe: Bool) async -> (Result, URL?) {
        var r = Result(model: model.id, voice: voice.id.isEmpty ? "Default" : voice.id)
        r.isStress = text == stressLine
        let spoken = SpeechText.forVoice(text)
        let request = SpeechRequest(
            text: spoken,
            voice: VoiceSelection(providerID: OpenAICompatibleSpeechProvider.openRouterID, voiceID: voice.id, displayName: voice.name, model: model.id),
            direction: nil, persona: nil)
        let start = Date()
        let url: URL
        do {
            url = try await voices.clip(for: request)
        } catch {
            r.seconds = Date().timeIntervalSince(start)
            r.problem = error.localizedDescription
            return (r, nil)
        }
        r.seconds = Date().timeIntervalSince(start)
        r.bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        do {
            let file = try AVAudioFile(forReading: url)
            let f = file.fileFormat
            r.format = "\(url.pathExtension) \(Int(f.sampleRate / 1000))kHz"
            r.duration = Double(file.length) / f.sampleRate
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
            r.peak = samples.reduce(0) { max($0, abs($1)) }
            r.leveledGainDB = 20 * log10(AudioEffects.levelingGain(for: buffer))
            // Clipping = runs of samples stuck at full scale, not a single peak touching it.
            var run = 0
            for x in samples { if abs(x) >= 0.998 { run += 1; if run >= 3 { r.clippedRuns += 1; run = 0 } } else { run = 0 } }
            let threshold = max(0.01, r.peak * 0.05)
            let first = samples.firstIndex { abs($0) > threshold } ?? samples.count
            let last = samples.lastIndex { abs($0) > threshold } ?? 0
            r.leadingSilence = Double(first) / f.sampleRate
            r.trailingSilence = Double(max(0, samples.count - last)) / f.sampleRate
        } catch {
            r.problem = "can't open audio: \(error.localizedDescription)"
            return (r, url)
        }

        // Speech runs ~12–20 characters a second; well outside that means clipped or padded audio.
        let rate = Double(spoken.count) / max(0.01, r.duration - r.leadingSilence - r.trailingSilence)
        var problems: [String] = []
        if r.peak < 0.02 { problems.append("silent") }
        if r.clippedRuns > 0 { problems.append("clipped in \(r.clippedRuns) places") }
        if rate > 30 { problems.append(String(format: "too short for the text (%.0f chars/s)", rate)) }
        if rate < 5 { problems.append(String(format: "too long for the text (%.0f chars/s)", rate)) }
        if r.leadingSilence > 1.2 { problems.append(String(format: "%.1fs silence before speech", r.leadingSilence)) }

        if transcribe {
            if let transcript = try? await Transcriber.transcribe(url) {
                r.transcript = transcript
                r.heard = wordRecall(expected: spoken, heard: transcript)
            }
            if let heard = r.heard, heard < 0.6 { problems.append(String(format: "only %.0f%% of words recognisable", heard * 100)) }
        }
        r.ok = problems.isEmpty
        r.problem = problems.joined(separator: "; ")
        return (r, url)
    }

    private static func summary(_ r: Result) -> String {
        let mark = r.ok ? "✔" : "✘"
        guard r.duration > 0 else { return "\(mark) \(r.model) · \(r.voice): \(r.problem)" }
        let heard = r.heard.map { String(format: " heard %.0f%%", $0 * 100) } ?? ""
        let played = r.played.map { String(format: " played %.1fs", $0) } ?? ""
        return String(format: "%@ %@ · %@: %.1fs %@, %dKB, peak %.2f, lead %.2fs%@%@, took %.1fs%@",
                      mark, r.model, r.voice, r.duration, r.format, r.bytes / 1024, r.peak, r.leadingSilence, heard, played, r.seconds,
                      (r.problem.isEmpty ? "" : " — \(r.problem)") + (r.transcript.isEmpty || (r.problem.isEmpty && !r.isStress) ? "" : " [heard: “\(r.transcript)”]"))
    }

    /// Share of the expected words that appear, in order, in what was recognised.
    static func wordRecall(expected: String, heard: String) -> Double {
        let spell = NumberFormatter()
        spell.numberStyle = .spellOut
        spell.locale = Locale(identifier: "en-US")
        func words(_ s: String) -> [String] {
            s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }
                .flatMap { w -> [String] in
                    let w = w.replacingOccurrences(of: "’", with: "'")
                    if let n = Int(w), let spelled = spell.string(from: NSNumber(value: n)) {
                        return spelled.split { $0 == " " || $0 == "-" }.map(String.init)
                    }
                    return [w == "mom's" ? "mum's" : w == "mom" ? "mum" : w]
                }
        }
        let a = words(expected), b = words(heard)
        guard !a.isEmpty else { return 1 }
        var dp = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 1...a.count { for j in stride(from: 1, through: b.count, by: 1) {
            dp[i][j] = a[i - 1] == b[j - 1] ? dp[i - 1][j - 1] + 1 : max(dp[i - 1][j], dp[i][j - 1])
        } }
        return Double(dp[a.count][b.count]) / Double(a.count)
    }
}

/// On-device transcription of an audio file (SpeechAnalyzer: no permission prompt needed for files).
nonisolated enum Transcriber {
    static func transcribe(_ url: URL) async throws -> String {
        let transcriber = SpeechTranscriber(locale: Locale(identifier: "en-US"), preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)
        async let text = transcriber.results.reduce("") { $0 + String($1.text.characters) }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await text
    }
}
