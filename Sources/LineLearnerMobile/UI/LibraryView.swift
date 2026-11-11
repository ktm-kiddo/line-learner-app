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
            ForEach(scripts) { script in
                NavigationLink(value: script.id) {
                    ScriptRow(script: script, hasAudio: model.library.hasAudio(script.id))
                }
                .swipeActions {
                    Button { deleting = script } label: { Label("Delete", systemImage: "trash") }
                        .tint(.red)
                }
                .contextMenu {
                    Button(role: .destructive) { deleting = script } label: { Label("Delete", systemImage: "trash") }
                }
                .listRowBackground(model.theme.card)
            }
            if !scripts.isEmpty {
                Section {
                } footer: {
                    let audio = model.library.audioBytes
                    Text("Add a script with +: a PDF or other file, a scan of the pages, or pasted text. With Greenroom on a Mac, choose Share Script with Audio and AirDrop it here to bring the Mac's AI voices."
                         + (audio > 0 ? " Audio from the Mac on this \(Screen.deviceName): \(ByteCountFormatter.string(fromByteCount: audio, countStyle: .file))." : ""))
                }
            }
        }
        .scrollContentBackground(model.theme.page == nil ? .automatic : .hidden)
        .pageBackground(model.theme)
        .overlay {
            if scripts.isEmpty {
                ContentUnavailableView {
                    Label("No Scripts Yet", systemImage: "theatermasks")
                } description: {
                    Text("Add a script from a PDF or other file, scan the pages, or paste the text. Or share one from Greenroom on your Mac, with its AI voices.")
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
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { script in
            Button("Delete", role: .destructive) { model.delete(script.id) }
        } message: { _ in
            Text("The script and its audio are removed from this \(Screen.deviceName). A copy on your Mac stays there.")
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
                .accessibilityLabel(hasAudio ? "Has voices from the Mac" : "Read by this \(Screen.deviceName)'s voices")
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
