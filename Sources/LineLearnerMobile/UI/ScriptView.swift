#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// One script: the page, following along as it plays, with the rehearsal controls at the bottom.
/// Tap a line to start from it; tap your current line in Perform mode to peek at it.
struct ScriptView: View {
    @Environment(PhoneModel.self) private var model
    let scriptID: UUID
    @State private var sheet: Sheet?
    /// What's on screen. Kept in an object read only by `FollowAlong`, not in this view's state:
    /// scrolling changes it constantly, and every change here would redraw the whole page.
    @State private var onScreen = OnScreen()
    @State private var coasting = CoastingStopper()
    @State private var reading = ReadingClock()

    /// The widest the script gets.
    static let pageWidth: CGFloat = 700

    enum Sheet: String, Identifiable {
        case scenes, cast, settings
        var id: String { rawValue }
    }

    var body: some View {
        if let script = model.library.script(scriptID) {
            page(script)
                .navigationTitle(script.title)
                .inlineTitle()
                .toolbar {
                    ToolbarItemGroup(placement: .trailingBar) {
                        Button { sheet = .scenes } label: { Label("Scenes", systemImage: "list.bullet") }
                        Button { sheet = .cast } label: { castLabel(script) }
                        Button { sheet = .settings } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                    }
                }
                // Just added here: who are you playing?
                .task {
                    if model.askPartFor == script.id {
                        model.askPartFor = nil
                        // Once Add Script has gone: a sheet asked for while another is closing never shows.
                        try? await Task.sleep(for: .milliseconds(700))
                        sheet = .cast
                    }
                }
                #if targetEnvironment(simulator)
                // Testing in the Simulator: `SIMCTL_CHILD_LL_SHEET=settings` opens that sheet with the script.
                .task { sheet = ProcessInfo.processInfo.environment["LL_SHEET"].flatMap(Sheet.init) }
                #endif
                .sheet(item: $sheet) { sheet in
                    Group {
                        switch sheet {
                        case .scenes: ScenesSheet(script: script)
                        case .cast: CastSheet(scriptID: script.id)
                        case .settings: SettingsSheet()
                        }
                    }
                    .themed(model.theme)
                }
        } else {
            ContentUnavailableView("Script Not Found", systemImage: "questionmark.folder")
        }
    }

    private func page(_ script: Script) -> some View {
        let engine = model.engine
        return ScrollViewReader { proxy in
            // The button is a layer over the page, not part of the scroll view, so a tap reaches it
            // while the page is still moving.
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        TitleHeader(script: script)
                        ForEach(script.blocks) { block in
                            LineRow(script: script, block: block)
                                .id(block.id)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(block, in: script) }
                                // Touch and hold a line to bookmark it.
                                .contextMenu { BookmarkActions(script: script, block: block) }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.bottom, 32)
                    .background(coasting.probe)
                    // A column you can read on an iPad or an unfolded iPhone, not lines a foot long.
                    .frame(maxWidth: Self.pageWidth)
                    .frame(maxWidth: .infinity)
                }
                .pageBackground(model.theme)
                .onScrollTargetVisibilityChange(idType: UUID.self) { ids in
                    onScreen.update(ids, in: script)
                }
                .onScrollPhaseChange { _, phase in
                    // Only your own scrolling: following the current line is `.animating`.
                    let yours = phase == .interacting || phase == .decelerating || phase == .tracking
                    if yours { reading.userScrolled() }
                    reading.isScrolling = yours
                }
                .task {
                    // Reopen at the line you were on. A lazy page isn't laid out yet when it
                    // appears (and is still sliding in), so one scroll lands at the top or short of
                    // the line: try again as it settles, unless you've started scrolling yourself.
                    for delay in [0, 100, 200, 350, 500, 800] {
                        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                        guard !Task.isCancelled, !reading.isReading else { return }
                        if let id = engine.currentBlockID, engine.scriptID == script.id { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
                    }
                }

                FollowAlong(script: script, proxy: proxy, onScreen: onScreen, reading: reading, coasting: coasting)
            }
            .safeAreaInset(edge: .bottom) {
                RehearsalBar(script: script) { sheet = .cast }
                    .spanningLopsidedInsets(otherwiseMaxWidth: Self.pageWidth)
            }
        }
        .onChange(of: engine.isActive) { _, active in Screen.keepAwake(active) }
        .onChange(of: engine.mode) { _, _ in model.revealed = [] }
        .onDisappear { Screen.keepAwake(false) }
    }

    private func tap(_ block: Block, in script: Script) {
        let engine = model.engine
        let isCurrent = engine.scriptID == script.id && engine.currentBlockID == block.id
        if isCurrent, engine.mode == .perform, script.isSpoken(by: script.myCharacterIDs, block: block) {
            withAnimation(.smooth(duration: 0.2)) { model.toggleRevealed(block.id) }
        } else {
            engine.jump(to: block.id, in: script.id)
        }
    }

    @ViewBuilder private func castLabel(_ script: Script) -> some View {
        if let me = script.characters.first(where: { script.myCharacterIDs.contains($0.id) }) {
            CharacterAvatar(character: me, size: 28)
        } else {
            Label("Your Part", systemImage: "person.crop.circle.badge.questionmark")
        }
    }
}

