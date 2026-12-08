import SwiftUI
import LineLearnerCore

struct ScriptReaderView: View {
    @Environment(AppModel.self) private var model
    let script: Script
    /// What's on screen and how the reader is scrolling. A plain object, not view state: it
    /// changes many times a second while scrolling, and as state it re-ran this whole view (and
    /// re-checked every line of a long script) on each change, which is what made scrolling lag.
    @State private var tracker = ScrollTracker()

    var body: some View {
        let engine = model.engine
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ScriptHeader(script: script)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 12)
                    ForEach(script.blocks) { block in
                        VStack(alignment: .leading, spacing: 0) {
                            if let page = block.page { PageBreakMark(page: page) }
                            BlockRow(script: script, block: block)
                        }
                        .id(block.id)
                    }
                    Button { model.insertLine(near: script.blocks.last?.id, in: script.id) } label: {
                        Label("Add a Line", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
                    .help("Add a line at the end. Right-click any line to add one above or below it; while typing one, ⌘Return starts the next.")
                    Color.clear.frame(height: 40)
                }
                .scrollTargetLayout()
                .padding(.vertical, 40)
                .frame(maxWidth: Theme.pageMaxWidth)
                .pageStyle()
                // Wide enough for the ••• menu in the left margin, so the sidebar never covers it.
                .padding(.horizontal, 48)
                .padding(.top, 20)
                .padding(.bottom, 200) // room for the floating rehearsal bar
                .frame(maxWidth: .infinity)
            }
            .scrollContentBackground(.hidden)
            .background(CanvasBackground())
            .onScrollTargetVisibilityChange(idType: UUID.self) { ids in
                tracker.visible(ids, in: script)
                updateCurrentLineButton()
            }
            .onScrollPhaseChange { _, phase in
                // Only the reader's own scrolling: following the current line is `.animating`.
                let yours = phase == .interacting || phase == .decelerating || phase == .tracking
                if yours { tracker.userScrolled() }
                tracker.isScrolling = yours
            }
            .onDisappear {
                tracker.cancelPending()
                model.currentLineIsAbove = nil
            }
            .onChange(of: engine.currentBlockID) { old, id in
                updateCurrentLineButton()
                // Follows the rehearsal, unless you're reading somewhere else: then the Current
                // Line button brings you back, and following resumes after a while untouched.
                guard let id else { return }
                if tracker.isReading {
                    // Scrolled by hand, but left the line that was playing in view: you're
                    // following it by eye, so once the next one would go off screen, follow again.
                    guard !tracker.isScrolling, let old, tracker.isShowing(old), !tracker.isShowing(id) else { return }
                    tracker.resumeFollowing()
                }
                withAnimation(.smooth(duration: 0.45)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.38)) }
            }
            .task(id: script.id) {
                // Open at the line you were on. A lazy page isn't laid out yet when it appears, so
                // one scroll lands at the top or short of the line: try again as it settles,
                // unless you've started scrolling yourself (in this script, not the last one).
                tracker.resumeFollowing()
                for delay in [0, 100, 200, 350, 500, 800] {
                    if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                    guard !Task.isCancelled, !tracker.isReading else { return }
                    if let id = engine.currentBlockID, engine.scriptID == script.id {
                        proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.38))
                    }
                }
            }
            .onChange(of: model.scrollTarget) { _, id in
                guard let id else { return }
                tracker.resumeFollowing() // asked for (Current Line, a scene, a search): follow again
                // Scenes land at the top; a single line (search, a new line) in the middle of the view.
                let heading = script.blocks.first { $0.id == id }?.kind == .sceneHeading
                withAnimation(.smooth) { proxy.scrollTo(id, anchor: heading ? .top : UnitPoint(x: 0.5, y: 0.38)) }
                model.scrollTarget = nil
            }
        }
    }

    /// Shows the Current Line button once the line has been off screen a moment (not while the
    /// page scrolls to follow it), pointing up or down to it.
    private func updateCurrentLineButton() {
        let engine = model.engine
        let edge = engine.scriptID == script.id ? tracker.edge(of: engine.currentBlockID, in: script) : nil
        tracker.debounce(edge) { model.currentLineIsAbove = $0.map { $0 == .top } }
    }
}

