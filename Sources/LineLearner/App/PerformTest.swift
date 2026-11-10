import AVFoundation
import Foundation
import LineLearnerCore

/// `--performtest`: Perform mode end to end, with nobody in the room. A short scene runs through
/// the real engine with the cast muted, and the actor's lines are synthesised speech fed to the
/// listener in real time in place of the microphone: said cleanly, with thinking pauses, with a
/// wrong word, run together, and plain wrong. Nothing is played aloud or recorded.
enum PerformTest {
    private struct Line {
        var cue: String
        var line: String
        /// What the actor says, one entry per go at the line. `[[slnc 3000]]` is a three-second pause.
        var takes: [String]
        var id = UUID()
    }

    /// What happened to one of the actor's lines.
    private struct Outcome {
        var turns = 0
        var hints: [String] = []
        /// The line ended while the actor was still speaking.
        var cutOff = false
        /// Seconds from the actor's last word to the line ending.
        var lag = 0.0
    }

    static func run() {
        Headless.run {
            let checks = Checklist()
            let check = checks.check
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("linelearner-performtest-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let model = AppModel(storeDirectory: directory.appendingPathComponent("library"))

            let lines = [
                Line(cue: "Are you coming?", line: "Just a second, sweetie. Let me finish this email.",
                     takes: ["Just a second, sweetie. Let me finish this email."]),
                Line(cue: "You said that an hour ago.", line: "I was at the library until half past three.",
                     takes: ["I was at the library [[slnc 3000]] until half past three."]),
                Line(cue: "And then?", line: "Close the door.", takes: ["Close the floor."]),
                Line(cue: "Why?", line: "They're late.", takes: ["They are late. We are leaving without them."]),
                Line(cue: "", line: "We're leaving without them.", takes: []),
                Line(cue: "Fine.", line: "I counted forty-two of them before the lights went out.",
                     takes: ["I counted forty-two of them [[slnc 6500]] before the lights went out."]),
                Line(cue: "And?", line: "Nobody move until I say so.",
                     takes: ["I really have no idea what comes after that.", "Nobody move until I say so."]),
            ]
            let anna = Role(name: "ANNA"), ben = Role(name: "BEN")
            var blocks: [Block] = []
            for line in lines {
                if !line.cue.isEmpty { blocks.append(Block(kind: .dialogue, text: line.cue, characterID: anna.id)) }
                blocks.append(Block(id: line.id, kind: .dialogue, characterID: ben.id, segments: [.spoken(line.line)]))
            }
            var script = Script(title: "Perform test", characters: [anna, ben], blocks: blocks)
            script.myCharacterIDs = [ben.id]
            model.store.add(script)

            print("Synthesising the actor's lines")
            var takes: [UUID: [URL]] = [:]
            for line in lines {
                for (index, text) in line.takes.enumerated() {
                    let file = directory.appendingPathComponent("\(line.id)-\(index).aiff")
                    let say = Process()
                    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                    say.arguments = ["-v", "Samantha", "-o", file.path, text]
                    try? say.run()
                    say.waitUntilExit()
                    takes[line.id, default: []].append(file)
                }
            }
            check(takes.values.flatMap { $0 }.allSatisfy { ClipPlayer.duration(of: $0) > 0.5 }, "\(takes.values.joined().count) takes synthesised")

            let settings = model.settings
            let saved = (settings.playChime, settings.lineGap, settings.playbackRate, settings.strictMode, settings.teachAfterMistake,
                         settings.sayAgainAfterReplay, settings.silenceTimeout, settings.autoHintDelay, settings.recognitionLocale)
            settings.playChime = false
            settings.lineGap = 0.05
            settings.playbackRate = 1.5
            settings.strictMode = false
            settings.teachAfterMistake = true
            settings.sayAgainAfterReplay = true
            settings.silenceTimeout = 1.3
            settings.autoHintDelay = 5
            settings.recognitionLocale = "en-US"
            let engine = model.engine
            engine.player.muted = true
            engine.listener.usesMicrophone = false
            engine.mode = .perform

            print("Running the scene")
            engine.start(scriptID: script.id)
            var outcomes: [UUID: Outcome] = [:]
            var speaking: AVAudioFile?
            var spokeUntil = Date()
            var turn: UUID?
            var lastHint: String?
            let began = Date()
            var tick = Date()
            while engine.phase != .finished, Date().timeIntervalSince(began) < 240 {
                tick += 0.1
                try? await Task.sleep(for: .seconds(max(0.005, tick.timeIntervalSinceNow)))
                let listening = engine.phase == .listening ? engine.currentBlockID : nil
                if listening != turn {
                    if let turn {
                        outcomes[turn]?.lag = Date().timeIntervalSince(spokeUntil)
                        // Still speaking when the line ended: fine if this take runs on into the next line.
                        if speaking != nil, listening == nil || !(takes[listening!] ?? []).isEmpty {
                            outcomes[turn]?.cutOff = true
                            speaking = nil
                        }
                    }
                    turn = listening
                    if let listening {
                        outcomes[listening, default: Outcome()].turns += 1
                        if let take = takes[listening]?.first {
                            takes[listening]?.removeFirst()
                            speaking = try? AVAudioFile(forReading: take)
                        }
                    }
                }
                if let hint = engine.hint, hint != lastHint, let turn = turn ?? engine.currentBlockID { outcomes[turn, default: Outcome()].hints.append(hint) }
                lastHint = engine.hint
                guard listening != nil else { continue }

                // A tenth of a second of the take, or of silence once it's over.
                let format = speaking?.processingFormat ?? AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
                let frames = AVAudioFrameCount(format.sampleRate / 10)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { continue }
                if let file = speaking {
                    try? file.read(into: buffer, frameCount: frames)
                    spokeUntil = Date()
                    if file.framePosition >= file.length { speaking = nil }
                }
                if buffer.frameLength == 0 { buffer.frameLength = frames }
                engine.listener.feed(buffer)
            }
            check(engine.phase == .finished, String(format: "the scene ran to the end (%.0fs)", Date().timeIntervalSince(began)))
            engine.stop()
            (settings.playChime, settings.lineGap, settings.playbackRate, settings.strictMode, settings.teachAfterMistake,
             settings.sayAgainAfterReplay, settings.silenceTimeout, settings.autoHintDelay, settings.recognitionLocale) = saved
            check(engine.listener.recognitionAvailable, "speech recognition was available")

            @MainActor func report(_ index: Int, _ label: String, _ ok: (LineMatcher.Result, Outcome) -> Bool) {
                let line = lines[index]
                guard let result = engine.results[line.id], let outcome = outcomes[line.id] else {
                    check(false, "\(label): “\(line.line)” was never judged")
                    return
                }
                let words = result.words.map { word -> String in
                    switch word.status {
                    case .matched: word.display
                    case .close(let heard): "\(word.display)(~\(heard))"
                    case .unclear: "\(word.display)(?)"
                    case .substituted(let heard): "\(word.display)(✘\(heard))"
                    case .missed, .pending: "\(word.display)(✘)"
                    }
                }.joined(separator: " ")
                check(ok(result, outcome), String(format: "%@: %d wrong, %d turn(s), ended %.1fs after the last word%@%@\n      %@", label, result.mistakes, outcome.turns,
                                                  outcome.lag, outcome.cutOff ? ", CUT OFF" : "", outcome.hints.isEmpty ? "" : ", shown: \(outcome.hints)", words))
            }
            report(0, "said cleanly") { $0.mistakes == 0 && $1.turns == 1 && !$1.cutOff && $1.hints.isEmpty && $1.lag < 1.5 }
            report(1, "3 s thinking pause mid-line") { $0.mistakes == 0 && $1.turns == 1 && !$1.cutOff && $1.hints.isEmpty }
            report(2, "one wrong word in a three-word line") { $0.mistakes == 1 && $1.turns == 1 && $1.hints.isEmpty }
            report(3, "run-on, first line") { $0.mistakes == 0 && $1.turns == 1 && !$1.cutOff }
            report(4, "run-on, second line") { $0.mistakes == 0 && $1.turns == 1 }
            report(5, "6.5 s pause: prompted, not ended") { $0.mistakes <= 1 && $1.turns == 1 && !$1.cutOff && $1.hints.count == 1 }
            report(6, "wrong line: replayed, then said right") { $0.mistakes == 0 && $1.turns == 2 && $1.hints.contains("Now you say it") }
            checks.finish()
        }
    }
}