/// The lines on screen and the topmost one's position, as the page scrolls.
@MainActor @Observable
final class OnScreen {
    private(set) var blocks: Set<UUID> = []
    private(set) var firstIndex = 0
    /// Each block's position in the script, so a scroll doesn't search it line by line.
    @ObservationIgnored private var order: [UUID: Int] = [:]

    func update(_ ids: [UUID], in script: Script) {
        if ids.contains(where: { order[$0] == nil }) { order = script.blockIndices() }
        let visible = Set(ids)
        if visible != blocks { blocks = visible }
        let first = ids.compactMap { order[$0] }.min() ?? 0
        if first != firstIndex { firstIndex = first }
    }

    func index(of id: UUID) -> Int? { order[id] }
}

/// Keeps the page on the line the rehearsal is at, and offers a way back when you've scrolled
/// away. Its own view, so following along (and the scroll state it reads) redraws only this,
/// not every line of the page.
private struct FollowAlong: View {
    @Environment(PhoneModel.self) private var model
    let script: Script
    let proxy: ScrollViewProxy
    let onScreen: OnScreen
    let reading: ReadingClock
    let coasting: CoastingStopper
    /// Which way the current line is, once it's been off screen for a moment (not while the page
    /// is still scrolling to follow it).
    @State private var jumpEdge: VerticalEdge?

    var body: some View {
        let engine = model.engine
        let edge = offscreenEdge
        ZStack(alignment: .bottomTrailing) {
            Color.clear.allowsHitTesting(false)
            if let jumpEdge, let id = engine.currentBlockID {
                CurrentLineButton(edge: jumpEdge) {
                    // A page still coasting from a flick would carry on past the scroll otherwise.
                    coasting.stop()
                    reading.resumeFollowing()
                    withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
                }
                .padding(.trailing, 16)
                .padding(.bottom, 10)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: jumpEdge)
        .task(id: edge) {
            if edge != nil { guard (try? await Task.sleep(for: .seconds(0.8))) != nil else { return } }
            jumpEdge = edge
        }
        .onChange(of: engine.currentBlockID) { old, id in
            // Follows the rehearsal, unless you're reading somewhere else: then the Current
            // Line button brings you back, and following resumes after a while untouched.
            guard let id, engine.scriptID == script.id else { return }
            if reading.isReading {
                // Scrolled by hand, but left the line that was playing in view: you're following
                // it by eye, so once the next one would go off screen, the page follows again.
                guard !reading.isScrolling, let old, onScreen.blocks.contains(old),
                      !onScreen.blocks.contains(id) else { return }
                reading.resumeFollowing()
            }
            withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
        }
        .onChange(of: model.scrollTarget) { _, id in
            guard let id else { return }
            reading.resumeFollowing()
            coasting.stop()
            withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            model.scrollTarget = nil
        }
    }

    /// Where the current line is if it isn't on screen: above or below.
    private var offscreenEdge: VerticalEdge? {
        let engine = model.engine
        guard engine.scriptID == script.id, let id = engine.currentBlockID, !onScreen.blocks.isEmpty,
              !onScreen.blocks.contains(id), let index = onScreen.index(of: id) else { return nil }
        return index < onScreen.firstIndex ? .top : .bottom
    }
}

/// Floats over the page when you've scrolled away from the line the rehearsal is on; the arrow
/// points to it.
private struct CurrentLineButton: View {
    let edge: VerticalEdge
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Current Line", systemImage: edge == .top ? "arrow.up" : "arrow.down")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .accessibilityLabel("Go to the current line")
    }
}

