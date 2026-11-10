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
    static let rehearsalTab = 0, voicesTab = 1, localVoicesTab = 2, savedAudioTab = 3, keysTab = 4
    static let allTabs = [rehearsalTab, voicesTab, localVoicesTab, savedAudioTab, keysTab]

    /// Where a voice provider that isn't ready gets set up: a download, or an API key.
    static func setupTab(for provider: any SpeechProvider) -> Int {
        provider.isLocalModel ? localVoicesTab : keysTab
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Rehearsal", systemImage: "theatermasks", value: Self.rehearsalTab) { RehearsalSettings() }
            Tab("Voices", systemImage: "waveform", value: Self.voicesTab) { VoiceSettings(tab: $tab) }
            Tab("Local Voices", systemImage: "arrow.down.circle", value: Self.localVoicesTab) { LocalVoicesSettings() }
            Tab("Saved Audio", systemImage: "externaldrive", value: Self.savedAudioTab) { Form { SavedAudioSection() }.formStyle(.grouped) }
            Tab("AI & Keys", systemImage: "key", value: Self.keysTab) { AIAndKeySettings() }
        }
        .frame(width: 600, height: 560)
        .onAppear { if let wanted = model.settingsTab { tab = wanted; model.settingsTab = nil } }
        .onChange(of: model.settingsTab) { _, wanted in if let wanted { tab = wanted; model.settingsTab = nil } }
    }
}

// MARK: - Rehearsal

