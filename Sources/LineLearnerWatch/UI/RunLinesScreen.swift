import SwiftUI
import LineLearnerCore

/// Running lines on your wrist: each card shows your cue; say your line, look, and mark whether
/// you had it. The ones you didn't come round again at the end.
struct RunLinesScreen: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let scriptID: UUID
    /// One scene, or the whole play.
    let blocks: Range<Int>?
    @State private var run: CueRun?
    /// Going back over the ones you missed, rather than the first time through.
    @State private var isReprise = false
    /// How many you had first time, for the summary.
    @State private var firstTime: (got: Int, of: Int)?

    var body: some View {
        if let script = model.store.script(scriptID) {
            Group {
                if script.myCharacterIDs.isEmpty {
                    choosePart(script)
                } else if let run {
                    if run.cards.isEmpty {
                        ContentUnavailableView("No Lines Here", systemImage: "text.bubble", description: Text("You don't speak in this scene."))
                    } else if let card = run.current {
                        cardView(card, of: run, in: script)
                    } else {
                        finished(run, in: script)
                    }
                } else {
                    // Something to be on screen, so the task below runs and deals the cards.
                    Color.clear
                }
            }
            .task(id: script.myCharacterIDs) { start(script) }
        }
    }

    // MARK: A card

    private func cardView(_ card: CueCard, of run: CueRun, in script: Script) -> some View {
        ScrollView {
            CueCardFace(script: script, card: card, isRevealed: run.isRevealed, level: model.memoryLevel)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .onTapGesture { reveal() }
        }
        .id(card.id)
        .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)).combined(with: .opacity))
        .safeAreaInset(edge: .bottom, spacing: 4) {
            HStack(spacing: 10) {
                if run.isRevealed {
                    RoundButton(label: "Again later", symbol: "arrow.counterclockwise", color: Theme.again, size: 40) { advance(gotIt: false) }
                    RoundButton(label: "Got it", symbol: "checkmark", color: Theme.go, size: 40, isProminent: true) { advance(gotIt: true) }
                        .primaryGesture()
                } else {
                    Button(action: reveal) {
                        Text("Show My Line")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Capsule().fill(Theme.color(for: script.character(script.blocks.first { $0.id == card.lineID }?.characterID)).gradient))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .primaryGesture()
                }
            }
            .padding(.horizontal, 4)
            .animation(.snappy(duration: 0.2), value: run.isRevealed)
        }
        .navigationTitle("\(run.index + 1) of \(run.cards.count)")
        .toolbar {
            if run.canGoBack {
                ToolbarItem(placement: .trailingBar) {
                    Button { withAnimation(.snappy) { self.run?.back() } } label: {
                        Label("Previous Line", systemImage: "arrow.uturn.backward")
                    }
                }
            }
        }
    }

    // MARK: The end

    private func finished(_ run: CueRun, in script: Script) -> some View {
        let missed = run.missed
        return ScrollView {
            VStack(spacing: 6) {
                Image(systemName: missed.isEmpty ? "checkmark.seal.fill" : "flag.checkered")
                    .font(.system(size: 34))
                    .foregroundStyle(missed.isEmpty ? AnyShapeStyle(Theme.go.gradient) : AnyShapeStyle(Theme.accent.gradient))
                Text(missed.isEmpty ? "Word Perfect" : "That's the Run")
                    .font(.headline)
                if let firstTime {
                    Text("\(firstTime.got) of \(counted(firstTime.of, "line")) first time")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !missed.isEmpty {
                    Button("Go Over \(missed.count) Again") { restart(with: missed, reprise: true) }
                        .tint(Theme.again)
                        .primaryGesture()
                }
                Button("Start Over") { restart(with: deck(script), reprise: false) }
                Button("Done") { dismiss() }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Run Lines")
    }

    private func choosePart(_ script: Script) -> some View {
        ScrollView {
            VStack(spacing: 6) {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.accent.gradient)
                Text("Who Are You Playing?").font(.headline)
                Text("Choose your part to run its lines.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                NavigationLink("Choose Part", value: Route.part(script.id))
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Run Lines")
    }

    // MARK: Actions

    private func deck(_ script: Script) -> [CueCard] {
        CueDeck.cards(for: script, mine: script.myCharacterIDs, in: blocks)
    }

    /// Begins the run: the whole play carries on from the card you stopped at, a scene from its top.
    private func start(_ script: Script) {
        let cards = deck(script)
        guard run?.cards != cards || isReprise else { return }
        isReprise = false
        firstTime = nil
        let at = blocks == nil ? model.card(in: script.id) : 0
        run = CueRun(cards: cards, startingAt: at < cards.count ? at : 0)
    }

    private func restart(with cards: [CueCard], reprise: Bool) {
        isReprise = reprise
        if !reprise { firstTime = nil }
        withAnimation(.snappy) { run = CueRun(cards: cards) }
    }

    private func reveal() {
        guard run?.isRevealed == false else { return }
        Haptic.tap.play()
        withAnimation(.smooth(duration: 0.25)) { run?.reveal() }
    }

    private func advance(gotIt: Bool) {
        withAnimation(.snappy(duration: 0.3)) { run?.advance(gotIt: gotIt) }
        guard let run else { return }
        if run.isFinished {
            Haptic.finished.play()
            if firstTime == nil { firstTime = (run.cards.count - run.missed.count, run.cards.count) }
        } else {
            (gotIt ? Haptic.gotIt : .again).play()
        }
        // Next time, carry on from here (or from the top, once through).
        if blocks == nil, !isReprise { model.setCard(run.isFinished ? 0 : run.index, in: scriptID) }
    }
}

/// A cue card: what's said before your line, then your line — hidden until you've tried it.
struct CueCardFace: View {
    let script: Script
    let card: CueCard
    let isRevealed: Bool
    let level: MemoryLevel

    var body: some View {
        let line = script.blocks.first { $0.id == card.lineID }
        let cue = card.cueID.flatMap { id in script.blocks.first { $0.id == id } }
        let me = script.character(line?.characterID)
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if let cue, cue.kind == .dialogue {
                    SpeakerLabel(role: script.character(cue.characterID))
                    Text(Self.tail(of: cue.spokenText))
                        .font(.system(size: 15))
                } else if let cue {
                    Text(Self.tail(of: cue.plainText))
                        .font(.system(size: 14).italic())
                } else {
                    Text(card.scene.localizedCapitalized)
                        .font(.system(size: 12, weight: .semibold))
                    Text("You speak first.")
                        .font(.system(size: 14).italic())
                }
            }
            .foregroundStyle(.secondary)

            if let line {
                VStack(alignment: .leading, spacing: 3) {
                    SpeakerLabel(role: me, isMine: true)
                    if isRevealed {
                        PrintedLine(block: line)
                            .transition(.opacity)
                    } else {
                        MaskedLine(text: line.spokenText, level: level, color: Theme.ink(for: me))
                            .transition(.opacity)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.color(for: me).opacity(isRevealed ? 0.34 : 0.2)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The end of a long cue: what you listen for is its last words.
    static func tail(of text: String, words limit: Int = 28) -> String {
        let words = text.split(separator: " ")
        guard words.count > limit + 4 else { return text }
        return "…" + words.suffix(limit).joined(separator: " ")
    }
}