/// Where the reader is in a script, kept out of SwiftUI's state (see `ScriptReaderView.tracker`).
@MainActor
final class ScrollTracker {
    /// After you scroll by hand, the page stops following the rehearsal for this long.
    static let followPause: TimeInterval = 5

    private var visibleIDs: Set<UUID> = []
    private var firstVisible = 0
    private var lastUserScroll = Date.distantPast
    private var shownEdge: VerticalEdge??
    private var pending: Task<Void, Never>?
    /// Block positions, rebuilt only when the script's lines change.
    private var indexByID: [UUID: Int] = [:]
    private var indexedVersion: (Date, Int)?

    /// Scrolled by hand recently: don't pull the page away from what's being read.
    var isReading: Bool { Date().timeIntervalSince(lastUserScroll) < Self.followPause }

    func userScrolled() { lastUserScroll = Date() }
    func resumeFollowing() { lastUserScroll = .distantPast }
    /// Your fingers are on the trackpad, or the page is still coasting from a flick.
    var isScrolling = false

    /// Whether a line is on screen.
    func isShowing(_ id: UUID) -> Bool { visibleIDs.contains(id) }

    func visible(_ ids: [UUID], in script: Script) {
        index(script)
        visibleIDs = Set(ids)
        firstVisible = ids.compactMap { indexByID[$0] }.min() ?? 0
    }

    /// Whether a line is off screen, above or below; nil when it's showing (or unknown).
    func edge(of id: UUID?, in script: Script) -> VerticalEdge? {
        index(script)
        guard let id, !visibleIDs.isEmpty, !visibleIDs.contains(id), let index = indexByID[id] else { return nil }
        return index < firstVisible ? .top : .bottom
    }

    /// Reports `edge` after a moment if it's still the same; nil (back on screen) at once.
    func debounce(_ edge: VerticalEdge?, apply: @escaping (VerticalEdge?) -> Void) {
        guard shownEdge != .some(edge) else { return }
        pending?.cancel()
        guard edge != nil else {
            shownEdge = .some(nil)
            apply(nil)
            return
        }
        pending = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(0.8))) != nil, let self else { return }
            self.shownEdge = .some(edge)
            apply(edge)
        }
    }

    func cancelPending() {
        pending?.cancel()
        shownEdge = nil
    }

    private func index(_ script: Script) {
        let version = (script.updatedAt, script.blocks.count)
        guard indexedVersion.map({ $0 != version }) ?? true else { return }
        indexByID = Dictionary(script.blocks.indices.map { (script.blocks[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        indexedVersion = version
    }
}

// MARK: - Page breaks

/// Where a page of the original script began: a faint rule with the page number at its end,
/// there to find "page 12" when the director calls it, and easy to read past otherwise.
struct PageBreakMark: View {
    let page: String

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.quaternary.opacity(0.6)).frame(height: 1)
            Text("p. \(page)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .help("Page \(page) of the original script starts here")
        .accessibilityElement()
        .accessibilityLabel("Page \(page)")
    }
}

// MARK: - Header

struct ScriptHeader: View {
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(script.title)
                    .font(.system(size: 38, weight: .bold, design: .serif))
                if !script.author.isEmpty {
                    Text("by \(script.author)").font(.title3).foregroundStyle(.secondary)
                }
            }
            let cast = script.characters.filter(\.isIndividual)
            if !cast.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(script.myCharacterIDs.isEmpty ? "Who are you playing? Tap to choose." : "You're playing")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    FlowChips(cast: cast, mine: script.myCharacterIDs, lines: { script.lineCount(for: $0) }) { id in
                        model.toggleMe(id)
                    }
                }
            }
        }
    }
}

private struct FlowChips: View {
    let cast: [Role]
    let mine: Set<UUID>
    let lines: (UUID) -> Int
    let toggle: (UUID) -> Void

