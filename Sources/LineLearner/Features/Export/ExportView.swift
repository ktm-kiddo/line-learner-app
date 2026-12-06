import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

struct ExportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let script: Script

    /// Kind, timing and sound, remembered from the last export (`load()` on appear).
    @State private var options = AudioExporter.Options()
    @State private var loaded = false
    /// The part of the script to export: nil for all of it, else an act's or a scene's blocks.
    @State private var part: Range<Int>?
    /// Write one file per scene into a folder, instead of one long file.
    @State private var splitByScene = false
    @State private var status: String?
    @State private var progress: Double = 0
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var exportedURL: URL?

    private var needsCharacter: Bool { options.kind != .readThrough && script.myCharacterIDs.isEmpty }
    private var tracksMyLines: Bool { options.kind != .readThrough }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create Audio Track").font(.title2.bold())
            VStack(spacing: 8) {
                ForEach(AudioExporter.Kind.allCases) { k in
                    KindCard(kind: k, selected: options.kind == k, disabled: k != .readThrough && script.myCharacterIDs.isEmpty) { options.kind = k }
                }
            }
            if needsCharacter {
                Label("Choose who you're playing to make a rehearsal or cue track.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            settingsForm
            summary

            if let status {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout) }
            if let exportedURL {
                HStack {
                    Label("Saved \(exportedURL.lastPathComponent)", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.go)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([exportedURL]) }
                }
            }
            HStack {
                Button("Match Playback Settings") { options.matchPlayback(model.settings) }
                    .help("Speed, pacing, directions and sound as your rehearsals play them.")
                    .disabled(task != nil)
                Spacer()
                Button(task == nil ? "Close" : "Cancel") { task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create…") { export() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(task != nil || needsCharacter)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear(perform: load)
        .onChange(of: options) { if loaded { options.save() } }
        .onChange(of: script.myCharacterIDs.isEmpty) { if $1 { options.kind = .readThrough } }
    }

    // MARK: Settings

    private var settingsForm: some View {
        Form {
            Section("Content") {
                Picker(script.acts.contains(where: \.isAct) ? "Part" : "Scenes", selection: $part) {
                    Text("Whole script").tag(Range<Int>?.none)
                    let acts = script.acts
                    if acts.isEmpty {
                        ForEach(script.scenes) { scene in Text(SceneRow.title(scene)).tag(Range<Int>?.some(scene.range)) }
                    } else {
                        ForEach(acts) { act in
                            Text(SceneRow.title(act.asScene) + (act.scenes.isEmpty ? "" : " (whole act)")).tag(Range<Int>?.some(act.range))
                            ForEach(act.scenes) { scene in
                                Text("    " + ActHeading.sceneTitle(SceneRow.title(scene))).tag(Range<Int>?.some(scene.range))
                            }
                        }
                    }
                }
                if scenesInPart.count > 1 {
                    Toggle(isOn: $splitByScene) {
                        Text("One file per scene")
                        Text("A folder of numbered tracks, so you can skip straight to a scene.")
                    }
                }
                if options.kind != .cueTrack {
                    Toggle("Read stage directions aloud", isOn: $options.includeDirections)
                    Toggle("Read scene headings aloud", isOn: $options.readSceneHeadings)
                }
                if options.kind == .cueTrack {
                    Picker("Each cue", selection: $options.cueWords) {
                        Text("Whole line").tag(0)
                        ForEach([3, 6, 10], id: \.self) { Text("Last \($0) words").tag($0) }
                    }
                }
            }
            Section("Timing") {
                LabeledContent("Speed") {
                    Slider(value: $options.speed, in: 0.5...2, step: 0.05)
                    Text(String(format: "%.2f×", options.speed)).monospacedDigit().frame(width: 48)
                }
                LabeledContent("Pause between lines") {
                    Slider(value: $options.lineGap, in: 0...2, step: 0.05)
                    Text(String(format: "%.2fs", options.lineGap)).monospacedDigit().frame(width: 48)
                }
                if options.kind != .cueTrack {
                    LabeledContent("Scripted pauses") {
                        Slider(value: $options.pauseScale, in: 0...1.5, step: 0.05)
                        Text(options.pauseScale < 0.01 ? "Skip" : String(format: "%.0f%%", options.pauseScale * 100)).monospacedDigit().frame(width: 48)
                    }
                    .help("How long “Pause.”, “Beat.” and “Silence.” last, compared with a natural stage pause.")
                }
                if tracksMyLines {
                    Picker("Time for your lines", selection: $options.myLineTime) {
                        Text("Tight").tag(0.8)
                        Text("Normal").tag(1.0)
                        Text("Generous").tag(1.4)
                        Text("Twice as long").tag(2.0)
                    }
                    .help("The silence left for each of your lines, compared with the time it takes to say it at an easy pace.")
                    Toggle("Chime before each of your lines", isOn: $options.toneBeforeMyLines)
                }
            }
            Section("Sound") {
                Toggle(isOn: $options.stereo) {
                    Text("Place voices across the stereo field")
                    Text("Each character stands at their own spot left to right, narrator in the middle. Best on headphones.")
                }
                Toggle(isOn: $options.levelVoices) {
                    Text("Even out voice volumes")
                    Text("Brings voices from different providers to one loudness.")
                }
                Toggle("Trim silence around lines", isOn: $options.trimSilence)
                Picker("Format", selection: $options.format) {
                    ForEach(AudioExporter.Format.allCases) { Text($0.title).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 400)
        .disabled(task != nil)
    }

    /// Length and cost, before anything is rendered.
    private var summary: some View {
        HStack(spacing: 14) {
            Label(lengthText, systemImage: "clock").help("Estimated from the words; the real file can differ a little.")
            Label(costText, systemImage: "creditcard")
            if splitByScene && scenesInPart.count > 1 { Label(counted(scenesInPart.count, "file"), systemImage: "folder") }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    // MARK: Derived

    private var range: Range<Int>? { part.map { $0.clamped(to: 0..<script.blocks.count) } }

    /// The scenes inside the chosen part, for "One file per scene".
    private var scenesInPart: [SceneRange] {
        let scenes = script.scenes
        guard let range else { return scenes }
        return scenes.filter { range.contains($0.range.lowerBound) }.map { scene in
            var scene = scene
            scene.range = scene.range.clamped(to: range)
            return scene
        }
    }

    private var exportOptions: AudioExporter.Options {
        var o = options
        o.range = range
        return o
    }

    private var lengthText: String {
        let seconds = AudioExporter.estimatedDuration(of: script, options: exportOptions)
        guard seconds >= 60 else { return "Under a minute" }
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "About \(minutes) min" : "About \(minutes / 60) h \(minutes % 60) min"
    }

    /// Characters needing cloud rendering → a rough cost, so nobody gets a surprise bill.
    private var costText: String {
        let blocks = range.map { Array(script.blocks[$0]) } ?? script.blocks
        var byProvider: [String: Int] = [:]
        for b in blocks {
            let provider: String?
            switch b.kind {
            case .dialogue: provider = script.character(b.characterID)?.voice?.providerID
            case .direction where options.includeDirections && options.kind != .cueTrack: provider = script.narrator?.providerID
            default: provider = nil
            }
            if let provider { byProvider[provider, default: 0] += b.spokenText.count }
        }
        let costs = byProvider.compactMap { model.voices.estimatedCost(characters: $0.value, providerID: $0.key) }
        guard !costs.isEmpty else { return "Free — on-device voices" }
        return estimatedDollars(costs.reduce(0, +)) + " (cached lines are free)"
    }

    private var baseName: String {
        let mine = script.characters.filter { script.myCharacterIDs.contains($0.id) }.map { $0.displayName }.joined(separator: " & ")
        return script.title + (options.kind == .readThrough ? "" : " – \(mine) \(options.kind.title)")
    }

    // MARK: Export

    private func load() {
        guard !loaded else { return }
        options = .saved(matching: model.settings)
        if needsCharacter { options.kind = .readThrough }
        loaded = true
    }

    private func export() {
        let split = splitByScene && scenesInPart.count > 1
        let panel = NSSavePanel()
        if split {
            panel.title = "Export a Folder of Scenes"
            panel.allowedContentTypes = [.folder]
            panel.nameFieldStringValue = baseName
        } else {
            panel.allowedContentTypes = [options.format == .aac ? .mpeg4Audio : .wav]
            panel.nameFieldStringValue = baseName + "." + options.format.fileExtension
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        error = nil
        exportedURL = nil
        let options = exportOptions
        let scenes = split ? scenesInPart : []
        task = Task {
            defer { task = nil }
            do {
                if split {
                    try await exportScenes(scenes, options: options, into: url)
                } else {
                    try await AudioExporter.export(script: script, options: options, voices: model.voices, to: url) { message, p in
                        status = message
                        progress = p
                    }
                }
                exportedURL = url
                status = nil
            } catch is CancellationError {
                status = nil
            } catch {
                self.error = error.localizedDescription
                status = nil
            }
        }
    }

    /// One numbered file per scene ("03 Scene 2 – The Garden.m4a") in a new folder. Scenes with
    /// nothing to play (none of your lines, in a cue track) are left out.
    private func exportScenes(_ scenes: [SceneRange], options: AudioExporter.Options, into folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digits = String(scenes.count).count
        var written = 0
        for (i, scene) in scenes.enumerated() {
            var o = options
            o.range = scene.range
            let name = String(format: "%0\(max(2, digits))d ", i + 1) + SceneRow.title(scene)
            let file = folder.appendingPathComponent(Self.safeFileName(name) + "." + options.format.fileExtension)
            do {
                try await AudioExporter.export(script: script, options: o, voices: model.voices, to: file) { message, p in
                    status = "Scene \(i + 1) of \(scenes.count): \(message)"
                    progress = (Double(i) + p) / Double(scenes.count)
                }
                written += 1
            } catch AudioExporter.ExportError.nothingToExport {
                continue
            }
        }
        if written == 0 { throw AudioExporter.ExportError.nothingToExport }
    }

    /// Finder shows ":" as "/", and "/" can't be in a name at all.
    static func safeFileName(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: " –")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    }
}

private struct KindCard: View {
    let kind: AudioExporter.Kind
    let selected: Bool
    let disabled: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 18))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9).fill(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.06))))
                    .foregroundStyle(selected ? .white : .primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.headline)
                    Text(kind.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.clear)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? AnyShapeStyle(.tint.opacity(0.5)) : AnyShapeStyle(Color.primary.opacity(0.08))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}
