#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// The controls under the page: Listen / Perform (and, once you've said who you play, skip to my
/// next line beside it), then speed · previous · play · next · memory.
/// While it's your line, play turns into ✕ · level meter · ✓ (tap the meter, or say “Line!”, for
/// a prompt).
struct RehearsalBar: View {
    @Environment(PhoneModel.self) private var model
    let script: Script
    /// Perform mode needs to know who you are.
    let chooseCharacter: () -> Void

    var body: some View {
        let engine = model.engine
        VStack(spacing: 8) {
            if let hint = engine.hint {
                Bubble(symbol: "lightbulb.fill", tint: .yellow, text: hint)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error = engine.errorMessage {
                Bubble(symbol: "exclamationmark.triangle.fill", tint: .orange, text: error) { engine.clearError() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if engine.phase == .finished {
                Bubble(symbol: "star.fill", tint: .yellow, text: "That's the end. Take a bow!")
                    .transition(.scale.combined(with: .opacity))
            }
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ModePicker(script: script, chooseCharacter: chooseCharacter)
                    // On to your next line, from a couple of lines before it so you hear your cue.
                    // Up here, not among the transport buttons, so play stays in the middle.
                    if !script.myCharacterIDs.isEmpty {
                        Button { engine.skipToMyNextLine(in: script.id) } label: {
                            SkipToMyLineGlyph(size: 20)
                                .frame(width: 44, height: 32)
                                .background(Capsule().fill(.quaternary.opacity(0.6)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip to my next line")
                    }
                }
                HStack(spacing: 0) {
                    SpeedMenu()
                    Spacer(minLength: 4)
                    if !engine.isListening {
                        // Hold to keep stepping back (or forward) line by line.
                        RoundButton(systemImage: "backward.fill", label: "Previous line", repeats: true) { engine.previous(in: script.id) }
                        Spacer(minLength: 4)
                    }
                    CenterControl(script: script)
                    if !engine.isListening {
                        Spacer(minLength: 4)
                        RoundButton(systemImage: "forward.fill", label: "Next line", repeats: true) { engine.next(in: script.id) }
                    }
                    Spacer(minLength: 4)
                    MemoryMenu()
                }
                StatusLine(script: script)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .disabled(script.blocks.isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: engine.phase)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: engine.hint)
        .animation(.easeOut, value: engine.errorMessage)
        .sensoryFeedback(.impact(weight: .light), trigger: engine.isListening) { _, listening in listening }
    }
}

// MARK: - Mode

private struct ModePicker: View {
    @Environment(PhoneModel.self) private var model
    let script: Script
    let chooseCharacter: () -> Void

    var body: some View {
        let engine = model.engine
        Picker("Mode", selection: Binding(get: { engine.mode }, set: { mode in
            engine.mode = mode
            if mode == .perform && script.myCharacterIDs.isEmpty { chooseCharacter() }
        })) {
            ForEach(RehearsalMode.allCases) { mode in
                Label(mode.label, systemImage: mode.symbol).tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }
}

// MARK: - Center control

private struct CenterControl: View {
    @Environment(PhoneModel.self) private var model
    let script: Script

    private var hasPlayableLines: Bool {
        script.blocks.contains { $0.kind == .dialogue || ($0.kind == .direction && model.settings.readStageDirections) }
    }

    var body: some View {
        let engine = model.engine
        Group {
            if engine.isListening {
                HStack(spacing: 14) {
                    Button { engine.skipLine() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .bold))
                            .frame(width: 46, height: 46)
                            .background(Circle().fill(.white.opacity(0.22)))
                    }
                    .accessibilityLabel("Skip this line")

                    Button { engine.requestHint() } label: {
                        MicLevel()
                            .frame(width: 70, height: 46)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Prompt me")
                    .accessibilityHint("Shows the next few words of your line")

                    Button { engine.finishLine() } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .bold))
                            .frame(width: 46, height: 46)
                            .background(Circle().fill(Theme.listening))
                    }
                    .accessibilityLabel("Done with my line")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Capsule().fill(.black.opacity(0.85)))
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            } else {
                let playable = engine.isActive || hasPlayableLines
                Button { engine.togglePlayPause(for: script.id) } label: {
                    ZStack {
                        Circle()
                            .fill(Theme.go.opacity(0.2))
                            .frame(width: 64, height: 64)
                        if engine.phase == .preparing {
                            ProgressView().tint(Theme.go)
                        } else {
                            Image(systemName: engine.isActive ? "pause.fill" : "play.fill")
                                .font(.system(size: 25, weight: .bold))
                                .foregroundStyle(Theme.go)
                                .offset(x: engine.isActive ? 0 : 2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                }
                .buttonStyle(.plain)
                // A script with nothing to speak or perform (empty, or only headings) has nothing to play.
                .disabled(!playable)
                .opacity(playable ? 1 : 0.4)
                .accessibilityLabel(engine.isActive ? "Pause" : "Play")
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .frame(minWidth: 64)
    }
}

/// The microphone's level, in a view of its own: it changes many times a second, and read in
/// `CenterControl` it redrew the ✕ and ✓ buttons with it, so they were slow to take a tap.
private struct MicLevel: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        LevelMeter(level: model.engine.listener.level, bars: 9)
    }
}

// MARK: - Side controls

private struct RoundButton: View {
    var systemImage: String
    var label: String
    /// Held down, the action repeats (at the system's key-repeat pace) until it's let go.
    var repeats = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .accessibilityLabel(label)
    }
}

private struct SpeedMenu: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        @Bindable var settings = model.settings
        Menu {
            Picker("Speed", selection: $settings.playbackRate) {
                ForEach([0.75, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0], id: \.self) { rate in
                    Text(rate == 1 ? "Normal Speed" : String(format: "%g×", rate)).tag(rate)
                }
            }
            Section("Pacing") {
                Picker("Pacing", selection: $settings.pacing) {
                    ForEach(Pacing.allCases) { Text($0.title).tag($0) }
                }
            }
        } label: {
            Text(String(format: "%g×", settings.playbackRate))
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .frame(width: 46, height: 46)
                .background(Circle().fill(.quaternary.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Speed and pacing")
    }
}

private struct MemoryMenu: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        @Bindable var settings = model.settings
        let hiding = settings.memoryLevel != .full
        Menu {
            Picker("Show my lines as", selection: $settings.memoryLevel) {
                ForEach(MemoryLevel.allCases) { level in
                    Label { Text(level.label) } icon: { MemoryLevelGlyph.image(level) }.tag(level)
                }
            }
        } label: {
            MemoryLevelGlyph(level: settings.memoryLevel, size: 22)
                .frame(width: 46, height: 46)
                .background(Circle().fill(hiding ? AnyShapeStyle(Theme.listening.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.6))))
                .foregroundStyle(hiding ? Theme.listening : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show my lines as: \(settings.memoryLevel.label)")
    }
}

// MARK: - Bubbles & status

private struct Bubble: View {
    let symbol: String
    let tint: Color
    let text: String
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout.weight(.medium)).lineLimit(3)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: Capsule())
    }
}

private struct StatusLine: View {
    @Environment(PhoneModel.self) private var model
    let script: Script

    var body: some View {
        let engine = model.engine
        HStack(spacing: 6) {
            switch engine.phase {
            case .speaking:
                if case .character(let id) = engine.speaker, let role = script.character(id) {
                    Circle().fill(Theme.color(for: role)).frame(width: 7, height: 7)
                    Text(role.displayName)
                } else {
                    Text("Narrator")
                }
            case .preparing: Text("Preparing voices…")
            case .listening: Text(engine.listener.recognitionAvailable ? "Your line — I'm listening" : "Your line — tap ✓ when you're done")
            case .gap: Text("Your line (say it along)")
            case .pause: Text("Pause…")
            default:
                if engine.progress.total > 0, engine.isActive || engine.phase == .idle {
                    Text("Line \(min(engine.progress.done + 1, engine.progress.total)) of \(engine.progress.total)")
                }
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(height: 14)
    }
}
#endif