    var body: some View {
        WordFlow(spacing: 8, lineSpacing: 8) {
            ForEach(cast) { role in
                let isMine = mine.contains(role.id)
                let color = Theme.color(for: role)
                Button { toggle(role.id) } label: {
                    HStack(spacing: 6) {
                        CharacterAvatar(character: role, size: 20, onColor: isMine)
                        Text(role.displayName).font(.callout.weight(.medium))
                        Text("\(lines(role.id))").font(.caption.monospacedDigit()).foregroundStyle(isMine ? .white.opacity(0.8) : .secondary)
                    }
                    .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
                    .foregroundStyle(isMine ? .white : .primary)
                    .background(Capsule().fill(isMine ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.12))))
                }
                .buttonStyle(.plain)
                .help(isMine ? "Stop playing \(role.name)" : "Play \(role.name)")
            }
        }
    }
}

// MARK: - Row with hover actions & editing

struct BlockRow: View {
    @Environment(AppModel.self) private var model
    let script: Script
    let block: Block
    @State private var hovering = false
    @State private var menuHovering = false
    /// Keeps the ••• menu up briefly after the pointer leaves the line, so it can cross the gap to it.
    @State private var lingering = false
    @State private var lingerTask: Task<Void, Never>?

    var body: some View {
        let engine = model.engine
        // The cursor line stays highlighted while paused, so you always know where "play" resumes.
        let isCurrent = engine.scriptID == script.id && engine.currentBlockID == block.id
        let isMine = script.isSpoken(by: script.myCharacterIDs, block: block)
        let context = BlockContext(
            isCurrent: isCurrent,
            isMine: isMine,
            mode: engine.mode,
            memory: model.settings.memoryLevel,
            isRevealed: model.revealed.contains(block.id),
            match: isMine ? (isCurrent ? engine.live : nil) ?? engine.results[block.id] : nil,
            hintRange: isCurrent ? engine.hintRange : nil,
            isListening: isCurrent && engine.isListening,
            scale: model.settings.textScale,
            showConfidence: true
        )

        Group {
            // Editing happens in place: the line turns into its editor, right where it sits on the page.
            if model.editingBlockID == block.id {
                BlockEditor(scriptID: script.id, block: block)
            } else {
                BlockView(block: block, role: script.character(block.characterID), context: context)
            }
        }
            // The rows' spacing is inside them, so every point between two lines belongs to one.
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    // (A script has a handful of bookmarks at most: not a scan of its lines.)
                    if let mark = script.bookmark(onBlock: block.id) {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(.tint)
                            .help("Bookmark: \(mark.name)")
                            .accessibilityLabel("Bookmark: \(mark.name)")
                    }
                    if model.voices.hasRecording(forBlock: block) {
                        Image(systemName: "mic.fill")
                            .foregroundStyle(.secondary)
                            .help("Plays your recording")
                            .accessibilityLabel("Recorded")
                    }
                }
                .font(.caption)
                .padding(.top, block.kind == .dialogue ? 12 : block.kind == .sceneHeading ? 34 : 8).padding(.trailing, 10)
            }
            .overlay(alignment: .topLeading) {
                if hovering || menuHovering || lingering || model.editingBlockID == block.id {
                    BlockMenu(script: script, block: block)
                        .onHover { menuHovering = $0 }
                        .offset(x: -40, y: block.kind == .sceneHeading ? 30 : 8)
                        .transition(.opacity)
                }
            }
            .background {
                // Brief glow where a scene jump landed.
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.tint.opacity(model.flashBlockID == block.id ? 0.22 : 0))
                    .padding(-8)
                    .animation(.easeOut(duration: model.flashBlockID == block.id ? 0.15 : 0.9), value: model.flashBlockID == block.id)
            }
            .onHover { inside in
                hovering = inside
                lingerTask?.cancel()
                lingering = !inside
                if !inside {
                    lingerTask = Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        if !Task.isCancelled { lingering = false }
                    }
                }
            }
            // One gesture that reads the click count, so single clicks act at once instead of
            // waiting out the double-click interval; a double-click also opens the editor.
            // Off while this line is being edited, so clicks reach its text fields (the cursor, a
            // selection) instead of being taken by the line.
            .gesture(TapGesture().onEnded {
                guard model.editingBlockID != block.id else { return }
                if NSApp.currentEvent?.clickCount ?? 1 >= 2 {
                    model.editingBlockID = block.id
                    return
                }
                // With another line open for editing, a click elsewhere saves and closes it, and
                // does nothing else (so finishing an edit never sends the rehearsal off somewhere).
                if model.editingBlockID != nil {
                    model.editingBlockID = nil
                    return
                }
                if isCurrent && isMine && engine.mode == .perform && model.settings.memoryLevel != .full && !engine.isListening {
                    model.toggleRevealed(block.id) // peek at the hidden line you're on
                } else if engine.mode == .listen || !script.myCharacterIDs.isEmpty {
                    // Any line, any time (even while listening for yours): the rehearsal goes there.
                    // (Perform with nobody chosen would only pop an error; the header asks who you're playing.)
                    engine.jump(to: block.id, in: script.id)
                }
            }, including: model.editingBlockID == block.id ? .subviews : .all)
            .contextMenu { BlockActions(script: script, block: block) }
            // VoiceOver: each line is one element you can play from, edit or peek at.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: "Play from Here") { engine.start(scriptID: script.id, from: block.id) }
            .accessibilityAction(named: "Edit Text") { model.editingBlockID = block.id }
            .accessibilityAction(named: model.revealed.contains(block.id) ? "Hide Line" : "Reveal Line") { model.toggleRevealed(block.id) }
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// The "•••" button that floats in the left margin on hover (like the reference design).
private struct BlockMenu: View {
    let script: Script
    let block: Block
    var body: some View {
        Menu {
            BlockActions(script: script, block: block)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.black.opacity(0.85)))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// All block actions, shared by the hover menu and the right-click menu.
struct BlockActions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let script: Script
    let block: Block

