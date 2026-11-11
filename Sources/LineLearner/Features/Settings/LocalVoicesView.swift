import AppKit
import SwiftUI
import LineLearnerCore

/// Settings → Voices: Kokoro, the voices nearly everyone uses, and, once asked for, the other
/// kinds: which of them new scripts get, and where Breeze's, Apple's and the cloud's come from.
struct VoiceSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var s = model.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Natural Voices").font(.title3.bold())
                    Text("Lifelike voices that run entirely on this Mac: free, private, and working offline. Greenroom on iPhone has the same ones, so a script sounds the same there.")
                        .foregroundStyle(.secondary)
                }
                LocalModelCard(local: LocalModelCatalog.kokoro)
                NaturalVoicesBannerToggle().padding(.top, 4)
                #if !APP_STORE
                Toggle(isOn: $s.advancedVoices) {
                    Text("Offer other kinds of voices").font(.headline)
                    Text("Breeze, which designs a voice from a description, Apple's own, and voices made online with an OpenRouter account.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .padding(.top, 4)
                #endif
                if s.advancedVoices {
                    NewScriptVoices()
                    ForEach(LocalModelCatalog.all.filter { $0.id != LocalModelCatalog.kokoro.id }) { local in
                        LocalModelCard(local: local)
                    }
                    AppleVoicesCard()
                    #if !APP_STORE
                    CloudVoicesCard()
                    #endif
                } else {
                    Text("Until Kokoro is downloaded, scripts are read by Apple's built-in voices.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
    }
}

/// A rounded panel, as the voice models' cards are.
private struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.quaternary))
    }
}

/// The one choice most people make here: whose voices a new script is cast with.
private struct NewScriptVoices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var s = model.settings
        let chosen = model.voices.provider(s.defaultProviderID)
        SettingsCard {
            Picker(selection: $s.defaultProviderID) {
                ForEach(model.voices.providers.filter(\.isReady), id: \.id) { p in Text(p.displayName).tag(p.id) }
                // A default that's no longer set up (a model deleted, signed out) stays visible.
                if !chosen.isReady { Text(chosen.displayName).tag(chosen.id) }
            } label: {
                Text("Cast new scripts with").font(.headline)
            }
            if chosen.isReady {
                Text("Scripts you already have keep their voices. Change any character's voice in the script's Cast panel.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                HStack {
                    Label("\(chosen.displayName) isn't set up yet, so new scripts get Apple voices.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(Theme.warning)
                    Spacer()
                }
            }
        }
    }
}

/// Apple's voices need nothing set up; better ones are added in System Settings.
private struct AppleVoicesCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let siri = (model.voices.voiceCatalog[AppleSpeechProvider.providerID] ?? []).filter { AppleSpeechProvider.isSiriVoice($0.id) }
            .map { $0.name.replacingOccurrences(of: "Siri · ", with: "") }
        SettingsCard {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple Voices").font(.headline)
                    Text("Built in, free and offline. "
                         + (siri.isEmpty ? "Siri and Premium voices you add in System Settings show up here by themselves."
                                         : "On this Mac: Siri \(siri.formatted(.list(type: .and))). Add more in System Settings."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Get More…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent")!)
                }
            }
        }
        .task { await reload() }
        // Back from System Settings, perhaps with a new voice.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await reload() }
        }
    }

    private func reload() async {
        _ = await SiriAssistantVoices.downloaded(refresh: true)
        await model.voices.loadVoices(AppleSpeechProvider.providerID, force: true)
    }
}

/// Cloud voices: one sign-in in the browser, then a choice of whose voices to use.
private struct CloudVoicesCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let account = model.openRouter
        SettingsCard {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Cloud Voices").font(.headline)
                        if account.isSignedIn { Chip(text: "Signed In", color: Theme.go) }
                    }
                    // Two Texts, not one with a choice of strings: only a literal is read as
                    // Markdown, so the OpenRouter link showed as [OpenRouter](https://…).
                    Group {
                        if account.isSignedIn {
                            Text(spending(account.spent))
                        } else {
                            Text("The most lifelike voices, from ElevenLabs, Google and others, made online in seconds. Sign in with a free [OpenRouter](https://openrouter.ai) account; you pay OpenRouter only for what you use, and a few voices are free.")
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if account.isSignedIn {
                    Button("Add Credit…") { NSWorkspace.shared.open(OpenRouterAccount.creditsPage) }
                } else if account.isSigningIn {
                    Button("Cancel") { account.cancel() }
                } else {
                    Button("Sign In…") { account.signIn() }
                        .buttonStyle(.borderedProminent)
                }
            }
            if account.isSigningIn {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in in your browser, then come back here.").font(.callout).foregroundStyle(.secondary)
                }
            }
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.warning)
            }
            if account.isSignedIn {
                Divider()
                OpenRouterVoiceModel()
                HStack {
                    Text("Lines are sent to OpenRouter to be spoken. Each is paid for once, then kept on this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Sign Out") { account.signOut() }
                }
            }
        }
        .task(id: account.isSignedIn) {
            guard account.isSignedIn else { return }
            await account.refreshSpending()
            await model.voices.loadVoices(OpenRouterProvider.providerID, force: true)
        }
    }

    private func spending(_ spent: Double?) -> String {
        guard let spent else { return "Using your OpenRouter account." }
        return "Using your OpenRouter account. Spent from this Mac so far: \(spent.formatted(.currency(code: "USD")))."
    }
}

