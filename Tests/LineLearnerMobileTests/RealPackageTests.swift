import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

/// `LL_PACK=<a .linelearnerpack shared from the Mac> ./scripts/test.sh --filter RealPackage`:
/// imports a real package the way the phone does, checks every line finds its audio, then plays
/// the opening of the script, muted.
@Suite("Real package", .enabled(if: ProcessInfo.processInfo.environment["LL_PACK"] != nil)) @MainActor
struct RealPackageTests {
    @Test func importsAndPlays() async throws {
        let pack = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LL_PACK"]))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ll-real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PhoneModel(root: root.appendingPathComponent("lib"), defaults: UserDefaults(suiteName: UUID().uuidString)!)

        let start = Date()
        let result = try await model.library.importFile(pack)
        print("imported “\(result.script.title)”: \(result.audioFiles) audio files in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
        #expect(!result.needsNewerPackage)

        // Every character line, read as in Listen mode, has the Mac's audio.
        let script = result.script
        var options = RehearsalOptions()
        options.readStageDirections = true
        options.readSceneHeadings = true
        var lines = 0, fromMac = 0, narration = 0, narrationFromMac = 0
        for step in RehearsalPlanner.steps(for: script, options: options) {
            guard case .speak(let who, let text, let direction) = step.action else { continue }
            let parts = model.voices.parts(for: who, text: text, direction: direction, in: script)
            guard !parts.isEmpty else { continue }
            let mac = parts.allSatisfy { if case .file = $0.source { true } else { false } }
            if case .narrator = who {
                narration += 1
                if mac { narrationFromMac += 1 }
            } else {
                lines += 1
                if mac { fromMac += 1 }
            }
        }
        print("character lines with the Mac's audio: \(fromMac) of \(lines); narration: \(narrationFromMac) of \(narration)")
        #expect(fromMac == lines)

        // This phone's voice reads a line that came without audio.
        let voice = model.voices.parts(for: .narrator, text: "The lights come up on a garden.", direction: nil, in: script)
        let spoken = try await model.voices.file(for: try #require(voice.first))
        #expect(ClipPlayer.duration(of: spoken) > 0.5)

        // Play the first scene's dialogue, muted: clips load, play to the end, and the cursor moves on.
        model.path = [script.id]
        model.settings.readStageDirections = false
        model.engine.player.muted = true
        let first = try #require(script.blocks.first { $0.kind == .dialogue })
        model.engine.start(scriptID: script.id, from: first.id)
        let deadline = Date().addingTimeInterval(20)
        while model.engine.progress.done < 3, Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        print("after \(String(format: "%.1f", Date().timeIntervalSince(deadline) + 20))s: step \(model.engine.progress.done) of \(model.engine.progress.total), phase \(model.engine.phase)")
        #expect(model.engine.progress.done >= 3)
        #expect(model.engine.errorMessage == nil)
        model.engine.shutDown()
    }
}