    var body: some View {
        let engine = model.engine
        Button("Play from Here", systemImage: "play.fill") {
            engine.start(scriptID: script.id, from: block.id)
        }
        if let mark = script.bookmark(onBlock: block.id) {
            Button("Rename Bookmark…", systemImage: "bookmark") { model.renamingBookmark = BookmarkRename(scriptID: script.id, bookmark: mark) }
            Button("Remove Bookmark", systemImage: "bookmark.slash") { model.update(script.id) { $0.removeBookmark(mark.id) } }
        } else {
            Button("Add Bookmark…", systemImage: "bookmark") { model.addBookmark(onBlock: block.id, in: script) }
        }
        Divider()
        Button("Edit Text", systemImage: "pencil") { model.editingBlockID = block.id }
        Button("Copy Text", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(block.plainText, forType: .string)
        }
        Button("Add Line Above", systemImage: "text.line.first.and.arrowtriangle.forward") {
            model.insertLine(near: block.id, above: true, in: script.id)
        }
        Button("Add Line Below", systemImage: "text.line.last.and.arrowtriangle.forward") {
            model.insertLine(near: block.id, in: script.id)
        }
        Menu("Change Type") {
            ForEach(BlockKind.allCases, id: \.self) { kind in
                Button {
                    model.update { s in
                        guard let i = s.index(ofBlock: block.id) else { return }
                        s.blocks[i].kind = kind
                        s.blocks[i].confidence = 1
                        if kind == .dialogue, s.blocks[i].characterID == nil { s.blocks[i].characterID = s.characters.first?.id }
                        if kind != .dialogue { s.blocks[i].characterID = nil }
                    }
                } label: {
                    if block.kind == kind { Label(kind.label, systemImage: "checkmark") } else { Text(kind.label) }
                }
            }
        }
        if block.kind == .dialogue || block.kind == .direction {
            let speakers = block.kind == .dialogue ? script.speakers(of: block.characterID) : []
            Menu("Speaker") {
                ForEach(script.characters.filter { $0.groupMemberIDs.isEmpty }) { role in
                    Button {
                        model.update { s in
                            guard let i = s.index(ofBlock: block.id) else { return }
                            s.blocks[i].kind = .dialogue
                            s.blocks[i].characterID = role.id
                            s.blocks[i].confidence = 1
                        }
                    } label: {
                        if speakers.contains(role.id) { Label(role.displayName, systemImage: "checkmark") } else { Text(role.displayName) }
                    }
                }
            }
            // Several people saying the line in unison: each of them, not a new character.
            if block.kind == .dialogue, let first = speakers.first, script.character(first)?.isIndividual == true {
                Menu("Said Together With") {
                    ForEach(script.characters.filter { $0.isIndividual && $0.id != first }) { role in
                        Button {
                            model.update { s in
                                guard let i = s.index(ofBlock: block.id) else { return }
                                var who = s.speakers(of: s.blocks[i].characterID)
                                if let at = who.firstIndex(of: role.id) { who.remove(at: at) } else { who.append(role.id) }
                                s.blocks[i].characterID = s.speaker(saying: who)
                                s.blocks[i].confidence = 1
                            }
                        } label: {
                            if speakers.contains(role.id) { Label(role.displayName, systemImage: "checkmark") } else { Text(role.displayName) }
                        }
                    }
                }
            }
        }
        // Only on lines showing the analyser's "?" (it wasn't sure of the speaker or type).
        if block.confidence < ScriptParser.reviewThreshold {
            Button("Clear “Unsure” Mark", systemImage: "questionmark.circle") {
                model.update { s in if let i = s.index(ofBlock: block.id) { s.blocks[i].confidence = 1 } }
            }
        }
        if let take = model.voices.recordingRequest(forBlock: block) {
            let recorded = model.voices.cachedURL(for: take) != nil
            Button(recorded ? "Record Again…" : "Record This Line…", systemImage: "mic") {
                model.recordingSession = RecordingSession(scriptID: script.id, startBlockID: block.id)
            }
            if recorded {
                Button("Remove Recording", systemImage: "mic.slash") { model.voices.deleteRecording(for: take) }
            } else {
                let clips = model.voices.requests(forBlock: block.id, in: script, readDirections: true, readHeadings: true)
                let saved = clips.filter { model.voices.cachedURL(for: $0) != nil }
                if !saved.isEmpty {
                    Button("Regenerate Voice Audio", systemImage: "arrow.clockwise") {
                        // Deleting the clip means it's rendered fresh the next time it plays (cloud voices vary each take).
                        model.voices.deleteAudio(for: saved)
                    }
                }
            }
        }
        Divider()
        Button("Delete Block", systemImage: "trash", role: .destructive) {
            // A menu's own environment may have no undo manager; the window's is the one ⌘Z uses.
            model.deleteBlock(block.id, in: script.id, undoManager: undoManager ?? NSApp.keyWindow?.undoManager)
        }
    }
}

