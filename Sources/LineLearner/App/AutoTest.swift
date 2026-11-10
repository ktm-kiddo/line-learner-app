import AppKit
import MediaPlayer
import LineLearnerCore

/// Drives the real app (real WindowGroup, toolbar, sidebar, inspector) through a scenario with a
/// throwaway library and an off-screen window. `LL_AUTOTEST=sample|import|typing|open|engine LineLearner`
enum AutoTest {
    static let scenario = ProcessInfo.processInfo.environment["LL_AUTOTEST"]
    static let libraryDirectory: URL? = ProcessInfo.processInfo.environment["LL_LIBRARY"].map { URL(fileURLWithPath: $0) }

    static func start(delegate: AppDelegate) {
        UserDefaults.standard.set(false, forKey: "NSApplicationCrashOnExceptions")
        NSApp.setActivationPolicy(.accessory)
        // "open": a script file arrives before the window exists, as when it's double-clicked
        // in Finder while the app is closed.
        let opened = FileManager.default.temporaryDirectory.appendingPathComponent("autotest-\(UUID().uuidString).linelearner")
        if scenario == "open" {
            var script = Script(title: "Opened From Finder", characters: [Role(name: "KID")])
            script.blocks = [Block(kind: .dialogue, characterID: script.characters[0].id, segments: [.spoken("Mom?")])]
            try? ScriptStore.encoder.encode(script).write(to: opened)
            delegate.application(NSApp, open: [opened])
        }
        Task {
            // Park every window far off-screen as soon as it exists.
            for _ in 0..<40 {
                for w in NSApp.windows { w.setFrameOrigin(NSPoint(x: -30_000, y: -30_000)) }
                if delegate.model != nil { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard let model = delegate.model else { print("autotest: no model"); exit(2) }
            try? await Task.sleep(for: .seconds(1))
            print("autotest: scripts in library: \(model.store.scripts.count)")
            if scenario == "open" {
                try? await Task.sleep(for: .seconds(0.5))
                let ok = model.store.scripts.contains { $0.title == "Opened From Finder" } && model.selectedScript?.title == "Opened From Finder"
                print(ok ? "autotest: file opened before launch finished: OK" : "autotest: file opened before launch: FAILED")
                try? FileManager.default.removeItem(at: opened)
                exit(0)
            }
            switch scenario {
            case "import":
                model.showImport = true
                try? await Task.sleep(for: .seconds(1.5))
                let result = ScriptParser().parse(SampleScript.fountain)
                await model.createScript(from: result, title: "Imported", author: "", source: SampleScript.fountain)
                model.showImport = false
            default:
                await model.loadSample()
            }
            print("autotest: action done")
            if scenario == "engine" { await engineCheck(model); exit(0) }
            if let script = model.selectedScript, script.scenes.count > 1 {
                // Scene clicks: cursor moves into the scene, the sidebar highlight follows, the heading flashes.
                for scene in script.scenes.reversed() {
                    model.goToScene(scene, in: script)
                    try? await Task.sleep(for: .seconds(0.4))
                    let cursor = model.engine.currentBlockID.flatMap { script.index(ofBlock: $0) }
                    let ok = cursor.map(scene.range.contains) == true && model.activeScene(in: script)?.id == scene.id && model.flashBlockID != nil
                    print("autotest: go to \(scene.title) → cursor at block \(cursor ?? -1), highlighted \(model.activeScene(in: script)?.title ?? "none"): \(ok ? "OK" : "FAILED")")
                }
            }
            if scenario == "typing" { await typingCheck(model); exit(0) }
            if let script = model.selectedScript, let role = script.characters.first {
                try? await Task.sleep(for: .seconds(0.8))
                await SnapshotRunner.exerciseLayout(model, playing: role, in: script, pause: .seconds(0.5))
                for w in NSApp.windows where w.frame.origin.x < -20_000 { w.setContentSize(NSSize(width: 1000, height: 700)) }
                print("autotest: interactions done")
            }
            for _ in 0..<40 {
                for w in NSApp.windows where w.frame.origin.x > -20_000 { w.setFrameOrigin(NSPoint(x: -30_000, y: -30_000)) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            print("autotest: survived")
            exit(0)
        }
    }

    /// A muted one-scene rehearsal: it must stay in the scene through a replan, finish at its end,
    /// and play the same scene again from the top when Play is pressed after the curtain call.
    private static func engineCheck(_ model: AppModel) async {
        guard let script = model.selectedScript, script.scenes.count > 1 else { print("autotest: no scenes"); return }
        let engine = model.engine
        engine.player.muted = true
        let saved = (model.settings.lineGap, model.settings.playbackRate, model.settings.pauseScale)
        model.settings.lineGap = 0.05
        model.settings.playbackRate = 2
        model.settings.pauseScale = 0
        defer { (model.settings.lineGap, model.settings.playbackRate, model.settings.pauseScale) = saved }
        let scene = script.scenes[0] // the first scene, so leaking into the next one would show
        func inScene() -> Bool { engine.currentBlockID.flatMap { script.index(ofBlock: $0) }.map(scene.range.contains) ?? false }
        engine.mode = .listen
        engine.start(scriptID: script.id, range: scene.range)
        var left = false
        var replanned = false
        for _ in 0..<1500 {
            try? await Task.sleep(for: .milliseconds(100))
            if engine.isActive && !inScene() { left = true }
            if !replanned, engine.isActive { engine.silenceMyLines.toggle(); replanned = true } // forces a replan mid-run
            if engine.phase == .finished { break }
        }
        print("autotest: one-scene run stayed in the scene through a replan: \(!left ? "OK" : "FAILED"); finished: \(engine.phase == .finished ? "OK" : "FAILED")")
        engine.togglePlayPause(for: script.id)
        try? await Task.sleep(for: .milliseconds(300))
        let firstStep = script.blocks[scene.range].first { $0.kind != .sceneHeading }?.id
        let restarted = engine.isActive && inScene() && (engine.currentBlockID == firstStep || engine.progress.done == 0)
        print("autotest: Play after the end restarts the scene: \(restarted ? "OK" : "FAILED (at \(engine.progress.done) of \(engine.progress.total))")")
        // The ⏯ key reaches the app macOS thinks is playing: check that's reported both ways.
        try? await Task.sleep(for: .milliseconds(100))
        let center = MPNowPlayingInfoCenter.default()
        let playingShown = center.playbackState == .playing && center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == script.title
        engine.pause()
        try? await Task.sleep(for: .milliseconds(100))
        print("autotest: media keys see playing, then paused: \(playingShown && center.playbackState == .paused ? "OK" : "FAILED (state \(center.playbackState.rawValue))")")
        engine.stop()
        model.store.duplicate(script.id)
        let copy = model.store.scripts.first { $0.title == script.title + " copy" }
        let shared = Set(copy?.blocks.map(\.id) ?? []).intersection(script.blocks.map(\.id))
        print("autotest: duplicate has its own line IDs: \(shared.isEmpty && copy != nil ? "OK" : "FAILED")")
        // ⌘F must reach Find Line…, not an inert built-in Find item listed before it.
        func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
        let commandF = items(NSApp.mainMenu).filter { $0.keyEquivalent == "f" && $0.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command }
        print("autotest: ⌘F menu items: \(commandF.map(\.title)) \(commandF.map(\.title) == ["Find Line…"] ? "OK" : "CHECK")")
        model.showFind = false
        // The library started empty: script commands must work for the first script, unopened menus and all.
        _ = NSApp.mainMenu?.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: 0, context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)!)
        try? await Task.sleep(for: .milliseconds(200))
        print("autotest: ⌘F opens Find for the first script: \(model.showFind ? "OK" : "FAILED")")
        model.showFind = false
    }

    /// Types into a character's casting notes with real key events, checking that the rehearsal
    /// shortcuts (Space, H, arrows) don't swallow them.
    private static func typingCheck(_ model: AppModel) async {
        model.showInspector = true
        try? await Task.sleep(for: .seconds(1.5))
        guard let window = NSApp.windows.first(where: { $0.contentView.map { !editableFields(in: $0).isEmpty } ?? false }),
              let field = editableFields(in: window.contentView!).first(where: { $0.placeholderString?.hasPrefix("Casting note") == true })
                ?? editableFields(in: window.contentView!).first else { print("autotest: no text field found"); exit(3) }
        print("autotest: typing into \(field.placeholderString ?? "a field") in \(type(of: window))")
        field.stringValue = ""
        window.makeFirstResponder(field)
        try? await Task.sleep(for: .seconds(0.3))
        await press([("a", 0), (" ", 49), ("h", 4), ("b", 11)], into: window, pause: .milliseconds(80))
        try? await Task.sleep(for: .seconds(0.3))
        let typed = (window.firstResponder as? NSTextView)?.string ?? field.stringValue
        print("autotest: typed “\(typed)”, playback started: \(model.engine.isActive)")
        print(typed == "a hb" && !model.engine.isActive ? "autotest: typing OK" : "autotest: typing FAILED")

        // Esc leaves the field; then Space is play/pause again.
        await press([("\u{1B}", 53), (" ", 49)], into: window, pause: .milliseconds(300))
        try? await Task.sleep(for: .seconds(0.5))
        print(model.engine.isActive ? "autotest: space plays OK" : "autotest: space after typing FAILED (responder \(String(describing: window.firstResponder)))")
        model.engine.stop()
    }

    /// Real key presses (down and up) for each character, with its key code.
    private static func press(_ keys: [(characters: String, keyCode: UInt16)], into window: NSWindow, pause: Duration) async {
        for key in keys {
            for phase in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: phase, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: key.characters,
                                            charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.keyCode) {
                    window.sendEvent(e)
                }
            }
            try? await Task.sleep(for: pause)
        }
    }

    private static func editableFields(in view: NSView) -> [NSTextField] {
        var found: [NSTextField] = []
        if let f = view as? NSTextField, f.isEditable { found.append(f) }
        for sub in view.subviews { found += editableFields(in: sub) }
        return found
    }
}