/// One line on the page, in the state the rehearsal has it.
private struct LineRow: View {
    @Environment(PhoneModel.self) private var model
    let script: Script
    let block: Block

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
            scale: model.settings.textScale
        )
        VStack(alignment: .leading, spacing: 0) {
            if let page = block.page { PageBreakMark(page: page) }
            BlockView(block: block, role: script.character(block.characterID), context: context)
                .overlay(alignment: .topTrailing) {
                    // (A script has a handful of bookmarks at most: not a scan of its lines.)
                    if let mark = script.bookmark(onBlock: block.id) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .padding(.top, block.kind == .sceneHeading ? 26 : 6)
                            .padding(.trailing, 6)
                            .accessibilityLabel("Bookmark: \(mark.name)")
                    }
                }
        }
    }
}

/// A line's touch-and-hold menu: play from it, bookmark it.
private struct BookmarkActions: View {
    @Environment(PhoneModel.self) private var model
    let script: Script
    let block: Block

    var body: some View {
        Button("Play from Here", systemImage: "play.fill") { model.engine.start(scriptID: script.id, from: block.id) }
        if let mark = script.bookmark(onBlock: block.id) {
            Button("Remove Bookmark", systemImage: "bookmark.slash") { model.library.update(script.id) { $0.removeBookmark(mark.id) } }
        } else {
            // Named after the line; rename it in Scenes.
            Button("Add Bookmark", systemImage: "bookmark") { model.library.update(script.id) { $0.addBookmark(onBlock: block.id) } }
        }
    }
}

/// Where a page of the original script began: a faint rule with the page number at its end.
private struct PageBreakMark: View {
    let page: String

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.quaternary.opacity(0.6)).frame(height: 1)
            Text("p. \(page)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 2)
        .accessibilityElement()
        .accessibilityLabel("Page \(page)")
    }
}

private struct TitleHeader: View {
    let script: Script

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(script.title)
                .font(.system(.largeTitle, design: .serif).weight(.bold))
            if !script.author.isEmpty {
                Text(script.author).font(.title3).foregroundStyle(.secondary)
            }
            Text("Tap any line to start from there.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }
}

/// When you last scrolled the page yourself: for a while after, it doesn't follow the rehearsal.
/// A plain object, so scrolling never redraws the page through it.
@MainActor
final class ReadingClock {
    static let followPause: TimeInterval = 5
    private var lastUserScroll = Date.distantPast
    /// Your finger's on the page, or it's still coasting from a flick.
    var isScrolling = false
    var isReading: Bool { Date().timeIntervalSince(lastUserScroll) < Self.followPause }
    func userScrolled() { lastUserScroll = Date() }
    func resumeFollowing() { lastUserScroll = .distantPast }
}

/// Stops the page coasting after a flick. SwiftUI has no way to, and while it coasts it overrides
/// any scroll you start; UIKit's scroll view stops when told to stay where it is.
@MainActor
final class CoastingStopper {
    #if os(iOS)
    private weak var scrollView: UIScrollView?

    /// Put in the page's content: finds the scroll view it's in.
    var probe: some View { Probe { [weak self] in self?.scrollView = $0 } }

    func stop() {
        guard let scrollView else { return }
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
    }

    private struct Probe: UIViewRepresentable {
        let found: (UIScrollView) -> Void
        func makeUIView(context: Context) -> ProbeView { ProbeView(found: found) }
        func updateUIView(_ view: ProbeView, context: Context) {}
    }

    final class ProbeView: UIView {
        let found: (UIScrollView) -> Void
        init(found: @escaping (UIScrollView) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let current = view {
                if let scrollView = current as? UIScrollView { found(scrollView); return }
                view = current.superview
            }
        }
    }
    #else
    // The macOS build is for compiling and tests.
    var probe: some View { EmptyView() }
    func stop() {}
    #endif
}
#endif
