import AppKit
import SwiftUI
import LineLearnerCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: Int

    init(tab: Int = 0) {
        _tab = State(initialValue: tab)
    }

    /// Tab numbers, also used to open Settings on a tab (`AppModel.settingsTab`).
    static let rehearsalTab = 0, voicesTab = 1, storageTab = 2, themeTab = 3, supportTab = 4
    static let allTabs = [rehearsalTab, voicesTab, storageTab, themeTab, supportTab]

    var body: some View {
        TabView(selection: $tab) {
            Tab("Rehearsal", systemImage: "theatermasks", value: Self.rehearsalTab) { RehearsalSettings() }
            Tab("Voices", systemImage: "waveform", value: Self.voicesTab) { VoiceSettings() }
            Tab("Storage", systemImage: "externaldrive", value: Self.storageTab) { Form { SavedAudioSection() }.formStyle(.grouped) }
            Tab("Theme", systemImage: "paintpalette", value: Self.themeTab) { ThemeSettings { tab = Self.supportTab } }
            // Last, like the Support button at the bottom of the iPhone's Settings.
            Tab("Support", systemImage: "heart.fill", value: Self.supportTab) { SupporterSettings() }
        }
        .frame(width: 600, height: 560)
        .onAppear { if let wanted = model.settingsTab { tab = wanted; model.settingsTab = nil } }
        .onChange(of: model.settingsTab) { _, wanted in if let wanted { tab = wanted; model.settingsTab = nil } }
    }
}

// MARK: - Rehearsal

/// The few choices about how a rehearsal runs. Speed, and how much of your line shows, are on
/// the rehearsal bar, where you change them as you go.
private struct RehearsalSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var s = model.settings
        Form {
            Section {
                Picker("Pacing", selection: $s.pacing) {
                    ForEach(Pacing.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(s.pacing.summary)
            }
            Section("Read aloud") {
                Toggle("Stage directions", isOn: $s.readStageDirections)
                    .onChange(of: s.readStageDirections) { model.engine.replan() }
                Toggle("Scene headings", isOn: $s.readSceneHeadings)
                    .onChange(of: s.readSceneHeadings) { model.engine.replan() }
            }
            Section {
                Picker("When I get a line wrong", selection: $s.mistakeHelp) {
                    ForEach(MistakeHelp.allCases) { Text($0.label).tag($0) }
                }
                Toggle(isOn: $s.promptWhenStuck) {
                    Text("Prompt me when I'm stuck")
                    Text("Shows your next few words after a few seconds of silence. Saying “Line!” always does.")
                }
                Toggle("Chime when it's my turn", isOn: $s.playChime)
                Picker(selection: $s.recognitionLocale) {
                    ForEach(Self.locales, id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                } label: {
                    Text("Language I'm speaking")
                    Text("Your voice is turned into text on this Mac and never leaves it.")
                }
            } header: {
                Text("Perform mode")
            }
            Section {
                LabeledContent("Script text size") {
                    HStack(spacing: 8) {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: $s.textScale, in: 0.75...1.5, step: 0.05)
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    static var locales: [String] {
        let ids = ["en-US", "en-GB", "en-AU", "en-CA", "en-IN", "es-ES", "es-MX", "fr-FR", "de-DE", "it-IT", "pt-BR", "ja-JP", "zh-CN", "ko-KR", "nl-NL"]
        let current = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        return ids.contains(current) ? ids : [current] + ids
    }
}

/// What rendered audio is saved on this Mac, per script, with ways to free space.
struct SavedAudioSection: View {
    @Environment(AppModel.self) private var model
    typealias ScriptAudio = (id: UUID, title: String, bytes: Int64, ready: Int, total: Int)
    /// The last figures worked out, and what they were worked out from: switching back to the tab
    /// shows them at once instead of going through every line of every script again.
    private static var last: (key: String, perScript: [ScriptAudio], unused: [URL])?
    @State private var perScript: [ScriptAudio] = SavedAudioSection.last?.perScript ?? []
    @State private var unused: [URL] = SavedAudioSection.last?.unused ?? []
    @State private var confirmAll = false
    @State private var confirmScript: UUID?

    var body: some View {
        Section {
            LabeledContent("Total on this Mac") {
                Text(fileSize(model.voices.cacheBytes)).monospacedDigit()
            }
            ForEach(perScript, id: \.id) { item in
                LabeledContent {
                    HStack(spacing: 10) {
                        Text(item.bytes > 0 ? fileSize(item.bytes) : "—").monospacedDigit()
                        Button("Delete…", role: .destructive) { confirmScript = item.id }
                            .disabled(item.bytes == 0)
                    }
                } label: {
                    Text(item.title)
                    Text("\(item.ready) of \(item.total) lines saved")
                }
            }
            LabeledContent {
                Button("Remove") {
                    for url in unused { try? FileManager.default.removeItem(at: url) }
                    model.voices.refreshCacheSize()
                }
                .disabled(unused.isEmpty)
            } label: {
                Text("Unused audio")
                Text(unused.isEmpty ? "None" : "\(unused.count) clips, \(fileSize(model.voices.size(of: unused))) — from old voices, edited lines and deleted scripts")
            }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.open(model.voices.cacheDirectory) }
                Spacer()
                Button("Delete All Audio…", role: .destructive) { confirmAll = true }
                    .disabled(model.voices.cacheBytes == 0)
            }
        } header: {
            Text("Saved audio")
        } footer: {
            Text("Rendered lines are kept so rehearsals start instantly, work offline, and cloud voices are only paid for once. Deleted audio is rendered again when it's next needed.")
        }
        .task(id: model.voices.cacheBytes) { refresh() }
        .confirmationDialog("Delete this script's saved audio?", isPresented: $confirmScript.isPresent()) {
            Button("Delete Audio", role: .destructive) {
                if let id = confirmScript, let script = model.store.script(id) {
                    model.voices.deleteAudio(for: model.voices.allRequests(for: script, readDirections: true, readHeadings: true, cueWords: RehearsalDefaults.cueWords))
                }
                confirmScript = nil
            }
        } message: {
            Text("Its lines will be rendered again when they're next played. Cloud voices will be charged again.")
        }
        .confirmationDialog("Delete all saved audio?", isPresented: $confirmAll) {
            Button("Delete All", role: .destructive) { model.voices.clearCache() }
        } message: {
            Text("Every script's lines will be rendered again when they're next played. Cloud voices will be charged again.")
        }
    }

    private func refresh() {
        let settings = model.settings
        let key = model.store.scripts.map { "\($0.id)@\($0.updatedAt.timeIntervalSinceReferenceDate)" }.joined(separator: ",")
            + "|\(model.voices.cacheBytes)|\(model.voices.recordingsVersion)|\(settings.readStageDirections)|\(settings.readSceneHeadings)"
        if let last = Self.last, last.key == key {
            (perScript, unused) = (last.perScript, last.unused)
            return
        }
        perScript = model.store.scripts.map { script in
            let s = model.preparer.summary(for: script, settings: settings)
            return (script.id, script.title, s.bytesOnDisk, s.cached, s.total)
        }
        unused = model.voices.unusedAudio(keeping: model.store.scripts)
        Self.last = (key, perScript, unused)
    }
}