/// Whose cloud voices to use, from OpenRouter's live list, with what each costs.
private struct OpenRouterVoiceModel: View {
    @Environment(AppModel.self) private var model
    @State private var loadError: String?

    var body: some View {
        @Bindable var s = model.settings
        let models = model.voices.openRouterModels.filter { OpenRouterSpeechCatalog.superseded[$0.id] == nil }.sorted { a, b in
            (a.id == OpenRouterSpeechCatalog.defaultModel ? 0 : 1, a.name ?? a.id) < (b.id == OpenRouterSpeechCatalog.defaultModel ? 0 : 1, b.name ?? b.id)
        }
        Picker(selection: $s.openRouterTTSModel) {
            ForEach(models) { m in
                Text(label(for: m)).tag(m.id)
            }
            if !models.contains(where: { $0.id == s.openRouterTTSModel }) { Text(s.openRouterTTSModel).tag(s.openRouterTTSModel) }
        } label: {
            Text("Voices from")
            if let loadError { Text(loadError) }
        }
        .task {
            await model.voices.loadOpenRouterModels()
            if model.voices.openRouterModels.isEmpty { loadError = "Couldn't load the list from OpenRouter. Check your connection." }
        }
        .onChange(of: s.openRouterTTSModel) {
            Task { await model.voices.loadVoices(OpenRouterProvider.providerID, force: true) }
        }
    }

    /// "ElevenLabs: Eleven v3 — about $8 a play".
    private func label(for m: OpenRouterSpeechCatalog.Model) -> String {
        let recommended = m.id == OpenRouterSpeechCatalog.defaultModel ? " (Recommended)" : ""
        return "\(m.name ?? m.id)\(recommended) — \(price(m))"
    }

    /// What a full-length play costs, which means more to an actor than a price per million characters.
    private func price(_ m: OpenRouterSpeechCatalog.Model) -> String {
        if m.isFree { return "free" }
        guard let perMillion = m.dollarsPerMillionCharacters else { return "see openrouter.ai" }
        let play = perMillion * Double(OpenRouterSpeechCatalog.charactersInAPlay) / 1_000_000
        return play < 1 ? "under $1 a play" : String(format: "about $%.0f a play", play)
    }
}

private struct LocalModelCard: View {
    @Environment(AppModel.self) private var model
    let local: LocalModel
    @State private var confirmDelete = false
    @State private var sampleVoice = "af_heart"
    @State private var sampleDescription = "A warm, thoughtful grandmother in her seventies"

