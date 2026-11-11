import SwiftUI
import LineLearnerCore

/// The rehearsal on the iPhone, from your wrist: the line it's on, and its controls. With the
/// phone in a pocket or across the room, this is the page and the play button.
struct RemoteScreen: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        Group {
            if !model.isReachable {
                ContentUnavailableView("iPhone Not in Reach", systemImage: "iphone.slash",
                                       description: Text("Open Greenroom on your iPhone and keep it nearby."))
            } else if model.starting != nil || model.remote == nil {
                ProgressView("Starting on iPhone…")
            } else if let remote = model.remote, let script = model.store.script(remote.scriptID) {
                RemoteFace(script: script, remote: remote, send: model.send)
            } else {
                ContentUnavailableView("Nothing Rehearsing", systemImage: "theatermasks",
                                       description: Text(model.remote?.error ?? "Choose a script, then Listen or Perform."))
            }
        }
        .navigationTitle(model.isReachable ? model.remote?.mode.label ?? "iPhone" : "iPhone")
        .onAppear { model.send(.state) }
        .onChange(of: yourTurn) { _, line in
            if line != nil { Haptic.yourTurn.play() }
        }
    }

    /// The line the phone is waiting for you to say, if it is.
    private var yourTurn: UUID? {
        guard let remote = model.remote, remote.phase == .listening else { return nil }
        return remote.blockID
    }
}

/// A rehearsal on this watch: the line it's on, in the cast's voices through the speaker (or
/// your headphones), and the microphone listening for when you've said yours.
struct PlayerScreen: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        let state = model.local.state
        Group {
            if let script = model.rehearsingHere {
                RemoteFace(script: script, remote: state, level: model.local.level) { model.local.perform($0) }
            } else {
                ContentUnavailableView("Nothing Rehearsing", systemImage: "theatermasks",
                                       description: Text(state.error ?? "Choose a script, then Listen or Perform."))
            }
        }
        .navigationTitle(state.mode.label)
        // Walking away from it shouldn't leave it talking to itself.
        .onDisappear { model.local.rest() }
        .onChange(of: state.phase == .listening ? state.blockID : nil) { _, line in
            if line != nil { Haptic.yourTurn.play() }
        }
        .onChange(of: state.phase == .finished) { _, finished in
            if finished { Haptic.finished.play() }
        }
    }
}

/// What the watch shows while there's a rehearsal to control: the phone's, or its own.
struct RemoteFace: View {
    let script: Script
    let remote: RemoteState
    /// The rehearsal is on this watch: how loud its voices are, or yours (0...1).
    var level: Double?
    let send: (RemoteCommand) -> Void

    private var block: Block? { remote.blockID.flatMap { id in script.blocks.first { $0.id == id } } }
    private var isMine: Bool { block.map { script.isSpoken(by: script.myCharacterIDs, block: $0) } ?? false }
    /// You're saying (or have just said) your line: the controls are about it.
    private var isPerformingLine: Bool { remote.mode == .perform && remote.isYourLine }

