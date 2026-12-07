#if !os(watchOS)
import SwiftUI
import KokoroVoice
import LineLearnerCore

// MARK: - Getting the voices

/// Kokoro's voices on this device: get them, watch them arrive, or remove them.
struct VoicesDownloadRow: View {
    @Environment(PhoneModel.self) private var model
    /// In Settings there's room to remove them; elsewhere it's only an invitation.
    var canDelete = false
    @State private var confirmingDelete = false

    var body: some View {
        let kokoro = model.kokoro
        switch kokoro.state {
        case .notInstalled, .failed:
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Natural Voices").font(.headline)
                        Text("28 lifelike voices from Kokoro, a different one for each character. Free, and they run on this \(Screen.deviceName): nothing you rehearse leaves it.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "waveform.badge.plus").foregroundStyle(.tint)
                }
                if case .failed(let message) = kokoro.state {
                    Text(message).font(.footnote).foregroundStyle(.red)
                }
                Button { kokoro.install() } label: {
                    Text("Download · \(ByteCountFormatter.string(fromByteCount: kokoro.model.bytes, countStyle: .file))")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 4)
        case .downloading(let done, let total):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Downloading Voices").font(.headline)
                    Spacer()
                    Button("Cancel") { kokoro.cancel() }.buttonStyle(.borderless)
                }
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("\(ByteCountFormatter.string(fromByteCount: done, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)). Keep Greenroom open.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        case .installing:
            HStack(spacing: 12) {
                ProgressView()
                Text("Getting the voices ready…")
            }
        case .installed:
            if canDelete {
                LabeledContent {
                    Button("Remove", role: .destructive) { confirmingDelete = true }
                        .buttonStyle(.borderless)
                } label: {
                    Label {
                        Text("Natural Voices")
                        Text("On this \(Screen.deviceName), and read every script.")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.go)
                    }
                }
                .confirmationDialog("Remove the natural voices?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { Task { await kokoro.delete() } }
                } message: {
                    Text("Scripts will be read by this \(Screen.deviceName)'s built-in voices until you download them again.")
                }
            }
        }
    }
}

// MARK: - Who reads whom

/// The voices of a script's cast, under Your Part: tap a character to audition voices for them.
struct CastVoicesSection: View {
    @Environment(PhoneModel.self) private var model
    let script: Script