// MARK: - Inline editor

/// Double-click a line and it becomes editable right where it sits, in its own type — no panel.
/// It stays open until you're done with it: Return or Done saves, Escape or Cancel discards,
/// Option-Return adds a line break, and clicking another line saves and closes it. ⌘Return (or
/// Next Line) saves and opens a new line just below, already given to whoever probably speaks
/// next, so a run of lines can be typed without the mouse. Losing focus
/// (another window, a dictation app pasting in) never closes it. Who says the line is chosen
/// right here, from the cast; a new line starts with nobody, so it's always a deliberate choice.
struct BlockEditor: View {
    @Environment(AppModel.self) private var model
    let scriptID: UUID
    let block: Block
    @State private var text = ""
    @State private var kind: BlockKind = .dialogue
    /// Who says the line: one person, or several in unison.
    @State private var speakerIDs: [UUID] = []
    @State private var addingName = false
    @State private var newName = ""
    @State private var needsSpeaker = false
    @State private var closed = false
    @FocusState private var focus: Field?
    private enum Field { case name, text }

    var body: some View {
        let scale = model.settings.textScale
        let script = model.store.script(scriptID)
        let role = script?.character(speakerIDs.first)
        let color = kind == .dialogue ? Theme.color(for: role) : Theme.narrator
        VStack(alignment: .leading, spacing: 10) {
            if let script, kind == .dialogue || kind == .direction {
                speakerPicker(script)
            }
            TextField(prompt, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($focus, equals: .text)
                .font(font(scale))
                .foregroundStyle(kind == .direction ? .secondary : .primary)
                .lineSpacing(kind == .dialogue ? 6 : 5)
                .onSubmit { commit() }
                .onChange(of: text) { _, new in model.editorDraft = new }
            HStack(spacing: 10) {
                if needsSpeaker {
                    Label("Choose who says this line", systemImage: "person.crop.circle.badge.questionmark")
                        .foregroundStyle(.orange)
                } else if kind == .dialogue, speakerIDs.count > 1, let script {
                    let names = speakerIDs.compactMap { script.character($0)?.displayName }
                    Label("Said together by \(names.dropLast().joined(separator: ", ")) & \(names.last ?? "") · ⌘-click a name to take them off",
                          systemImage: "person.3")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Return to save · ⌘Return for the next line · ⌥Return for a line break · Esc to cancel")
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                Button("Cancel") { cancel() }
                    .buttonStyle(.borderless)
                Button("Next Line") { saveAndAddNext() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Save this line and type the next one below it (⌘Return)")
                Button("Done") { commit() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .font(.caption)
        }
        .onKeyPress(.escape) { cancel(); return .handled }
        // ⌘Return arrives through the Rehearse menu (Save and Add Next Line).
        .onChange(of: model.nextLineRequests) { saveAndAddNext() }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14))
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 4) }
        .onAppear {
            text = block.plainText
            kind = block.kind
            speakerIDs = block.kind == .dialogue ? model.store.script(scriptID)?.speakers(of: block.characterID) ?? [] : []
            model.editorDraft = text
            closed = false
            focus = .text
            // Again a moment later: the double-click that opened the editor is still finishing,
            // and could otherwise leave the line without a cursor.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                if !closed, focus == nil { focus = .text }
            }
        }
        // A change made from the line's menu while it's open (type, speaker) shows here too.
        .onChange(of: block.kind) { _, new in kind = new }
        .onChange(of: block.characterID) { _, new in
            if let new { speakerIDs = model.store.script(scriptID)?.speakers(of: new) ?? [new]; needsSpeaker = false }
        }
        // Back from another app (a dictation app, say): the cursor is back in the line.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !closed, focus == nil, !addingName { focus = .text }
        }
        .onDisappear { commit(force: true) } // another line clicked, or the script switched mid-edit
    }

    /// The cast as chips: click who says the line, ⌘-click others who say it with them (or make it
    /// a stage direction, or add someone new). A line said together isn't a new character: it's
    /// given to the people saying it.
    @ViewBuilder private func speakerPicker(_ script: Script) -> some View {
        WordFlow(spacing: 6, lineSpacing: 6) {
            // Groups ("KID & PARENT") aren't chips of their own: their members light up instead.
            ForEach(script.characters.filter { $0.groupMemberIDs.isEmpty }) { role in
                let selected = kind == .dialogue && speakerIDs.contains(role.id)
                let color = Theme.color(for: role)
                Button {
                    kind = .dialogue
                    if NSEvent.modifierFlags.contains(.command), role.isIndividual {
                        // Together with whoever else says it (never with a chorus, which is everyone).
                        speakerIDs.removeAll { script.character($0)?.isIndividual != true }
                        if let i = speakerIDs.firstIndex(of: role.id) {
                            if speakerIDs.count > 1 { speakerIDs.remove(at: i) }
                        } else {
                            speakerIDs.append(role.id)
                        }
                    } else {
                        speakerIDs = [role.id]
                    }
                    needsSpeaker = false
                    focus = .text
                } label: {
                    HStack(spacing: 5) {
                        CharacterAvatar(character: role, size: 16, onColor: selected)
                        Text(role.displayName).font(.caption.weight(.medium))
                    }
                    .padding(.leading, 3).padding(.trailing, 8).padding(.vertical, 3)
                    .foregroundStyle(selected ? .white : .primary)
                    .background(Capsule().fill(selected ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.12))))
                    .overlay(Capsule().strokeBorder(needsSpeaker ? Color.orange.opacity(0.6) : .clear))
                }
                .buttonStyle(.plain)
                .help(role.isIndividual ? "\(role.displayName) says this line · ⌘-click to add them, said together" : "\(role.displayName) says this line")
            }
            if addingName {
                TextField("Name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .frame(width: 130)
                    .focused($focus, equals: .name)
                    .onSubmit { addCharacter() }
                    .onKeyPress(.escape) { addingName = false; focus = .text; return .handled }
            } else {
                chip("New Character", systemImage: "plus", selected: false) {
                    newName = ""
                    addingName = true
                    focus = .name
                }
                .help("Someone not in the cast yet")
            }
            chip("Stage Direction", systemImage: "text.alignleft", selected: kind == .direction) {
                kind = .direction
                speakerIDs = []
                needsSpeaker = false
                focus = .text
            }
            .help("Not spoken by anyone: a stage direction")
        }
    }

    private func chip(_ title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(selected ? .white : .secondary)
                .background(Capsule().fill(selected ? AnyShapeStyle(Theme.narrator.gradient) : AnyShapeStyle(.quaternary.opacity(0.5))))
        }
        .buttonStyle(.plain)
    }

    private func addCharacter() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        addingName = false
        if !name.isEmpty, let id = model.character(named: name, in: scriptID) {
            kind = .dialogue
            speakerIDs = model.store.script(scriptID)?.speakers(of: id) ?? [id]
            needsSpeaker = false
        }
        focus = .text
    }

    private var prompt: String {
        switch kind {
        case .dialogue: "Type the line… (stage business in parentheses)"
        case .direction: "Stage direction"
        case .sceneHeading: "Scene heading"
        case .transition: "Transition"
        }
    }

    private func font(_ scale: Double) -> Font {
        switch kind {
        case .dialogue: .system(size: 24 * scale)
        case .direction: .system(size: 19 * scale).italic()
        case .sceneHeading: .system(size: 26 * scale, weight: .bold)
        case .transition: .system(size: 14 * scale, weight: .semibold)
        }
    }

    private func cancel() {
        closed = true
        model.editorDraft = ""
        model.editingBlockID = nil
    }

    /// Saves this line and opens a new one just below it, given to whoever probably speaks next
    /// (in a conversation, the person before last). Nothing happens on an empty line, and a line
    /// still waiting for its speaker stays open asking for one.
    private func saveAndAddNext() {
        guard !closed, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        commit()
        guard closed, let script = model.store.script(scriptID), let i = script.index(ofBlock: block.id) else { return }
        model.insertLine(near: block.id, in: scriptID, speaker: AppModel.likelySpeaker(at: i + 1, in: script))
    }

    /// Saves and closes. A line still waiting for its speaker stays open, unless it's being
    /// closed anyway (`force`), when it's saved with a likely speaker and marked unsure.
    private func commit(force: Bool = false) {
        guard !closed else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var speakers = speakerIDs
        var confidence = 1.0
        if kind == .dialogue, speakers.isEmpty, !trimmed.isEmpty {
            guard force else {
                needsSpeaker = true
                return
            }
            if let script = model.store.script(scriptID), let i = script.index(ofBlock: block.id) {
                speakers = AppModel.likelySpeaker(at: i, in: script).map { [$0] } ?? []
            }
            confidence = 0.5 // shows the "?" so the guess gets checked
        }
        closed = true
        model.editorDraft = ""
        defer { if model.editingBlockID == block.id { model.editingBlockID = nil } }
        // An empty new line is removed when the editor closes; an emptied one is left as it was.
        guard !trimmed.isEmpty else { return }
        let kind = kind
        model.update(scriptID) { s in
            guard let i = s.index(ofBlock: block.id) else { return }
            s.blocks[i].kind = kind
            s.blocks[i].segments = kind == .dialogue ? Segment.parse(trimmed) : [.spoken(trimmed)]
            s.blocks[i].characterID = kind == .dialogue ? s.speaker(saying: speakers) : nil
            s.blocks[i].confidence = confidence
        }
    }
}