    var body: some View {
        let state = model.localModels.state(local)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(local.name).font(.title3.bold())
                        if case .installed = state { Chip(text: "Installed", color: Theme.go) }
                    }
                    Text(local.tagline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                action(state)
            }
            facts
            if let note = local.note {
                Label(note, systemImage: "clock").font(.caption).foregroundStyle(.secondary)
            }
            if let reason = local.unsupportedReason, !model.localModels.isInstalled(local) {
                Label(reason, systemImage: "memorychip").font(.callout).foregroundStyle(Theme.warning)
            } else if let license = local.license, !model.localModels.isInstalled(local) { agreement(license) }
            status(state)
            if case .installed = state {
                if local.providerID == BreezeProvider.providerID { designSampler } else { sampler }
            }
            Text(local.credit).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.quaternary))
        .confirmationDialog("Delete \(local.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await model.localModels.delete(local) } }
        } message: {
            Text("This frees \(installedSize(state)). Lines already made with \(local.name) keep playing from saved audio; new lines need it downloaded again.")
        }
    }

    private var icon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Theme.color(forIndex: local.colors.0), Theme.color(forIndex: local.colors.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: local.symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(width: 48, height: 48)
    }

    private var facts: some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(local.facts, id: \.self) { fact in
                Label(fact, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .labelStyle(FactLabelStyle())
            }
        }
    }

    @ViewBuilder private func action(_ state: LocalModels.State) -> some View {
        switch state {
        case .notInstalled, .failed:
            Button {
                model.localModels.install(local)
            } label: {
                Label("Download · \(fileSize(local.downloadBytes))", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.localModels.hasAcceptedLicense(local) || local.unsupportedReason != nil)
        case .downloading, .installing:
            Button("Cancel") { model.localModels.cancel(local) }
                .controlSize(.large)
        case .installed:
            Button("Delete…", role: .destructive) { confirmDelete = true }
                .controlSize(.large)
        }
    }

    @ViewBuilder private func status(_ state: LocalModels.State) -> some View {
        switch state {
        case .notInstalled:
            Text(local.origin)
                .font(.caption).foregroundStyle(.secondary)
        case let .downloading(part, done, total, rate):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                HStack {
                    Text("Downloading \(part)…")
                    Spacer()
                    Text(progressText(done: done, total: total, rate: rate)).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        case let .installing(part):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking and unpacking \(part)…").font(.caption).foregroundStyle(.secondary)
            }
        case .installed:
            Label("\(installedSize(state)) on this Mac", systemImage: "internaldrive").font(.caption).foregroundStyle(.secondary)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(Theme.warning)
        }
    }

    /// Hear any voice before casting with it.
    private var sampler: some View {
        let voices = KokoroProvider.voices
        let voice = VoiceSelection(providerID: KokoroProvider.providerID, voiceID: sampleVoice,
                                   displayName: voices.first { $0.id == sampleVoice }?.name ?? sampleVoice)
        let playing = model.previewingVoice?.providerID == KokoroProvider.providerID
        return HStack(spacing: 10) {
            Picker("Try a voice", selection: $sampleVoice) {
                ForEach(["American female", "American male", "British female", "British male"], id: \.self) { group in
                    Section(group) {
                        ForEach(voices.filter { Self.group(of: $0) == group }) { v in
                            Text(v.name + (v.quality == 2 ? "  ★" : "")).tag(v.id)
                        }
                    }
                }
            }
            .frame(maxWidth: 260)
            Button {
                if playing { model.previewPlayer.stop() } else { model.preview(voice, role: nil) }
            } label: {
                Label(playing ? "Stop" : "Play", systemImage: playing ? "stop.fill" : "play.fill")
            }
            Spacer()
            Text("★ best rated. Audition voices for a character in the Cast panel.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.35)))
    }

    /// A licence that has to be accepted before the download.
    private func agreement(_ license: LocalModel.License) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("\(license.name). \(license.summary)")
            } icon: {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
            }
            .font(.callout)
            HStack {
                Toggle("I agree to the licence", isOn: Binding(
                    get: { model.localModels.hasAcceptedLicense(local) },
                    set: { model.localModels.acceptLicense(local, $0) }))
                    .toggleStyle(.checkbox)
                Spacer()
                Link("Read the licence", destination: license.url).font(.callout)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.35)))
    }

    /// Breeze designs voices from words: describe one and hear it.
    private var designSampler: some View {
        let voice = VoiceSelection(providerID: BreezeProvider.providerID, voiceID: BreezeProvider.designedVoiceID, displayName: BreezeProvider.designedVoiceName)
        let busy = model.previewingVoice?.providerID == BreezeProvider.providerID
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("Describe a voice", text: $sampleDescription)
                    .textFieldStyle(.roundedBorder)
                Button {
                    if busy { model.previewPlayer.stop() } else {
                        model.preview(voice, role: Role(name: "Sample", descriptor: sampleDescription))
                    }
                } label: {
                    if busy { ProgressView().controlSize(.small) } else { Label("Hear It", systemImage: "play.fill") }
                }
                .disabled(sampleDescription.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(busy ? "Designing the voice and speaking a line: the first one takes about half a minute while Breeze loads."
                      : "Casting designs every character's voice this way, from their casting note. Edit the note to change the voice, or press ↻ in the Cast panel for a different voice from the same note.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.35)))
    }

    static func group(of voice: VoiceInfo) -> String {
        "\(voice.locale == "en-GB" ? "British" : "American") \(voice.gender == .female ? "female" : "male")"
    }

    private func installedSize(_ state: LocalModels.State) -> String {
        if case let .installed(bytes) = state { return fileSize(bytes) }
        return "its space"
    }

    private func progressText(done: Int64, total: Int64, rate: Double) -> String {
        let f = fileSize
        var text = "\(f(done)) of \(f(total))"
        if rate > 1000 {
            text += " · \(f(Int64(rate)))/s"
            let left = Double(total - done) / rate
            if left.isFinite, left > 1 {
                text += left < 60 ? " · \(Int(left)) s left" : " · \(Int(left / 60) + 1) min left"
            }
        }
        return text
    }
}

private struct FactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.foregroundStyle(Theme.go).font(.caption)
            configuration.title
        }
    }
}
