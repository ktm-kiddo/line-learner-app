import SwiftUI
import LineLearnerCore

/// The floating control bar: mode pill on top, transport capsule below.
/// While the actor is speaking, the play button morphs into  ✕ · level meter · ✓.
struct RehearsalBar: View {
    @Environment(AppModel.self) private var model
    let script: Script
    @Namespace private var glass

    var body: some View {
        let engine = model.engine
        VStack(spacing: 10) {
            if let above = model.currentLineIsAbove {
                CurrentLineButton(edge: above ? .top : .bottom) { model.scrollTarget = engine.currentBlockID }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            if let hint = engine.hint {
                HintBubble(text: hint)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error = engine.errorMessage {
                ErrorBubble(text: error) { engine.clearError() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if engine.phase == .finished {
                FinishedBubble()
                    .transition(.scale.combined(with: .opacity))
            }

            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 10) {
                    ModeSwitch()
                    transport
                }
            }
            StatusLine(script: script)
        }
        .padding(.bottom, 18)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: engine.phase)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: engine.hint)
        .animation(.easeOut, value: engine.errorMessage)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.currentLineIsAbove)
    }

    private var transport: some View {
        let engine = model.engine
        return HStack(spacing: 22) {
            CharacterPicker(script: script)
            SpeedMenu()
            CenterControl(script: script)
            MemoryMenu()
            OptionsButton()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: Capsule())
        .glassEffectID("transport", in: glass)
        // Skip to my next line sits just outside the capsule, on its own: inside, it would push
        // play off the middle.
        .overlay(alignment: .trailing) {
            SkipToMyLineButton(script: script)
                .alignmentGuide(.trailing) { $0[.leading] - 12 }
        }
        .disabled(script.blocks.isEmpty)
        .onChange(of: engine.mode) { _, _ in model.revealed = [] }
    }
}

// MARK: - Mode switch

private struct ModeSwitch: View {
    @Environment(AppModel.self) private var model
    @Namespace private var pill

