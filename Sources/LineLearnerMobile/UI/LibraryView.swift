#if !os(watchOS)
import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

/// The scripts on this phone: added here (from a file, a scan or pasted text), or made on the
/// Mac and shared with their voices by AirDrop, Files or Mail.
struct LibraryView: View {
    @Environment(PhoneModel.self) private var model
    @State private var showingSettings = false
    @State private var deleting: Script?

    var body: some View {
        let scripts = model.library.scripts
        List {
            // Until the voices are here, an invitation to get them (and their progress as they come).
            if !model.kokoro.isInstalled, !scripts.isEmpty {
                Section {
                    VoicesDownloadRow()
                        .listRowBackground(model.theme.card)
                }
            }
            ForEach(scripts) { script in
                NavigationLink(value: script.id) {
                    ScriptRow(script: script, hasAudio: model.library.hasAudio(script.id) || model.voices.hasKokoro)
                }
                .swipeActions {
                    Button { deleting = script } label: { Label("Delete", systemImage: "trash") }
                        .tint(.red)
                }
                .contextMenu {
                    Button(role: .destructive) { deleting = script } label: { Label("Delete", systemImage: "trash") }
                }
                // On the row, so the question points at the script it's about (on the whole list
                // it floated mid-screen, over the title).
                .confirmationDialog("Delete “\(script.title)”?",
                                    isPresented: Binding(get: { deleting?.id == script.id }, set: { if !$0 { deleting = nil } }),
                                    titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { model.delete(script.id) }
                } message: {
                    Text("The script and its audio are removed from this \(Screen.deviceName). A copy on your Mac stays there.")
                }
                .listRowBackground(model.theme.card)
            }
            if !scripts.isEmpty {
                Section {
                } footer: {
                    let audio = model.library.audioBytes
                    Text("Add a script with +: a PDF or other file, a scan of the pages, or pasted text."
                         + (audio > 0 ? " Audio that came with scripts: \(ByteCountFormatter.string(fromByteCount: audio, countStyle: .file))." : ""))
                }
            }
        }
        .themedList(model.theme)
        .overlay {
            if scripts.isEmpty {
                ContentUnavailableView {
                    Label("No Scripts Yet", systemImage: "theatermasks")
                } description: {
                    Text("Add a script from a PDF or other file, scan the pages, or paste the text.")
                } actions: {
                    Button("Add a Script") { model.adding = .init() }
                        .buttonStyle(.borderedProminent)
                    Button("Add the Sample Scene") { model.addSample() }
                }
            }
        }
        .navigationTitle("Greenroom")
        .toolbar {
            ToolbarItemGroup(placement: .trailingBar) {
                Button { showingSettings = true } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                Button { model.adding = .init() } label: { Label("Add a Script", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet().themed(model.theme)
        }
    }
}

private struct ScriptRow: View {
    let script: Script
    let hasAudio: Bool

    var body: some View {
        let mine = script.characters.filter { script.myCharacterIDs.contains($0.id) }
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(script.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(details)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !mine.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(mine.prefix(3)) { role in
                            Text(role.displayName)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .foregroundStyle(Theme.color(for: role))
                                .background(Capsule().fill(Theme.color(for: role).opacity(0.14)))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: hasAudio ? "waveform" : "waveform.slash")
                .foregroundStyle(hasAudio ? AnyShapeStyle(Theme.go) : AnyShapeStyle(.tertiary))
                .accessibilityLabel(hasAudio ? "Read by natural voices" : "Read by this \(Screen.deviceName)'s built-in voices")
        }
        .padding(.vertical, 4)
    }

    private var details: String {
        let acts = script.acts.filter(\.isAct).count
        let parts = [
            script.author.isEmpty ? nil : script.author,
            acts > 0 ? counted(acts, "act") : nil,
            counted(script.sceneCount, "scene"),
            counted(script.characters.filter(\.isIndividual).count, "character"),
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}
#endif
