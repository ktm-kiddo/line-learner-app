import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var importURL: URL?

    private func openRequestedImport() {
        guard let url = model.importRequest else { return }
        model.importRequest = nil
        importURL = url
        model.showImport = true
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            if let script = model.selectedScript {
                // A fresh workspace per script: scroll position, cast panel state and focus never
                // carry over from the previous one.
                ScriptWorkspace(script: script).id(script.id)
            } else {
                WelcomeView().frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // On the whole window, so it shows with the sidebar hidden too.
        .bookmarkNaming()
        .sheet(isPresented: $model.showImport, onDismiss: { importURL = nil }) {
            // Opening another file while the sheet is up starts over with that file.
            ImportView(initialURL: importURL).id(importURL)
        }
        .sheet(isPresented: $model.showExport) {
            if let script = model.selectedScript { ExportView(script: script) }
        }
        .sheet(isPresented: $model.sendingWithAudio.isPresent()) {
            if let script = model.store.scripts.first(where: { $0.id == model.sendingWithAudio }) { SendWithAudioView(script: script) }
        }
        .sheet(isPresented: $model.showPrepareAudio) {
            if let script = model.selectedScript { PrepareAudioView(script: script) }
        }
        .alert("Greenroom", isPresented: $model.alert.isPresent()) {
            Button("OK") { model.alert = nil }
        } message: {
            Text(model.alert ?? "")
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            importURL = url
            model.showImport = true
            return true
        }
        .onChange(of: model.importRequest) { openRequestedImport() }
        .onAppear {
            openRequestedImport()
            if let problem = model.store.loadError { model.alert = problem }
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: UUID?
    @State private var deleting: Script?
    @State private var renameText = ""

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedScriptID) {
            Section("Scripts") {
                ForEach(model.store.scripts) { script in
                    ScriptRow(script: script)
                        .tag(script.id)
                        .contextMenu {
                            Button("Rename…") { renameText = script.title; renaming = script.id }
                            Button("Duplicate") { model.store.duplicate(script.id) }
                            Button("Prepare All Audio…") { model.selectedScriptID = script.id; model.showPrepareAudio = true }
                            SendScriptLink(script: script)
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = script }
                        }
                }
            }
            if let script = model.selectedScript {
                BookmarkOutline(script: script)
                if script.scenes.count > 1 { SceneOutline(script: script) }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button { model.showImport = true } label: {
                Label("New Script", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(12)
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: $deleting.isPresent()) {
            Button("Move to Trash", role: .destructive) {
                if let script = deleting { model.deleteScript(script.id) }
                deleting = nil
            }
        } message: {
            Text("The script moves to the Trash, so you can still get it back from there. Its saved audio stays on this Mac until you clear it in Settings.")
        }
        .alert("Rename Script", isPresented: $renaming.isPresent()) {
            TextField("Title", text: $renameText)
            Button("Rename") {
                let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let id = renaming, !title.isEmpty { model.store.update(id) { $0.title = title } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}

private struct ScriptRow: View {
    @Environment(AppModel.self) private var model
    let script: Script
    var body: some View {
        let rehearsed = model.practice[script.id]
        HStack(spacing: 10) {
            Poster(script: script)
            VStack(alignment: .leading, spacing: 2) {
                Text(script.title).font(.headline).lineLimit(1)
                if !script.author.isEmpty {
                    Text(script.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                let mine = script.characters.filter { script.myCharacterIDs.contains($0.id) }.map(\.displayName)
                let time = PracticeLog.label(rehearsed)
                if !mine.isEmpty || time != nil {
                    HStack(spacing: 6) {
                        if !mine.isEmpty {
                            Text("as " + mine.joined(separator: " & ")).lineLimit(1)
                        }
                        if let time {
                            Label(time, systemImage: "clock")
                                .labelStyle(CompactLabel())
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                                .fixedSize()
                                .help("Time spent rehearsing this script on this Mac")
                                .accessibilityLabel(PracticeLog.spokenLabel(rehearsed) ?? "")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// An icon and its text, close together.
private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// A tiny rehearsal binder: a white script with a spine and ring holes in the colour of your
/// part (or the lead's, before you've chosen one), and the title's first letter.
private struct Poster: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    let script: Script
    var body: some View {
        let role = script.characters.first { script.myCharacterIDs.contains($0.id) }
            ?? script.characters.min { $0.colorIndex < $1.colorIndex }
        let color = role.map { Theme.color(for: $0) } ?? Theme.narrator
        let paper = theme.paper ?? (colorScheme == .dark ? Color(white: 0.22) : .white)
        let page = UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3,
                                          bottomTrailingRadius: 6, topTrailingRadius: 6, style: .continuous)
        HStack(spacing: 0) {
            // The spine, punched with three ring holes.
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    Circle().fill(paper).frame(width: 2.5, height: 2.5)
                }
            }
            .padding(.vertical, 8)
            .frame(width: 7)
            .frame(maxHeight: .infinity)
            .background(color)
            Text(String(script.title.prefix(1)).uppercased())
                .font(.system(size: 17, weight: .bold, design: .serif))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(paper)
        .clipShape(page)
        .overlay(page.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
        .frame(width: 34, height: 42)
        .accessibilityHidden(true)
    }
}

/// The sidebar's list of the places you bookmarked, above the scenes and jumped to the same way.
/// Right-click a line (or its ••• menu) to add one.
struct BookmarkOutline: View {
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        let marks = script.orderedBookmarks
        if !marks.isEmpty {
            Section("Bookmarks") {
                let here = model.engine.scriptID == script.id ? model.engine.currentBlockID : nil
                ForEach(marks) { placed in
                    let mark = placed.bookmark
                    Button { model.goToBlock(mark.blockID, in: script) } label: {
                        Label {
                            Text(mark.name).font(.callout).lineLimit(1)
                        } icon: {
                            Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.tint)
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SceneRowStyle(isActive: here == mark.blockID))
                    .help("Go to “\(mark.name)” — ▶ plays from here")
                    .contextMenu {
                        Button("Play from Here", systemImage: "play.fill") { model.engine.start(scriptID: script.id, from: mark.blockID) }
                        Button("Rename…", systemImage: "pencil") { model.renamingBookmark = BookmarkRename(scriptID: script.id, bookmark: mark) }
                        Divider()
                        Button("Remove Bookmark", systemImage: "bookmark.slash", role: .destructive) {
                            model.update(script.id) { $0.removeBookmark(mark.id) }
                        }
                    }
                }
            }
        }
    }
}

/// The little sheet that names a bookmark: shown when one is added, and for Rename….
private struct BookmarkNaming: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .alert("Name This Bookmark", isPresented: $model.renamingBookmark.isPresent(), presenting: model.renamingBookmark) { naming in
                TextField("Name", text: $name)
                Button("Save") { model.update(naming.scriptID) { $0.renameBookmark(naming.bookmark.id, to: name) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It's listed in the sidebar and the Scenes menu, to jump back to.")
            }
            .onChange(of: model.renamingBookmark?.id) { _, _ in name = model.renamingBookmark?.bookmark.name ?? "" }
    }
}

extension View {
    func bookmarkNaming() -> some View { modifier(BookmarkNaming()) }
}

/// The sidebar's outline of the selected script: its scenes, or its acts with their scenes.
struct SceneOutline: View {
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        let acts = script.acts
        Section(acts.contains(where: \.isAct) ? "Acts & Scenes" : "Scenes") {
            let active = model.activeScene(in: script)
            if acts.isEmpty {
                ForEach(script.scenes) { scene in
                    Button { model.goToScene(scene, in: script) } label: {
                        SceneRow(script: script, scene: scene)
                    }
                    .buttonStyle(SceneRowStyle(isActive: active?.id == scene.id))
                    .help("Go to \(SceneRow.title(scene)) — ▶ plays from here")
                }
            } else {
                ForEach(acts) { act in
                    // The act row lights up while you're in it but not in one of its scenes.
                    let inScene = act.scenes.contains { $0.id == active?.id }
                    let inAct = active.map { act.range.contains($0.range.lowerBound) } ?? false
                    Button { model.goToScene(act.asScene, in: script) } label: {
                        SceneRow(script: script, scene: act.asScene, isAct: act.isAct)
                    }
                    .buttonStyle(SceneRowStyle(isActive: inAct && !inScene))
                    .help("Go to \(SceneRow.title(act.asScene)) — ▶ plays from here")
                    ForEach(act.scenes) { scene in
                        Button { model.goToScene(scene, in: script) } label: {
                            SceneRow(script: script, scene: scene, inAct: true)
                        }
                        .buttonStyle(SceneRowStyle(isActive: active?.id == scene.id))
                        .padding(.leading, 14)
                        .help("Go to \(SceneRow.title(scene)) — ▶ plays from here")
                    }
                }
            }
        }
    }
}

/// Scene outline row: title, and how many of its lines are yours.
struct SceneRow: View {
    let script: Script
    let scene: SceneRange
    /// An act's own row: bolder, over the scenes inside it.
    var isAct = false
    /// A scene listed under its act: "ACT II, SCENE 3" shows as "Scene 3".
    var inAct = false
    var body: some View {
        let blocks = script.blocks[scene.range]
        let mine = blocks.filter { script.isSpoken(by: script.myCharacterIDs, block: $0) }
        VStack(alignment: .leading, spacing: 4) {
            Text(inAct ? ActHeading.sceneTitle(Self.title(scene)) : Self.title(scene))
                .font(isAct ? .callout.weight(.semibold) : .callout).lineLimit(1)
            let total = blocks.filter { $0.kind == .dialogue }.count
            Text(mine.isEmpty ? counted(total, "line") : "\(counted(total, "line")) · \(mine.count) yours").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// "SCENE 1:" → "Scene 1".
    static func title(_ scene: SceneRange) -> String {
        let title = scene.title.trimmingCharacters(in: CharacterSet(charactersIn: ":.-–— "))
        // "SCENE 1: The Kitchen" → "Scene 1: The Kitchen": the label's case, the name as written.
        if let colon = title.firstIndex(of: ":") {
            return NameCase.display(String(title[..<colon])) + title[colon...]
        }
        return NameCase.display(title)
    }
}

/// Scene rows: a tinted pill with an accent bar on the scene you're in, plus hover and press states.
struct SceneRowStyle: ButtonStyle {
    let isActive: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.tint.opacity(configuration.isPressed ? 0.28 : isActive ? 0.18 : hovering ? 0.08 : 0))
            )
            .overlay(alignment: .leading) {
                Capsule().fill(.tint).frame(width: 3).padding(.vertical, 5)
                    .opacity(isActive ? 1 : 0)
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: isActive)
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - Workspace

struct ScriptWorkspace: View {
    @State private var window = WindowReference()

    /// A text field in this window is being edited (casting notes, the line editor…): its keys belong
    /// to it. AppKit edits every field through a shared NSTextView, the window's first responder.
    private var isTyping: Bool {
        guard let responder = window.window?.firstResponder as? NSTextView else { return false }
        return responder.isEditable
    }

    @Environment(AppModel.self) private var model
    let script: Script
    @FocusState private var focused: Bool
    /// This workspace's width: decides whether the Cast panel sits beside the page or over it.
    @State private var width: CGFloat = 1200
    private static let castWidth: CGFloat = 320
    /// Below this much room for the page, the Cast panel floats instead of taking a column.
    private static let pageRoom: CGFloat = 520

    private var castPanel: some View {
        CastInspector(script: script)
            .frame(width: Self.castWidth)
            .frame(maxHeight: .infinity)
            .background(PaperBackground())
            .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    var body: some View {
        @Bindable var model = model
        // The cast panel is a plain side column, not SwiftUI's `.inspector`: on macOS 27 the system
        // inspector next to a scroll view inside a split view with a toolbar gets AppKit stuck in an
        // endless constraint-update loop (the window then crashes). The floating bar is an overlay,
        // never a ZStack sibling, so it can't take part in the reader's layout either.
        // When there isn't room for the page and the Cast panel side by side, the panel floats over
        // the page's trailing edge instead of demanding more width: content that's wider than the
        // window gets clipped on both sides, so the floors here are kept small on purpose.
        let castFloats = model.showInspector && width < Self.pageRoom + Self.castWidth
        HStack(spacing: 0) {
            ScriptReaderView(script: script)
                // Clicking the script hands the keyboard back to the rehearsal shortcuts.
                .simultaneousGesture(TapGesture().onEnded {
                    // Not while a line is open for editing: the click is for it (placing the cursor
                    // in its text), and taking the keyboard back here left it without one.
                    guard model.editingBlockID == nil else { return }
                    if isTyping { window.window?.makeFirstResponder(nil) }
                    focused = true
                })
                // Done editing: the keyboard goes back to the rehearsal shortcuts.
                .onChange(of: model.editingBlockID) { _, id in if id == nil { focused = true } }
                .overlay(alignment: .bottom) { RehearsalBar(script: script) }
                // The floating transport (~350pt) still fits at this width.
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .trailing) {
                    if castFloats {
                        castPanel
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .shadow(color: .black.opacity(0.25), radius: 18, y: 4)
                            .padding(10)
                    }
                }
            if model.showInspector && !castFloats {
                Divider()
                castPanel
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .animation(.smooth(duration: 0.25), value: model.showInspector)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .background(WindowReader(reference: window))
        .task(id: script.id) { model.warmUp(script) }
        // Rehearsal shortcuts, except while typing (casting notes, line editor, search…):
        // those keys belong to the text field.
        .onKeyPress(.space) { guard !isTyping else { return .ignored }; model.engine.togglePlayPause(for: script.id); return .handled }
        .onKeyPress(.return) {
            guard !isTyping else { return .ignored }
            model.engine.finishLine()
            return model.engine.isListening ? .handled : .ignored
        }
        .onKeyPress(.escape) {
            // Esc in a text field finishes editing and returns to the script.
            if isTyping { window.window?.makeFirstResponder(nil); focused = true; return .handled }
            guard model.engine.isActive else { return .ignored }
            model.engine.isListening ? model.engine.skipLine() : model.engine.pause()
            return .handled
        }
        .onKeyPress(characters: ["h"]) { _ in guard !isTyping else { return .ignored }; model.engine.requestHint(); return .handled }
        .onKeyPress(.downArrow) { guard !isTyping else { return .ignored }; model.engine.next(in: script.id); return .handled }
        .onKeyPress(.upArrow) { guard !isTyping else { return .ignored }; model.engine.previous(in: script.id); return .handled }
        .onKeyPress(.rightArrow) {
            guard !isTyping, !script.myCharacterIDs.isEmpty else { return .ignored }
            model.engine.skipToMyNextLine(in: script.id)
            return .handled
        }
        .navigationTitle(script.title)
        .navigationSubtitle(model.engine.mode == .perform ? "Perform" : "Listen")
        .sheet(item: $model.recordingSession) { session in
            RecordLinesView(session: session)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Menu {
                    let acts = script.acts
                    let marks = script.orderedBookmarks
                    if !marks.isEmpty {
                        Section("Bookmarks") {
                            ForEach(marks) { placed in
                                Button(placed.bookmark.name, systemImage: "bookmark") { model.goToBlock(placed.bookmark.blockID, in: script) }
                            }
                        }
                    }
                    if acts.isEmpty {
                        ForEach(script.scenes) { scene in
                            Button(SceneRow.title(scene)) { model.goToScene(scene, in: script) }
                        }
                    } else {
                        ForEach(acts) { act in
                            if act.scenes.isEmpty {
                                Button(SceneRow.title(act.asScene)) { model.goToScene(act.asScene, in: script) }
                            } else {
                                Section(SceneRow.title(act.asScene)) {
                                    Button("Start of \(SceneRow.title(act.asScene))") { model.goToScene(act.asScene, in: script) }
                                    ForEach(act.scenes) { scene in
                                        Button(ActHeading.sceneTitle(SceneRow.title(scene))) { model.goToScene(scene, in: script) }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Label("Scenes", systemImage: "list.bullet.rectangle")
                }
                .help("Jump to a scene or a bookmark")
            }
            ToolbarItemGroup {
                Button { model.showFind.toggle() } label: {
                    Label("Find", systemImage: "magnifyingglass")
                }
                .help("Find a line (⌘F)")
                .popover(isPresented: $model.showFind, arrowEdge: .bottom) {
                    ScriptSearch(script: script) { model.showFind = false }
                }
                let uncertain = script.blocks.filter { $0.confidence < ScriptParser.reviewThreshold }
                if let first = uncertain.first {
                    Button { model.scrollTarget = first.id } label: {
                        Label("\(uncertain.count) to review", systemImage: "questionmark.circle")
                    }
                    .help("Jump to the first block the analyser wasn't sure about. Right-click any block to fix it by hand.")
                }
                AudioReadinessButton(script: script)
                Menu {
                    SendScriptLink(script: script)
                    Button("Create Audio Track…", systemImage: "waveform") { model.showExport = true }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                // Without the ▾ beside it the icon sits centred in its button, like Find and Cast.
                .menuIndicator(.hidden)
                .help("Send, share or export this script")
                Button { model.showInspector.toggle() } label: {
                    Label("Cast", systemImage: "person.2")
                }
                .help("Show or hide the cast (⌘I)")
            }
        }
    }
}

// MARK: - Welcome

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var loadingSample = false

    var body: some View {
        VStack(spacing: 22) {
            AppLogo(size: 104)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            VStack(spacing: 6) {
                Text("Greenroom").font(.system(size: 34, weight: .bold, design: .serif))
                Text("Learn your lines by running scenes with a cast of voices\nthat waits for you to say yours.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button { model.showImport = true } label: {
                    Label("Add a Script", systemImage: "doc.text").frame(width: 170)
                }
                .buttonStyle(.glassProminent)
                Button {
                    loadingSample = true
                    Task { await model.loadSample(); loadingSample = false }
                } label: {
                    Label(loadingSample ? "Setting the stage…" : "Try a Sample Scene", systemImage: "sparkles").frame(width: 190)
                }
                .buttonStyle(.glass)
                .disabled(loadingSample) // a double-click would add the sample twice
            }
            .controlSize(.extraLarge)
            HStack(spacing: 28) {
                Feature(symbol: "wand.and.rays", title: "Understands any script", detail: "PDF, Word, scans, pasted text")
                Feature(symbol: "headphones", title: "Listen", detail: "Every character has a voice")
                Feature(symbol: "theatermasks", title: "Perform", detail: "Say your lines, it follows along")
            }
            .padding(.top, 20)
            Text("Drop a script anywhere in this window.").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CanvasBackground())
    }
}

private struct Feature: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
            Text(title).font(.callout.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 170)
    }
}


/// Holds the NSWindow a SwiftUI view lives in.
final class WindowReference {
    weak var window: NSWindow?
}

/// Finds the hosting window by planting an empty AppKit view.
struct WindowReader: NSViewRepresentable {
    let reference: WindowReference

    func makeNSView(context: Context) -> NSView { Probe(reference: reference) }
    func updateNSView(_ view: NSView, context: Context) { reference.window = view.window }

    private final class Probe: NSView {
        let reference: WindowReference
        init(reference: WindowReference) { self.reference = reference; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() { reference.window = window }
    }
}