private struct RehearsalSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var s = model.settings
        Form {
            Section("Playback") {
                LabeledContent("Speed") {
                    Slider(value: $s.playbackRate, in: 0.5...2, step: 0.05)
                    Text(String(format: "%.2f×", s.playbackRate)).monospacedDigit().frame(width: 48)
                }
                Picker("Pacing", selection: Binding(get: { Pacing.current(s) }, set: { $0?.apply(to: s) })) {
                    ForEach(Pacing.allCases) { Text($0.title).tag(Optional($0)) }
                    if Pacing.current(s) == nil { Text("Custom").tag(Optional<Pacing>.none) }
                }
                DisclosureGroup("Custom pacing") {
                    LabeledContent("Pause between lines") {
                        Slider(value: $s.lineGap, in: 0...1.5, step: 0.05)
                        Text(String(format: "%.2fs", s.lineGap)).monospacedDigit().frame(width: 48)
                    }
                    LabeledContent("Scripted pauses") {
                        Slider(value: $s.pauseScale, in: 0...1.5, step: 0.05)
                        Text(s.pauseScale < 0.01 ? "Skip" : String(format: "%.0f%%", s.pauseScale * 100)).monospacedDigit().frame(width: 48)
                    }
                    .help("How long “Pause.”, “Beat.” and “Silence.” last, compared with a natural stage pause.")
                }
                Toggle("Read stage directions aloud", isOn: $s.readStageDirections)
                    .onChange(of: s.readStageDirections) { model.engine.replan() }
                Toggle("Read scene headings aloud", isOn: $s.readSceneHeadings)
                    .onChange(of: s.readSceneHeadings) { model.engine.replan() }
                Toggle("Scroll to follow the current line", isOn: $s.autoScroll)
            }
            Section {
                LabeledContent("Silence before moving on") {
                    Slider(value: $s.silenceTimeout, in: 0.6...3, step: 0.1)
                    Text(String(format: "%.1fs", s.silenceTimeout)).monospacedDigit().frame(width: 48)
                }
                LabeledContent("Prompt me when stuck after") {
                    Slider(value: $s.autoHintDelay, in: 0...12, step: 1)
                    Text(s.autoHintDelay == 0 ? "Never" : "\(Int(s.autoHintDelay))s").monospacedDigit().frame(width: 48)
                }
                Toggle("Chime when it's my turn", isOn: $s.playChime)
                Toggle("Replay my line when I get it wrong", isOn: $s.teachAfterMistake)
                if s.teachAfterMistake {
                    Toggle("Then have me say it again", isOn: $s.sayAgainAfterReplay)
                        .padding(.leading, 16)
                }
                Toggle("Strict mode: repeat lines below the target", isOn: $s.strictMode)
                if s.strictMode {
                    LabeledContent("Target accuracy") {
                        Slider(value: $s.strictThreshold, in: 0.5...1, step: 0.05)
                        Text("\(Int(s.strictThreshold * 100))%").monospacedDigit().frame(width: 48)
                    }
                }
                Stepper(s.cueWords == 0 ? "Cue drill plays the whole cue line" : "Cue drill plays the last \(counted(s.cueWords, "word"))", value: $s.cueWords, in: 0...20)
                Picker("Speech recognition language", selection: $s.recognitionLocale) {
                    ForEach(Self.locales, id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                }
                Button("Restore Perform Defaults") { s.resetPerformDefaults() }
            } header: {
                Text("Perform mode")
            } footer: {
                Text("Your voice is transcribed on this Mac. Say “Line!” any time to get a prompt.")
            }
            Section("Script page") {
                LabeledContent("Text size") {
                    Slider(value: $s.textScale, in: 0.75...1.5, step: 0.05)
                    Text("\(Int(s.textScale * 100))%").monospacedDigit().frame(width: 48)
                }
                Toggle("Mark lines the analyser is unsure about", isOn: $s.showConfidenceMarks)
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

// MARK: - Voices

private struct VoiceSettings: View {
    @Environment(AppModel.self) private var model
    @Binding var tab: Int

    var body: some View {
        @Bindable var s = model.settings
        let keys = SecretKey.allCases.filter { APIKeys.get($0) != nil }
        Form {
            Section {
                let chosen = model.voices.provider(s.defaultProviderID)
                Picker("Voices for new scripts", selection: $s.defaultProviderID) {
                    ForEach(model.voices.providers.filter(\.isReady), id: \.id) { p in Text(p.displayName).tag(p.id) }
                    // A default that's no longer set up (a model deleted, a key removed) stays visible.
                    if !chosen.isReady { Text(chosen.displayName).tag(chosen.id) }
                }
                if !chosen.isReady {
                    LabeledContent {
                        Button(chosen.setupLabel) { tab = SettingsView.setupTab(for: chosen) }
                    } label: {
                        Text("\(chosen.displayName) isn't set up yet")
                        Text("New scripts use Apple Voices until it is.")
                    }
                }
                LabeledContent {
                    Button("Local Voices…") { tab = SettingsView.localVoicesTab }
                } label: {
                    let installed = LocalModelCatalog.all.filter { model.localModels.isInstalled($0) }.map(\.name)
                    Text("AI voices on this Mac")
                    Text(installed.isEmpty
                         ? "Download Breeze TTS 2 (the most natural) or Kokoro (fast): free, private and offline."
                         : "Downloaded: \(installed.joined(separator: " and ")).")
                }
            }
            Section("Sound") {
                Toggle(isOn: $s.levelVoices) {
                    Text("Even out voice volumes")
                    Text("Voices from different providers come out at very different levels; this brings them all to one.")
                }
                Toggle(isOn: $s.trimSilence) {
                    Text("Trim silence around lines")
                    Text("Voices pad each line with up to half a second of quiet; this cuts it so cues follow on.")
                }
                Toggle("Send acting directions to AI voices", isOn: $s.sendActingDirections)
                    .help("Parentheticals like “(whispering)” and the character's casting note are passed as delivery instructions to voices that support it.")
            }
            AppleVoicesSection()
            if keys.contains(.openRouter) { OpenRouterVoiceSection() }
            if keys.contains(.openAI) {
                Section("OpenAI") {
                    TextField("TTS model", text: $s.openAITTSModel)
                }
            }
            if keys.contains(.elevenLabs) {
                Section("ElevenLabs") {
                    Picker("Model", selection: $s.elevenLabsModel) {
                        Text("Eleven v3 (newest, most expressive)").tag("eleven_v3")
                        Text("Multilingual v2 (expressive)").tag("eleven_multilingual_v2")
                        Text("Flash v2.5 (fast, cheap)").tag("eleven_flash_v2_5")
                        Text("Turbo v2.5 (older, replaced by Flash)").tag("eleven_turbo_v2_5")
                    }
                }
            }
            if keys.count < SecretKey.allCases.count {
                Section {
                    LabeledContent {
                        Button("Add a Key…") { tab = SettingsView.keysTab }
                    } label: {
                        Text("Cloud voices")
                        Text(keys.isEmpty
                             ? "OpenRouter, OpenAI and ElevenLabs voices appear here once you add a key."
                             : "Add a key for \(SecretKey.allCases.filter { !keys.contains($0) }.map(\.label).formatted(.list(type: .or))) to use its voices too.")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Apple's voices on this Mac: Siri's, and whether the older standard ones are listed.
private struct AppleVoicesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var s = model.settings
        let installed = (model.voices.voiceCatalog[AppleSpeechProvider.providerID] ?? []).filter { AppleSpeechProvider.isSiriVoice($0.id) }
        Section {
            LabeledContent("Siri voices on this Mac") {
                Text(installed.isEmpty ? "None" : installed.map { $0.name.replacingOccurrences(of: "Siri · ", with: "") }.joined(separator: ", "))
                    .foregroundStyle(.secondary)
            }
            Toggle(isOn: $s.showStandardAppleVoices) {
                Text("Show standard Apple voices")
                Text("Only the neural voices (Siri, Premium, Enhanced) are listed when this Mac has enough of them for a cast.")
            }
            .onChange(of: s.showStandardAppleVoices) {
                Task { await model.voices.loadVoices(AppleSpeechProvider.providerID, force: true) }
            }
            HStack {
                Button("Reload Voices") {
                    Task {
                        _ = await SiriAssistantVoices.downloaded(refresh: true)
                        await model.voices.loadVoices(AppleSpeechProvider.providerID, force: true)
                    }
                }
                Spacer()
                Button("Spoken Content Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent")!)
                }
            }
        } header: {
            Text("Apple voices")
        } footer: {
            Text(SiriAssistantVoices.isAvailable
                 ? "Free and offline. Siri's voices are the most natural; casting gives them to your biggest roles first. Picking a new voice in System Settings → Siri downloads it; Premium voices are added in Spoken Content → System Voice → Manage Voices. Then click Reload Voices."
                 : "Free and offline. This version of macOS only lets apps use the Siri voices listed here; Premium voices are added in Spoken Content → System Voice → Manage Voices. Then click Reload Voices.")
        }
        .task { await model.voices.loadVoices(AppleSpeechProvider.providerID) }
    }
}

/// Pick the OpenRouter speech model from the live list, with price and voice count.
private struct OpenRouterVoiceSection: View {
    @Environment(AppModel.self) private var model
    @State private var customID = ""
    @State private var loadError: String?

    var body: some View {
        @Bindable var s = model.settings
        let models = model.voices.openRouterModels.sorted { a, b in
            (a.id == OpenRouterSpeechCatalog.defaultModel ? 0 : 1, a.shortName) < (b.id == OpenRouterSpeechCatalog.defaultModel ? 0 : 1, b.shortName)
        }
        let current = models.first { $0.id == s.openRouterTTSModel }
        Section {
            Picker("Voice model", selection: $s.openRouterTTSModel) {
                ForEach(models) { m in
                    Text(label(for: m)).tag(m.id)
                }
                if current == nil { Text(s.openRouterTTSModel).tag(s.openRouterTTSModel) }
            }
            if let current {
                LabeledContent("Voices") {
                    Text("\(current.supportedVoices?.count ?? 0) · \(price(current))").foregroundStyle(.secondary)
                }
                if let description = current.description, !description.isEmpty {
                    Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            HStack {
                TextField("Or enter a model ID", text: $customID)
                    .onSubmit(useCustom)
                Button("Use", action: useCustom).disabled(customID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if s.openRouterTTSModel != OpenRouterSpeechCatalog.defaultModel {
                Button("Restore Recommended Model") { s.openRouterTTSModel = OpenRouterSpeechCatalog.defaultModel }
            }
            if let loadError { Label(loadError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption) }
        } header: {
            Text("OpenRouter")
        } footer: {
            Text("Characters already cast keep their current voice. After changing the model, press Cast in a script's Cast panel to recast with the new voices.")
        }
        .task {
            await model.voices.loadOpenRouterModels()
            if model.voices.openRouterModels.isEmpty { loadError = "Couldn't load the model list from OpenRouter. Check your connection." }
        }
        .onChange(of: s.openRouterTTSModel) {
            Task { await model.voices.loadVoices(OpenAICompatibleSpeechProvider.openRouterID, force: true) }
        }
    }

    private func label(for m: OpenRouterSpeechCatalog.Model) -> String {
        let recommended = m.id == OpenRouterSpeechCatalog.defaultModel ? " (Recommended)" : ""
        return "\(m.shortName)\(recommended) — \(price(m))"
    }

    private func price(_ m: OpenRouterSpeechCatalog.Model) -> String {
        if m.isFree { return "free" }
        guard let perMillion = m.dollarsPerMillionCharacters else { return "see openrouter.ai" }
        return String(format: "≈$%.0f per 1M characters", perMillion)
    }

    private func useCustom() {
        let id = customID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return }
        model.settings.openRouterTTSModel = id
        customID = ""
    }
}

// MARK: - AI & Keys

private struct AIAndKeySettings: View {
    @Environment(AppModel.self) private var model
    @State private var chatModels: [OpenRouterClient.ModelInfo] = []

    var body: some View {
        @Bindable var s = model.settings
        Form {
            Section {
                ForEach(SecretKey.allCases, id: \.self) { KeyField(key: $0) }
            } header: {
                Text("API keys")
            } footer: {
                Text("Optional: for cloud voices and AI script analysis. Get one from [OpenRouter](https://openrouter.ai/keys) (one key for hundreds of models), [OpenAI](https://platform.openai.com/api-keys) or [ElevenLabs](https://elevenlabs.io/app/settings/api-keys). Keys are saved in a file only your user account can read and are sent only to that provider. Line Learner has no server and collects nothing.")
            }
            Section {
                Picker("Analyse scripts with", selection: $s.analysisEngine) {
                    ForEach(AnalysisEngine.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                switch s.analysisEngine {
                case .rulesOnly:
                    EmptyView()
                case .onDevice:
                    let onDevice = OnDeviceClient.availability
                    LabeledContent("Apple Intelligence") {
                        Label(onDevice.reason, systemImage: onDevice.isAvailable ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(onDevice.isAvailable ? Theme.go : .secondary)
                    }
                case .openRouter:
                    LabeledContent("Model") {
                        HStack {
                            TextField("Model", text: $s.openRouterChatModel).labelsHidden()
                            Menu("Browse") {
                                Button("GPT-6 Luna (Recommended)") { s.openRouterChatModel = AppSettings.defaultChatModel }
                                Button("Auto (OpenRouter picks)") { s.openRouterChatModel = "openrouter/auto" }
                                Divider()
                                if chatModels.isEmpty { Text("Loading…") }
                                ForEach(chatModels.prefix(300)) { m in Button(m.id) { s.openRouterChatModel = m.id } }
                            }
                            .fixedSize()
                            .task { chatModels = (try? await OpenRouterClient.models()) ?? [] }
                        }
                    }
                    if APIKeys.get(.openRouter) == nil {
                        Label("Add your OpenRouter key above.", systemImage: "key").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Script analysis")
            } footer: {
                Text("The built-in rules handle most scripts instantly. AI helps with messy layouts — scans, unusual formatting — and writes casting notes. The AI only labels your lines; it never rewrites a word.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct KeyField: View {
    @Environment(AppModel.self) private var model
    let key: SecretKey
    @State private var value = ""
    @State private var saved = false

    var body: some View {
        LabeledContent(key.label) {
            HStack {
                SecureField(saved ? "••••••••  saved" : "Paste key", text: $value)
                    .onSubmit(save)
                Button(saved && value.isEmpty ? "Remove" : "Save") {
                    if saved && value.isEmpty { APIKeys.set(nil, for: key); saved = false } else { save() }
                }
                .disabled(!saved && value.isEmpty)
            }
        }
        .onAppear { saved = APIKeys.get(key) != nil }
    }

    private func save() {
        // A paste of just spaces or a stray newline isn't a key (and mustn't wipe the saved one).
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { value = ""; return }
        APIKeys.set(trimmed, for: key)
        value = ""
        saved = true
        Task { await model.voices.loadVoices(key.providerID, force: true) }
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
                    model.voices.deleteAudio(for: model.voices.allRequests(for: script, readDirections: true, readHeadings: true, cueWords: model.settings.cueWords))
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
            + "|\(model.voices.cacheBytes)|\(model.voices.recordingsVersion)|\(settings.readStageDirections)|\(settings.readSceneHeadings)|\(settings.cueWords)"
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
