import SwiftUI
import LineLearnerCore

/// Settings → Local Voices: AI voice models that download once and then run on this Mac.
struct LocalVoicesSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Local Voices").font(.title2.bold())
                    Text("AI voices that download once and then run entirely on this Mac: free, private, and working offline.")
                        .foregroundStyle(.secondary)
                }
                ForEach(LocalModelCatalog.all) { local in
                    LocalModelCard(local: local)
                }
            }
            .padding(20)
        }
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
            let inUse = model.settings.defaultProviderID == local.providerID
            HStack {
                Label("\(installedSize(state)) on this Mac", systemImage: "internaldrive").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Use for new scripts", isOn: Binding(
                    get: { inUse },
                    set: { model.settings.defaultProviderID = $0 ? local.providerID : AppleSpeechProvider.providerID }))
                    .toggleStyle(.switch).controlSize(.small)
            }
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
            Text("★ best rated. Cast a script with Kokoro from the Cast panel.")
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
