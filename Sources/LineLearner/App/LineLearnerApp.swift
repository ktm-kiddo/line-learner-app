import AppKit
import SwiftUI
import LineLearnerCore

@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        /// The argument after `flag`, when there is one.
        func value(after flag: String, _ offset: Int = 1) -> String? {
            args.firstIndex(of: flag).flatMap { i in i + offset < args.count ? args[i + offset] : nil }
        }
        if let dir = value(after: "--snapshot") {
            SnapshotRunner.run(outputDirectory: URL(fileURLWithPath: dir))
        } else if args.contains("--layoutcheck") {
            SnapshotRunner.layoutCheck(variant: value(after: "--layoutcheck") ?? "root")
        } else if args.contains("--voicetest") {
            VoiceTest.run(filter: value(after: "--voicetest"))
        } else if args.contains("--audiostatus") {
            Diagnostics.audioStatus()
        } else if let url = value(after: "--downloadtest").flatMap(URL.init(string:)), let file = value(after: "--downloadtest", 2) {
            Diagnostics.downloadTest(url, to: URL(fileURLWithPath: file))
        } else if let file = value(after: "--packagetest") {
            Diagnostics.packageTest(to: URL(fileURLWithPath: file))
        } else if args.contains("--breezetest") {
            BreezeTest.run()
        } else if let folder = value(after: "--kokorobench") {
            KokoroTest.bench(model: URL(fileURLWithPath: folder, isDirectory: true))
        } else if args.contains("--kokorotest") {
            KokoroTest.run()
        } else if args.contains("--performtest") {
            PerformTest.run()
        } else if args.contains("--selftest") {
            SnapshotRunner.selfTest()
        } else {
            LineLearnerApp.main()
        }
    }
}