    var body: some View {
        let engine = model.engine
        HStack(spacing: 4) {
            ForEach(RehearsalMode.allCases) { mode in
                let selected = engine.mode == mode
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { engine.mode = mode }
                } label: {
                    Label(mode.label, systemImage: mode.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background {
                            if selected {
                                Capsule().fill(.black.opacity(0.88)).matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(mode == .listen ? "Hear the whole scene read aloud (⌘1)" : "Say your own lines; the cast waits for you (⌘2)")
            }
        }
        .padding(4)
        .glassEffect(.regular, in: Capsule())
    }
}

// MARK: - Center control

private struct CenterControl: View {
    @Environment(AppModel.self) private var model
    let script: Script

    private var hasPlayableLines: Bool {
        script.blocks.contains { $0.kind == .dialogue || ($0.kind == .direction && model.settings.readStageDirections) }
    }

    var body: some View {
        let engine = model.engine
        Group {
            if engine.isListening {
                HStack(spacing: 12) {
                    Button { engine.skipLine() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(.white.opacity(0.22)))
                    }
                    .buttonStyle(.plain)
                    .help("Skip this line (Esc)")

                    Button { engine.requestHint() } label: {
                        MicLevel()
                            .frame(width: 70)
                    }
                    .buttonStyle(.plain)
                    .help("Stuck? Click for a prompt, or say “Line!” (H)")
                    .accessibilityLabel("Prompt me")
                    .accessibilityHint("Shows the next few words of your line")

                    Button { engine.finishLine() } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Theme.listening))
                    }
                    .buttonStyle(.plain)
                    .help("Done with my line (Return)")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Capsule().fill(.black.opacity(0.85)))
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            } else {
                Button { engine.togglePlayPause(for: script.id) } label: {
                    ZStack {
                        Circle()
                            .fill(Theme.go.opacity(0.2))
                            .frame(width: 58, height: 58)
                        if engine.phase == .preparing {
                            ProgressView().controlSize(.small).tint(Theme.go)
                        } else {
                            Image(systemName: engine.isActive ? "pause.fill" : "play.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(Theme.go)
                                .offset(x: engine.isActive ? 0 : 2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                }
                .buttonStyle(.plain)
                // A script with nothing to speak or perform (empty, or only headings) has nothing to play.
                .disabled(!engine.isActive && !hasPlayableLines)
                .opacity(!engine.isActive && !hasPlayableLines ? 0.4 : 1)
                .help(!engine.isActive && !hasPlayableLines ? "Nothing to play yet: add some lines" : engine.isActive ? "Pause (Space)" : "Play (Space)")
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .frame(minWidth: 58)
    }
}

// MARK: - Side controls

/// On to your next line, from a couple of lines before it so you hear your cue.
/// The microphone's level, in a view of its own: it changes many times a second, and read in
/// `CenterControl` it redrew the buttons around it with it.
private struct MicLevel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        LevelMeter(level: model.engine.listener.level, bars: 9)
    }
}

private struct SkipToMyLineButton: View {
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        let nobody = script.myCharacterIDs.isEmpty
        Button { model.engine.skipToMyNextLine(in: script.id) } label: {
            SkipToMyLineGlyph(size: 22)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .disabled(nobody)
        .opacity(nobody ? 0.5 : 1)
        .help(nobody ? "Choose who you're playing to skip to your lines"
                     : "Skip to my next line, starting a couple of lines before it (→)")
        .accessibilityLabel("Skip to my next line")
    }
}

private struct CharacterPicker: View {
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        let mine = script.characters.filter { script.myCharacterIDs.contains($0.id) }
        Menu {
            Section("I'm playing…") {
                ForEach(script.characters.filter(\.isIndividual)) { role in
                    Toggle(isOn: Binding(get: { script.myCharacterIDs.contains(role.id) }, set: { _ in model.toggleMe(role.id) })) {
                        Text("\(role.displayName)  ·  \(counted(script.lineCount(for: role.id), "line"))")
                    }
                }
            }
            if !mine.isEmpty {
                Button("Nobody — just listen") {
                    model.update { $0.myCharacterIDs = [] }
                    // Perform mode needs someone to play; with nobody, it's Listen.
                    if model.engine.mode == .perform { model.engine.mode = .listen } else { model.engine.replan() }
                }
            }
        } label: {
            ZStack {
                if let first = mine.first {
                    CharacterAvatar(character: first, size: 40)
                    if mine.count > 1 {
                        Text("+\(mine.count - 1)")
                            .font(.system(size: 10, weight: .bold))
                            .padding(3)
                            .background(Circle().fill(.black))
                            .foregroundStyle(.white)
                            .offset(x: 15, y: -15)
                    }
                } else {
                    Image(systemName: "person.fill.questionmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.quaternary.opacity(0.6)))
                }
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Choose who you're playing")
    }
}

private struct SpeedMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var settings = model.settings
        Menu {
            Picker("Speed", selection: $settings.playbackRate) {
                ForEach([0.75, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0], id: \.self) { rate in
                    Text(rate == 1 ? "Normal" : String(format: "%g×", rate)).tag(rate)
                }
            }
            .pickerStyle(.inline)
            Picker("Pacing", selection: $settings.pacing) {
                ForEach(Pacing.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text(String(format: "%g×", settings.playbackRate))
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .frame(width: 40, height: 40)
                .background(Circle().fill(.quaternary.opacity(0.6)))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Speed and pacing")
    }
}

private struct MemoryMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var settings = model.settings
        Menu {
            Picker("Show my lines as", selection: $settings.memoryLevel) {
                ForEach(MemoryLevel.allCases) { level in
                    Label { Text(level.label) } icon: { MemoryLevelGlyph.image(level, size: 16) }.tag(level)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            MemoryLevelGlyph(level: settings.memoryLevel)
                .frame(width: 40, height: 40)
                .background(Circle().fill(settings.memoryLevel == .full ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(Theme.listening.opacity(0.18))))
                .foregroundStyle(settings.memoryLevel == .full ? Color.primary : Theme.listening)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help("How much of your line to show: \(settings.memoryLevel.label)")
    }
}

private struct OptionsButton: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false
    var body: some View {
        CircleButton(systemImage: "slider.horizontal.3", help: "Rehearsal options") { showing.toggle() }
            .popover(isPresented: $showing, arrowEdge: .top) { RehearsalOptionsView().frame(width: 340) }
    }
}

/// What changes from one run to the next. Everything you set once is in Settings.
struct RehearsalOptionsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var settings = model.settings
        @Bindable var engine = model.engine
        Form {
            Section {
                Toggle(isOn: $engine.cueDrill) {
                    Text("Cue drill")
                    Text("In Perform, hear only the end of the line before each of yours.")
                }
                Toggle(isOn: $engine.silenceMyLines) {
                    Text("Leave gaps for my lines")
                    Text("In Listen, your lines are silent so you can say them along.")
                }
            }
            SettingsLink { Text("All Settings…") }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Bubbles & status

/// Appears when you've scrolled away from the line the rehearsal is on; the arrow points to it.
private struct CurrentLineButton: View {
    let edge: VerticalEdge
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Current Line", systemImage: edge == .top ? "arrow.up" : "arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .help("Scroll back to the line the rehearsal is on")
    }
}

private struct HintBubble: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
            Text(text).font(.system(size: 16, weight: .medium))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: Capsule())
    }
}

private struct ErrorBubble: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout).lineLimit(3)
            Button(action: dismiss) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(maxWidth: 560)
        .glassEffect(.regular.tint(.orange.opacity(0.15)), in: Capsule())
    }
}

private struct FinishedBubble: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "star.fill").foregroundStyle(.yellow)
            Text("That's the end. Take a bow!").font(.headline)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .glassEffect(.regular.tint(Theme.go.opacity(0.18)), in: Capsule())
    }
}

private struct StatusLine: View {
    @Environment(AppModel.self) private var model
    let script: Script
    var body: some View {
        let engine = model.engine
        HStack(spacing: 6) {
            switch engine.phase {
            case .speaking:
                if case .character(let id) = engine.speaker, let role = script.character(id) {
                    Circle().fill(Theme.color(for: role)).frame(width: 7, height: 7)
                    Text("\(role.displayName) · \(role.voice?.displayName ?? "Default voice")")
                } else {
                    Text("Narrator")
                }
            case .preparing: Text("Preparing voices…")
            case .listening: Text(engine.listener.recognitionAvailable ? "Your line — I'm listening" : "Your line — press Return when done")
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