    var body: some View {
        if model.voices.hasKokoro {
            Section {
                ForEach(script.castByLines()) { role in
                    NavigationLink {
                        AuditionView(scriptID: script.id, roleID: role.id)
                    } label: {
                        HStack(spacing: 12) {
                            CharacterAvatar(character: role, size: 34)
                            Text(role.displayName)
                            Spacer()
                            Text(model.voices.kokoroVoice(for: role, in: script)?.displayName ?? "")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink {
                    AuditionView(scriptID: script.id, roleID: nil)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "text.quote")
                            .frame(width: 34, height: 34)
                            .foregroundStyle(.secondary)
                        Text("Narrator")
                        Spacer()
                        Text(model.voices.kokoroVoice(narratorOf: script)?.displayName ?? "")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Voices")
            } footer: {
                Text("Each character was given a voice to suit them. Tap one to hear others in their place.")
            }
            Section {
                Button("Cast Everyone Again") { model.recast(script.id) }
            }
        } else {
            Section("Voices") {
                VoicesDownloadRow()
            }
        }
    }
}

/// Auditions for one character (or the narrator): a few voices that suit them, each saying one
/// of their own lines. Tap to hear, choose to cast.
struct AuditionView: View {
    @Environment(PhoneModel.self) private var model
    let scriptID: UUID
    /// Nil for the narrator.
    let roleID: UUID?
    @State private var showingAll = false

    var body: some View {
        if let script = model.library.script(scriptID) {
            let role = roleID.flatMap(script.character)
            let current = role.map { model.voices.kokoroVoice(for: $0, in: script) } ?? model.voices.kokoroVoice(narratorOf: script)
            let line = line(in: script)
            List {
                Group {
                    Section {
                        Text("“\(line)”")
                            .font(.callout.italic())
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("Reading")
                    }
                    Section {
                        ForEach(candidates(in: script, current: current), id: \.voiceID) { voice in
                            row(voice, isCast: voice.voiceID == current?.voiceID, line: line)
                        }
                    } header: {
                        Text(showingAll ? "All Voices" : "Suggested")
                    } footer: {
                        if let role, !showingAll, !role.descriptor.isEmpty {
                            Text("Chosen for: \(role.descriptor).")
                        }
                    }
                    if !showingAll {
                        Section {
                            Button("Show All 28 Voices") { withAnimation { showingAll = true } }
                        }
                    }
                }
                .listRowBackground(model.theme.card)
            }
            .themedList(model.theme)
            .navigationTitle(role?.displayName ?? "Narrator")
            .inlineTitle()
            .onDisappear { model.stopAudition() }
        }
    }

    private func row(_ voice: VoiceSelection, isCast: Bool, line: String) -> some View {
        let playing = model.auditioning == voice
        return HStack(spacing: 12) {
            Button { model.audition(voice, saying: line) } label: {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title)
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "Stop" : "Hear \(voice.displayName)")
            VStack(alignment: .leading, spacing: 2) {
                Text(voice.displayName)
                if let known = KokoroVoices.voice(voice.voiceID) {
                    Text(known.summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isCast {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.go)
                    .accessibilityLabel("Cast")
            } else {
                Button("Choose") { model.setVoice(voice, for: roleID, in: scriptID) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
    }

    /// The line the voices read: one of the character's own, or for the narrator a stage direction.
    private func line(in script: Script) -> String {
        if let roleID, let line = ScriptCasting.auditionLine(for: roleID, in: script) { return line }
        let direction = script.blocks.first { $0.kind == .direction && $0.spokenText.split(separator: " ").count >= 6 }?.spokenText
        return direction ?? "The lights come up slowly on an empty stage."
    }

    private func candidates(in script: Script, current: VoiceSelection?) -> [VoiceSelection] {
        guard let roleID else {
            // The narrator: every voice as it is, the one they have first.
            let all = KokoroVoices.all.sorted { $0.quality > $1.quality }.map {
                VoiceSelection(providerID: KokoroVoices.providerID, voiceID: $0.id, displayName: $0.name)
            }
            let others = all.filter { $0.voiceID != current?.voiceID }
            return [current].compactMap { $0 } + (showingAll ? others : Array(others.prefix(3)))
        }
        var found = model.auditions(for: roleID, in: script, count: showingAll ? KokoroVoices.all.count : 4)
        // A voice cast here for a script that came from a Mac isn't saved in it yet: show it first all the same.
        if let current, !found.contains(where: { $0.voiceID == current.voiceID }) { found.insert(current, at: 0) }
        return found
    }
}
#endif

#if !os(watchOS)
// MARK: - Preparing a whole script

/// Every line of a script made now and kept, so it plays offline and never waits: its progress,
/// and removing it again.
struct PrepareScriptSection: View {
    @Environment(PhoneModel.self) private var model
    let scriptID: UUID

    var body: some View {
        if model.voices.hasKokoro {
            Section {
                if let preparing = model.preparing, preparing.scriptID == scriptID {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Preparing Voices…")
                            Spacer()
                            Button("Stop") { model.stopPreparing() }.buttonStyle(.borderless)
                        }
                        ProgressView(value: Double(preparing.done), total: Double(max(preparing.total, 1)))
                        Text("\(preparing.done) of \(preparing.total) lines. Keep Greenroom open; you can rehearse meanwhile.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    let count = model.preparedCount(of: scriptID)
                    if count.total > 0, count.done == count.total {
                        LabeledContent {
                            Button("Remove", role: .destructive) { model.removePrepared(scriptID) }.buttonStyle(.borderless)
                        } label: {
                            Label {
                                Text("Ready Offline")
                                Text("All \(count.total) lines are made and kept.")
                            } icon: {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.go)
                            }
                        }
                    } else {
                        Button {
                            model.prepare(scriptID)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(count.done == 0 ? "Prepare All Lines" : "Prepare the Rest")
                                Text(count.done == 0 ? "\(count.total) lines" : "\(count.total - count.done) of \(count.total) lines still to make")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(model.preparing != nil || count.total == 0)
                        if count.done > 0 {
                            Button("Remove Prepared Lines", role: .destructive) { model.removePrepared(scriptID) }
                        }
                    }
                }
            } header: {
                Text("Offline")
            } footer: {
                Text("Lines are otherwise made as you rehearse, a few ahead, and the \(Screen.deviceName) may clear them to free space. Prepared lines stay until you remove them.")
            }
        }
    }
}
#endif
