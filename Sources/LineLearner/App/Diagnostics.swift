import AppKit
import Foundation
import LineLearnerCore

/// Runs a diagnostic mode as an app with no windows, menu bar or Dock icon: `work`, then quit.
enum Headless {
    static func run(_ work: @escaping @MainActor () async -> Void) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            await work()
            exit(0)
        }
        app.run()
    }
}

/// Pass/fail checks for the diagnostic modes, printed as they run.
final class Checklist {
    private(set) var failures = 0

    func check(_ ok: Bool, _ label: String) {
        print(ok ? "  ✔ \(label)" : "  ✘ \(label)")
        if !ok { failures += 1 }
    }

    /// Prints the tally and exits: 0 when everything passed.
    func finish() -> Never {
        print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}

/// The smaller command-line modes (the rest have files of their own).
enum Diagnostics {
    /// `--audiostatus`, read-only: how much of each script's audio is saved (old-format clips are adopted).
    static func audioStatus() {
        let model = AppModel(storeDirectory: AutoTest.libraryDirectory)
        for script in model.store.scripts {
            let s = model.preparer.summary(for: script, settings: model.settings)
            print("\(script.title): \(s.cached) of \(s.total) clips ready")
            let plain = model.voices.allRequests(for: script, readDirections: model.settings.readStageDirections, readHeadings: model.settings.readSceneHeadings)
            print("  without cue drills: \(plain.filter { model.voices.cachedURL(for: $0) != nil }.count) of \(plain.count)")
        }
        exit(0)
    }

    /// `--downloadtest <url> <file>`: one download with retries and resume, then its size.
    static func downloadTest(_ url: URL, to file: URL) {
        Headless.run {
            do {
                try await LocalModels.testDownload(url, to: file) { done, total in if done % 10_000_000 < 70_000 { print("  \(done) of \(total)") } }
                print("downloaded \((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1) bytes")
            } catch {
                print("failed: \(error.localizedDescription)"); exit(1)
            }
        }
    }

    /// `LL_LIBRARY=<copy of a library> --packagetest <file>`: shares the biggest script with its
    /// saved audio, printing progress as it goes. Only reads the audio cache.
    static func packageTest(to destination: URL) {
        Headless.run {
            let model = AppModel(storeDirectory: AutoTest.libraryDirectory)
            guard let script = model.store.scripts.max(by: { $0.blocks.count < $1.blocks.count }) else { print("no scripts"); exit(1) }
            let start = Date()
            var last = -1.0
            do {
                let count = try await ScriptPackage.export(script, requests: model.audioRequests(for: script), voices: model.voices,
                                                         cueWords: RehearsalDefaults.cueWords, to: destination) { p in
                    let t = Date().timeIntervalSince(start)
                    guard t - last >= 1 else { return }
                    last = t
                    print(String(format: "%5.1fs  %@  %d of %d MB", t, "\(p.stage)", p.done / 1_000_000, p.total / 1_000_000))
                }
                print(String(format: "done in %.1fs: %d lines, %d MB", Date().timeIntervalSince(start), count,
                             ((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) / 1_000_000))
            } catch {
                print("failed: \(error.localizedDescription)"); exit(1)
            }
        }
    }
}
