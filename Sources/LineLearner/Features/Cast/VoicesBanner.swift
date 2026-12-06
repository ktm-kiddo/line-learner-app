import SwiftUI
import LineLearnerCore

/// At the top of the Cast panel while a script is read by Apple's voices: Kokoro's natural
/// voices, one click away. Downloads them right here, then recasts the script with them.
/// Suggested once: closing it, using it, or moving on from it (to another script, or closing the
/// Cast panel) hides it for good. Settings → Voices has Natural Voices for anyone who wants them later.
/// A download started from it keeps the banner up until it's done.
struct VoicesBanner: View {
    /// Whether the suggestion is still to be made (same key as when Settings had a switch for it).
    static let shownKey = "showNaturalVoicesBanner"
    @AppStorage(VoicesBanner.shownKey) private var shown = true
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        let kokoro = LocalModelCatalog.kokoro
        let state = model.localModels.state(kokoro)
        // Only for a script still on the built-in voices: one cast with anything else is left alone.
        if shown, model.usesOnlyAppleVoices(script) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Natural Voices", systemImage: "waveform.badge.plus").font(.headline)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.smooth(duration: 0.25)) { shown = false }
                    } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Hide. Natural Voices stay in Settings → Voices. A download in progress carries on.")
                    .accessibilityLabel("Hide Natural Voices")
                }
                switch state {
                case .installed:
                    Text("Kokoro's voices are on this Mac. Give this script's characters one each.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Use Natural Voices") {
                        shown = false
                        Task { await model.recast(script.id, providerID: KokoroProvider.providerID) }
                    }
                        .buttonStyle(.borderedProminent)
                case let .downloading(_, done, total, _):
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                    HStack {
                        Text("Downloading: \(fileSize(done)) of \(fileSize(total))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                        Button("Cancel") { model.localModels.cancel(kokoro) }.controlSize(.small)
                    }
                case .installing:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Getting the voices ready…").font(.caption).foregroundStyle(.secondary)
                    }
                case .notInstalled, .failed:
                    Text("28 lifelike voices from Kokoro, a different one for each character. Free, and they run on this Mac: nothing you rehearse leaves it.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .failed(let message) = state {
                        Label(message, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
                    }
                    Button("Download · \(fileSize(kokoro.downloadBytes))") {
                        model.recastWhenKokoroArrives.insert(script.id)
                        model.localModels.install(kokoro)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor.opacity(0.25)))
            .onDisappear {
                // Seen once is enough, unless the voices it started downloading are still coming.
                switch model.localModels.state(kokoro) {
                case .downloading, .installing: break
                default: shown = false
                }
            }
        }
    }
}

/// Auditions for one character: a few voices that suit them, each saying one of their own
/// lines. Listen, then choose.
struct AuditionList: View {
    @Environment(AppModel.self) private var model
    let script: Script
    let role: Role
    let providerID: String
    let onSelect: (VoiceSelection) -> Void
    @State private var showingAll = false

    var body: some View {
        let count = showingAll ? (model.voices.voiceCatalog[providerID]?.count ?? 0) : 4
        let voices = model.voices.auditions(for: role, in: script, providerID: providerID, count: count)
        VStack(alignment: .leading, spacing: 10) {
            Text("Auditions for \(role.displayName)").font(.headline)
            if let line = ScriptCasting.auditionLine(for: role.id, in: script) {
                Text("“\(line)”").font(.callout.italic()).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(voices, id: \.voiceID) { voice in row(voice) }
                }
            }
            .frame(maxHeight: showingAll ? 320 : nil)
            if !showingAll {
                Button("Show All Voices") { showingAll = true }.buttonStyle(.link).controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 320)
        .task { await model.voices.loadVoices(providerID) }
    }

    private func row(_ voice: VoiceSelection) -> some View {
        let isCast = role.voice?.voiceID == voice.voiceID && role.voice?.providerID == voice.providerID
        let playing = model.previewingVoice == voice
        let detail = model.voices.voiceCatalog[providerID]?.first { $0.id == voice.voiceID }.map { known in
            KokoroProvider.styles[known.id].map { "\(known.locale == "en-GB" ? "British" : "American") · \($0)" } ?? known.detail
        }
        return HStack(spacing: 10) {
            Button {
                if playing { model.previewPlayer.stop() } else { model.preview(voice, role: role) }
            } label: {
                if playing { ProgressView().controlSize(.small).frame(width: 22, height: 22) }
                else { Image(systemName: "play.circle.fill").font(.system(size: 22)) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .help("Hear \(voice.displayName) say this line")
            VStack(alignment: .leading, spacing: 1) {
                Text(voice.displayName)
                if let detail, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if isCast {
                Label("Cast", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.go)
            } else {
                Button("Choose") { onSelect(voice) }.controlSize(.small)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(isCast ? Theme.go.opacity(0.1) : Color.primary.opacity(0.04)))
    }
}