struct LineLearnerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel(storeDirectory: AutoTest.libraryDirectory)

    var body: some Scene {
        WindowGroup("Greenroom") {
            RootView()
                .environment(model)
                .themed(model.theme)
                // Height only: the width floor comes from the content itself (sidebar + script page +
                // Cast panel). A fixed `minWidth` here would override it, letting the window open
                // narrower than its content, which SwiftUI then clips on both sides.
                .frame(minHeight: 620)
                .onAppear { appDelegate.model = model }
                .onChange(of: model.settings.appearance, initial: true) { _, appearance in appearance.apply() }
                // The first launch comes with a scene to try, and the tutorial.
                .task {
                    guard AutoTest.scenario == nil else { return }
                    await model.preferExpressiveSiriVoices() // before the sample scene is cast
                    await model.welcomeIfFresh()
                }
                .sheet(isPresented: $model.showTutorial) { TutorialView().environment(model).themed(model.theme) }
        }
        .windowToolbarStyle(.unified)
        // Opens with room for the sidebar, the page and the Cast panel side by side; it can't be
        // shrunk below what's showing (hide the sidebar or Cast panel to make it narrower).
        .defaultSize(width: 1320, height: 860)
        .windowResizability(.contentMinSize)
        .commands { LineLearnerCommands(model: model) }

        Settings {
            SettingsView().environment(model).themed(model.theme)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set when the window appears. Files opened before then (double-clicking a script while the
    /// app is closed) wait here instead of being lost.
    var model: AppModel? { didSet { if model != nil { openPending() } } }
    private var pending: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if AutoTest.scenario != nil {
            AutoTest.start(delegate: self)
            return
        }
        // When launched from `swift run` (no bundle), still behave like a regular app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.store.saveAllNow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Finder "Open With…" / double-clicked files — all of them, however many.
    func application(_ application: NSApplication, open urls: [URL]) {
        pending += urls
        if model != nil { openPending() }
    }

    private func openPending() {
        guard let model else { return }
        let urls = pending
        pending = []
        var others: [URL] = []
        for url in urls {
            switch SharedFile.kind(of: url) {
            case .script:
                do { model.selectedScriptID = try model.store.importShared(from: url).id }
                catch { model.alert = "“\(url.lastPathComponent)” couldn't be opened: \(error.localizedDescription)" }
            case .package:
                Task {
                    do { try await model.importPackage(url) } catch { model.alert = error.localizedDescription }
                }
            case nil:
                others.append(url)
            }
        }
        // Script documents (PDF, Word…) go through the import sheet, one at a time.
        if let first = others.first { model.requestImport(first) }
    }
}

/// Commands that need a script stay enabled and do nothing without one. SwiftUI refreshes a menu's
/// enabled items only when that menu is opened, so a greyed-out item stayed greyed out after the
/// first script arrived, and its shortcut (⌘F, ⌘⇧E…) did nothing until the menu was opened.
struct LineLearnerCommands: Commands {
    let model: AppModel
    private var hasScript: Bool { model.selectedScript != nil }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Script…") { model.showImport = true }
                .keyboardShortcut("n")
            Button("Import File…") {
                if let url = model.openFilePanel() { model.requestImport(url) }
            }
            .keyboardShortcut("o")
            Button("Add Sample Scene") { Task { await model.loadSample() } }
        }
        CommandGroup(replacing: .help) {
            Button("Greenroom Tutorial") { model.showTutorial = true }
            Divider()
            // The published pages App Store Connect links to (the App Store asks for the privacy
            // policy to be reachable from inside the app too).
            Button("Greenroom Support") { NSWorkspace.shared.open(URL(string: "https://ktm-kiddo.github.io/greenroom/")!) }
            Button("Privacy Policy") { NSWorkspace.shared.open(URL(string: "https://ktm-kiddo.github.io/greenroom/privacy.html")!) }
        }
        CommandGroup(after: .importExport) {
            Button("Prepare All Audio…") { if hasScript { model.showPrepareAudio = true } }
            Button("Create Audio Track…") { if hasScript { model.showExport = true } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Find Line…") { if hasScript { model.showFind = true } }
                .keyboardShortcut("f")
        }
        CommandMenu("Rehearse") {
            Button("Play / Pause") { if let id = model.selectedScriptID { model.engine.togglePlayPause(for: id) } }
                .keyboardShortcut("p")
            Button("Listen Mode") { model.engine.mode = .listen }
                .keyboardShortcut("1")
            Button("Perform Mode") { model.engine.mode = .perform }
                .keyboardShortcut("2")
            Divider()
            // ⌥⌘, not ⌘: ⌘↑/⌘↓ jump to the start/end of text in every text field.
            Button("Next Line") { if let id = model.selectedScriptID { model.engine.next(in: id) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Line") { if let id = model.selectedScriptID { model.engine.previous(in: id) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Skip to My Next Line") { if let id = model.selectedScriptID { model.engine.skipToMyNextLine(in: id) } }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(model.selectedScript?.myCharacterIDs.isEmpty != false)
            Button("Next Bookmark") { model.goToBookmark(after: true) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option, .shift])
                .disabled(model.selectedScript?.orderedBookmarks.isEmpty != false)
            Button("Previous Bookmark") { model.goToBookmark(after: false) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option, .shift])
                .disabled(model.selectedScript?.orderedBookmarks.isEmpty != false)
            Button("Bookmark Current Line…") { model.bookmarkCurrentLine() }
                .keyboardShortcut("d")
                .disabled(model.engine.currentBlockID == nil || model.engine.scriptID != model.selectedScriptID)
            // While a line is open for editing, ⌘Return saves it and starts the next one instead
            // (key equivalents reach the menu even from inside the editor's text field).
            Button(model.editingBlockID == nil ? "I'm Done With My Line" : "Save and Add Next Line") {
                if model.editingBlockID == nil { model.engine.finishLine() } else { model.nextLineRequests += 1 }
            }
            .keyboardShortcut(.return, modifiers: .command)
            Button("Prompt Me (Line!)") { model.engine.requestHint() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Toggle("Cue Drill", isOn: Binding(get: { model.engine.cueDrill }, set: { model.engine.cueDrill = $0 }))
                .keyboardShortcut("k")
            Button("Record Lines…") {
                if let id = model.selectedScriptID {
                    model.recordingSession = RecordingSession(scriptID: id, startBlockID: model.engine.scriptID == id ? model.engine.currentBlockID : nil,
                                                              speakerID: model.selectedScript?.myCharacterIDs.first)
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Stop") { model.engine.stop() }
                .keyboardShortcut(".")
        }
        CommandGroup(after: .sidebar) {
            Button(model.showInspector ? "Hide Cast" : "Show Cast") { model.showInspector.toggle() }
                .keyboardShortcut("i")
            Button("Bigger Text") { model.settings.textScale = min(1.5, model.settings.textScale + 0.1) }
                .keyboardShortcut("=") // ⌘= works without Shift (⌘+ needs it on most keyboards)
            Button("Smaller Text") { model.settings.textScale = max(0.75, model.settings.textScale - 0.1) }
                .keyboardShortcut("-")
        }
    }
}
