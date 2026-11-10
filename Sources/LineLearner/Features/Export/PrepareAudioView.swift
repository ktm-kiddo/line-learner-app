import SwiftUI
import LineLearnerCore

/// Everything about a script's rendered audio: what's saved on this Mac, who it belongs to,
/// rendering the rest in one go (with a cost estimate), and deleting it.
struct PrepareAudioView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let script: Script
    @State private var summary: AudioPreparer.Summary?
    @State private var confirmDelete = false

    var body: some View {
        let preparer = model.preparer
        let job = preparer.job?.scriptID == script.id ? preparer.job : nil
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: summary?.isComplete == true ? "checkmark.circle.fill" : "waveform.badge.plus")
                    .font(.system(size: 26))
                    .foregroundStyle(summary?.isComplete == true ? Theme.go : Theme.color(forIndex: 0))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Script Audio").font(.title2.bold())
                    Text(headline).font(.callout).foregroundStyle(.secondary)
                }
            }

            if let summary {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(summary.cached) of \(summary.total) lines saved on this Mac").font(.callout.weight(.medium))
                        Spacer()
                        Text(summary.bytesOnDisk > 0 ? fileSize(summary.bytesOnDisk) : "—")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.1))
                            Capsule().fill(Theme.go.gradient)
                                .frame(width: g.size.width * Double(summary.cached) / Double(max(1, summary.total)))
                        }
                    }
                    .frame(height: 6)
                }

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(summary.bySpeaker) { speaker in SpeakerAudioRow(script: script, speaker: speaker) }
                    }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)

                if !summary.isComplete {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            Text("To render").foregroundStyle(.secondary)
                            Text("\(summary.missing.count) lines with \(summary.providers.joined(separator: ", "))")
                        }
                        GridRow {
                            Text("Estimated cost").foregroundStyle(.secondary)
                            Text(costText(summary))
                        }
                    }
                    .font(.callout)
                }
            }

            if let job {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(job.done), total: Double(max(1, job.total)))
                    HStack {
                        Text(job.finished ? "Done: \(job.done - job.failed) of \(job.total) rendered" : "Rendering \(job.done) of \(job.total)…")
                        if job.failed > 0 { Text("· \(job.failed) failed").foregroundStyle(.orange) }
                    }
                    .font(.callout)
                    if let error = job.firstError {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).lineLimit(3)
                    }
                }
            }

            Text("Saved audio plays instantly and offline, and cloud voices are only paid for once. Changing a voice or editing a line renders just that audio again. Reading stage directions aloud is set in Settings → Rehearsal.")
                .font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)

            let busyElsewhere = preparer.isRunning && preparer.job?.scriptID != script.id
            if busyElsewhere, let other = preparer.job {
                Label("Rendering audio for another script (\(other.done) of \(other.total)). This one can start when it's done.", systemImage: "hourglass")
                    .font(.callout).foregroundStyle(.secondary)
            }

            HStack {
                if let summary, summary.cached > 0, !preparer.isRunning {
                    Button("Delete Audio…", role: .destructive) { confirmDelete = true }
                }
                Spacer()
                if preparer.isRunning && !busyElsewhere {
                    Button("Stop") { preparer.cancel() }
                    // Keeps rendering; the toolbar button shows progress.
                    Button("Hide") { dismiss() }.keyboardShortcut(.cancelAction)
                } else if busyElsewhere {
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Close") { preparer.dismiss(); dismiss() }.keyboardShortcut(.cancelAction)
                    if let summary, !summary.isComplete {
                        Button("Render \(summary.missing.count) Lines") { preparer.start(summary.missing, scriptID: script.id) }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear(perform: refresh)
        .onChange(of: job?.done) { refresh() }
        .onChange(of: model.voices.cacheBytes) { refresh() }
        .confirmationDialog("Delete this script's saved audio?", isPresented: $confirmDelete) {
            Button("Delete \(summary.map { fileSize($0.bytesOnDisk) } ?? "Audio")", role: .destructive) {
                if let summary { model.voices.deleteAudio(for: summary.all) }
                refresh()
            }
        } message: {
            Text(hasCloudVoices ? "Lines will be rendered again when they're next played, and cloud voices will be charged again." : "Lines will be rendered again when they're next played.")
        }
    }

    private var headline: String {
        guard let summary else { return "" }
        if summary.isComplete { return "Every line is saved on this Mac. Rehearsals work offline." }
        if summary.cached == 0 { return "Render every line now, so rehearsals start instantly and work offline." }
        return "\(summary.missing.count) lines still need rendering before this script works offline."
    }

    private var hasCloudVoices: Bool {
        summary?.all.contains { !$0.isOnDevice } ?? false
    }

    private func refresh() {
        summary = model.preparer.summary(for: script, settings: model.settings)
    }

    private func costText(_ s: AudioPreparer.Summary) -> String {
        guard let cost = s.estimatedCost, cost > 0 else { return "Free (on-device voices)" }
        return estimatedDollars(cost)
    }
}

private struct SpeakerAudioRow: View {
    let script: Script
    let speaker: AudioPreparer.SpeakerAudio

    var body: some View {
        let role = speaker.id.flatMap { script.character($0) }
        HStack(spacing: 10) {
            if let role {
                CharacterAvatar(character: role, size: 22)
            } else {
                Image(systemName: "text.book.closed").frame(width: 22, height: 22).foregroundStyle(.secondary)
            }
            Text(role?.displayName ?? "Narrator").font(.callout.weight(.medium))
            Text(speaker.voices.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text("\(speaker.ready)/\(speaker.total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Image(systemName: speaker.ready == speaker.total ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(speaker.ready == speaker.total ? Theme.go : .secondary)
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
    }
}

/// Toolbar button showing whether the script's audio is saved; opens Script Audio.
struct AudioReadinessButton: View {
    @Environment(AppModel.self) private var model
    let script: Script
    @State private var ready: (cached: Int, total: Int)?

    var body: some View {
        let preparer = model.preparer
        let running = preparer.isRunning && preparer.job?.scriptID == script.id
        Button { model.showPrepareAudio = true } label: {
            if running, let job = preparer.job {
                Label("\(job.done)/\(job.total)", systemImage: "waveform")
            } else if let ready, ready.total > 0, ready.cached == ready.total {
                Label("Audio Ready", systemImage: "checkmark.circle")
            } else if let ready, ready.cached > 0 {
                Label("Audio \(ready.cached)/\(ready.total)", systemImage: "waveform.badge.plus")
            } else {
                Label("Prepare Audio", systemImage: "waveform.badge.plus")
            }
        }
        .help(helpText)
        .task(id: refreshKey) {
            let s = model.preparer.summary(for: script, settings: model.settings)
            ready = (s.cached, s.total)
        }
    }

    private var helpText: String {
        guard let ready else { return "Render every line's audio in advance" }
        return ready.cached == ready.total ? "Every line is saved on this Mac" : "\(ready.cached) of \(ready.total) lines saved on this Mac"
    }

    /// Recount when the script's voices or lines change, or audio is rendered or deleted.
    private var refreshKey: Int {
        var h = Hasher()
        h.combine(script.id)
        h.combine(script.blocks)
        // Everything that changes which clips a line needs: voices, and the character details and
        // notes that shape instruction-following voices.
        for role in script.characters { h.combine(role.voice); h.combine(role.descriptor); h.combine(role.gender); h.combine(role.age) }
        h.combine(script.narrator)
        h.combine(model.voices.cacheBytes)
        h.combine(model.preparer.job?.done)
        h.combine(model.settings.readStageDirections)
        h.combine(model.settings.readSceneHeadings)
        h.combine(model.settings.cueWords)
        return h.finalize()
    }
}
