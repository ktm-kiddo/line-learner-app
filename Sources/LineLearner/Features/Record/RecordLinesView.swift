import SwiftUI
import LineLearnerCore

/// Which lines a recording session steps through, and where it starts.
struct RecordingSession: Identifiable, Equatable {
    let id = UUID()
    var scriptID: UUID
    var startBlockID: UUID?
    /// Whose lines: a character, or nil for the stage directions the narrator reads.
    var speakerID: UUID?
}

/// Records your own takes of lines, one after another, to play in place of a synthesised voice.
/// Space records and stops; ← → move between lines.
struct RecordLinesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: RecordingSession

    @State private var speakerID: UUID?
    @State private var index = 0
    @State private var recorder = LineRecorder()
    @State private var advance = true
    @State private var message: String?
    @State private var playing = false
    @State private var started = false
    /// The speaker was just set when opening; don't treat that as picking someone else.
    @State private var keepIndex = false

    private var script: Script? { model.store.script(session.scriptID) }

    /// The lines being recorded: every spoken line of the chosen speaker, in script order.
    private func lines(in script: Script) -> [Block] {
        script.blocks.filter { block in
            guard model.voices.recordingRequest(forBlock: block) != nil else { return false }
            return speakerID.map { block.kind == .dialogue && block.characterID == $0 } ?? (block.kind == .direction)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let script {
                let lines = lines(in: script)
                header(script, lines: lines)
                if lines.isEmpty {
                    ContentUnavailableView("No lines to record", systemImage: "mic.slash",
                                           description: Text(speakerID == nil ? "This script has no stage directions to read." : "This character has no lines."))
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    let i = min(index, lines.count - 1)
                    card(lines[i], in: script)
                    controls(lines, at: i)
                }
            }
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.warning)
            }
            HStack {
                Text("Takes play in place of the voice, everywhere: rehearsals, exports and shared scripts. Change a line's words and it goes back to the voice until you record it again.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 600)
        .onAppear {
            guard !started else { return }
            started = true
            model.engine.pause() // one thing on the microphone at a time
            let script = self.script
            let start = session.startBlockID.flatMap { id in script?.blocks.first { $0.id == id } }
            let speaker = start.map { $0.kind == .dialogue ? $0.characterID : nil } ?? session.speakerID
            keepIndex = speaker != speakerID
            speakerID = speaker
            if let script, let start, let found = lines(in: script).firstIndex(where: { $0.id == start.id }) { index = found }
        }
        .onDisappear {
            recorder.cancel()
            model.previewPlayer.stop()
        }
    }

    // MARK: Parts

    private func header(_ script: Script, lines: [Block]) -> some View {
        let recorded = lines.filter { model.voices.recording(forBlock: $0) != nil }.count
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Record Lines").font(.title2.bold())
                Text(lines.isEmpty ? " " : "Line \(min(index, lines.count - 1) + 1) of \(lines.count) · \(recorded) recorded")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Lines for", selection: $speakerID) {
                ForEach(script.characters.filter { script.lineCount(for: $0.id) > 0 }) { role in
                    Text(role.displayName).tag(UUID?.some(role.id))
                }
                Divider()
                Text("Stage directions (narrator)").tag(UUID?.none)
            }
            .fixedSize()
            .disabled(recorder.isRecording)
            .onChange(of: speakerID) { _, _ in
                if keepIndex { keepIndex = false } else { index = 0 }
            }
        }
    }

    private func card(_ block: Block, in script: Script) -> some View {
        let role = script.character(block.characterID)
        let take = model.voices.recording(forBlock: block)
        let previous = script.index(ofBlock: block.id).flatMap { i in
            script.blocks[..<i].last { $0.kind == .dialogue || $0.kind == .direction }
        }
        return VStack(alignment: .leading, spacing: 12) {
            if let previous {
                // The cue, so the take answers it naturally.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(script.character(previous.characterID)?.displayName ?? "Direction")
                        .font(.caption.weight(.semibold))
                    Text(previous.plainText).lineLimit(2)
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(role?.displayName ?? "Narrator")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(role.map { Theme.color(for: $0) } ?? .secondary)
                Text(block.plainText)
                    .font(.system(size: 20, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill((role.map { Theme.color(for: $0) } ?? .gray).opacity(0.12)))
            HStack(spacing: 10) {
                if take != nil {
                    Label("Recorded", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.go)
                    Button(playing ? "Stop" : "Play Take", systemImage: playing ? "stop.fill" : "play.fill") { togglePlay(take) }
                        .disabled(recorder.isRecording)
                    Button("Remove", systemImage: "trash") {
                        if let request = model.voices.recordingRequest(forBlock: block) { model.voices.deleteRecording(for: request) }
                    }
                    .disabled(recorder.isRecording)
                    .help("Go back to \(role?.voice?.displayName ?? "the voice") for this line")
                } else {
                    Label("Not recorded: plays as \(voiceName(role, script: script))", systemImage: "waveform")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .labelStyle(.titleAndIcon)
        }
    }

    private func controls(_ lines: [Block], at i: Int) -> some View {
        HStack(spacing: 14) {
            Button { index = max(0, i - 1) } label: { Label("Previous", systemImage: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(i == 0 || recorder.isRecording)
            Spacer()
            if recorder.isRecording {
                LevelMeter(level: recorder.level, color: .red).frame(width: 90)
                Text(String(format: "%.1f s", recorder.elapsed)).monospacedDigit().foregroundStyle(.secondary)
            }
            Button { toggleRecording(lines[i], isLast: i == lines.count - 1) } label: {
                Label(recorder.isRecording ? "Stop" : "Record", systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                    .frame(minWidth: 90)
            }
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .help("Space starts and stops recording")
            Spacer()
            Toggle("Then next line", isOn: $advance).toggleStyle(.checkbox).fixedSize()
            Button { index = min(lines.count - 1, i + 1) } label: { Label("Next", systemImage: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(i >= lines.count - 1 || recorder.isRecording)
        }
    }

    // MARK: Actions

    private func toggleRecording(_ block: Block, isLast: Bool) {
        message = nil
        if recorder.isRecording {
            guard let take = recorder.stop() else { message = "That take was too short, so it wasn't kept."; return }
            guard let request = model.voices.recordingRequest(forBlock: block) else { return }
            do {
                try model.voices.saveRecording(take, for: request)
                if advance && !isLast { index += 1 }
            } catch {
                message = "Couldn't save the take: \(error.localizedDescription)"
            }
            return
        }
        model.previewPlayer.stop()
        playing = false
        Task {
            guard await Microphone.requestAccess() else {
                message = "Line Learner can't use the microphone. Allow it in System Settings › Privacy & Security › Microphone."
                return
            }
            do { try recorder.start() } catch { message = error.localizedDescription }
        }
    }

    private func togglePlay(_ take: URL?) {
        if playing { model.previewPlayer.stop(); playing = false; return }
        guard let take else { return }
        playing = true
        model.previewPlayer.trimSilence = model.settings.trimSilence
        Task {
            try? await model.previewPlayer.play([take])
            playing = false
        }
    }

    private func voiceName(_ role: Role?, script: Script) -> String {
        guard let role else { return script.narrator?.displayName ?? "the narrator" }
        return role.voice?.displayName ?? "its voice"
    }
}
