#if !os(watchOS)
import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

/// The scripts on this phone. They're made on the Mac and arrive by AirDrop, Files or Mail.
struct LibraryView: View {
    @Environment(PhoneModel.self) private var model
    @State private var choosingFile = false
    @State private var showingSettings = false
    @State private var deleting: Script?

    static let fileTypes: [UTType] = [
        UTType(filenameExtension: Library.packageExtension) ?? .zip,
        UTType(filenameExtension: Library.scriptExtension) ?? .json,
    ]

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
                    Text("To add or update a script, choose Share Script with Audio on your Mac and AirDrop it here. Audio on this iPhone: \(ByteCountFormatter.string(fromByteCount: model.library.audioBytes, countStyle: .file)).")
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
                    Text("Make a script in Greenroom on your Mac, choose **Share Script with Audio**, and AirDrop the file to this iPhone. It opens here, with every voice.")
                } actions: {
                    Button("Open from Files") { choosingFile = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Greenroom")
        .toolbar {
            ToolbarItemGroup(placement: .trailingBar) {
                Button { showingSettings = true } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                Button { choosingFile = true } label: { Label("Open from Files", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet().themed(model.theme)
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: Self.fileTypes) { result in
            if case .success(let url) = result { model.open(url) }
        }
        .confirmationDialog("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { script in
            Button("Delete", role: .destructive) { model.delete(script.id) }
        } message: { _ in
            Text("The script and its audio are removed from this iPhone. It stays on your Mac.")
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
                .accessibilityLabel(hasAudio ? "Has voices from the Mac" : "Read by this iPhone's voices")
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