    var body: some View {
        ScrollView {
            page
        }
        .safeAreaInset(edge: .bottom, spacing: 4) {
            controls
        }
        .toolbar {
            ToolbarItem(placement: .trailingBar) {
                let other: RehearsalMode = remote.mode == .listen ? .perform : .listen
                Button { send(.setMode(other)) } label: {
                    Image(systemName: other.symbol)
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Switch to \(other.label)")
                .disabled(other == .perform && script.myCharacterIDs.isEmpty)
            }
        }
    }

    /// The line the rehearsal is on, and anything to say about it.
    var page: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = remote.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            status
            line
            if let message = remote.message, remote.isYourLine {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .animation(.smooth(duration: 0.2), value: remote.blockID)
    }

    /// How far through, and the buttons: the transport, or while it's your line, what to do about it.
    var controls: some View {
        VStack(spacing: 6) {
            if remote.total > 0 {
                let color = isPerformingLine ? Theme.go : Theme.accent
                Capsule().fill(color.opacity(0.25))
                    .frame(height: 3)
                    .overlay(alignment: .leading) {
                        GeometryReader { bar in
                            Capsule().fill(color)
                                .frame(width: bar.size.width * Double(min(remote.done, remote.total)) / Double(remote.total))
                        }
                    }
                    .animation(.smooth, value: remote.done)
                    .accessibilityElement()
                    .accessibilityLabel("\(remote.done) of \(remote.total) lines")
            }
            buttons
        }
        .padding(.horizontal, 4)
    }

    /// What's happening, when it isn't simply someone speaking.
    @ViewBuilder private var status: some View {
        if remote.phase == .listening {
            HStack(spacing: 5) {
                // On this watch the meter shows it's listening.
                Label(remote.hearsYou && level == nil ? "Your line — listening" : "Your line", systemImage: "mic.fill")
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                if let level { LevelMeter(level: level) }
            }
            .foregroundStyle(Theme.go)
        } else if remote.phase == .preparing {
            Label("Getting ready", systemImage: "hourglass")
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var line: some View {
        if remote.phase == .finished {
            VStack(alignment: .leading, spacing: 2) {
                Text("The End").font(.system(.title3, design: .serif).weight(.bold))
                Text("Press play to go again.").font(.footnote).foregroundStyle(.secondary)
            }
        } else if let block {
            switch block.kind {
            case .sceneHeading, .transition:
                Text(block.plainText.localizedCapitalized)
                    .font(.system(.headline, design: .serif))
            case .direction:
                Text(block.plainText)
                    .font(.system(size: 15).italic())
                    .foregroundStyle(.secondary)
            case .dialogue:
                let role = script.character(block.characterID)
                HStack(spacing: 5) {
                    SpeakerLabel(role: role, isMine: isMine)
                    if let level, remote.phase == .speaking { LevelMeter(level: level).foregroundStyle(Theme.ink(for: role)) }
                }
                if isMine, remote.mode == .perform {
                    let words = LineMatcher(line: block.spokenText).expected.count
                    MaskedLine(text: block.spokenText, reached: remote.phase == .reviewing ? words : remote.reached ?? 0,
                               hint: remote.hintRange, level: remote.memory, color: Theme.ink(for: role))
                } else {
                    PrintedLine(block: block)
                }
            }
        } else {
            Text(script.title).font(.system(.headline, design: .serif))
            Text("Ready when you are.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 0) {
            if isPerformingLine {
                RoundButton(label: "Skip this line", symbol: "forward.end.fill") { send(.skip) }
                Spacer(minLength: 0)
                RoundButton(label: "Give me a hint", symbol: "lightbulb.fill", color: .yellow) { send(.hint) }
                Spacer(minLength: 0)
                RoundButton(label: "I've said it", symbol: "checkmark", color: Theme.go, size: 50, isProminent: true) { send(.done) }
                    .primaryGesture()
            } else {
                RoundButton(label: "Previous line", symbol: "backward.fill") { send(.previous) }
                Spacer(minLength: 0)
                RoundButton(label: remote.isActive ? "Pause" : "Play", symbol: remote.isActive ? "pause.fill" : "play.fill",
                            color: Theme.accent, size: 50, isProminent: true) { send(.playPause) }
                    .primaryGesture()
                Spacer(minLength: 0)
                RoundButton(label: "Next line", symbol: "forward.fill") { send(.next) }
            }
        }
        .padding(.horizontal, 6)
    }
}

/// A few bars that rise with a voice: someone's speaking, or the watch can hear you.
struct LevelMeter: View {
    let level: Double

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { bar in
                // The middle bars reach highest, like a voice's shape.
                let reach = [0.55, 1, 0.8, 0.45][bar]
                Capsule().frame(width: 2.5, height: 3 + 9 * reach * min(1, level * 1.4))
            }
        }
        .frame(height: 12)
        .animation(.linear(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}
