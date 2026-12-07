import SwiftUI
import LineLearnerCore

/// One script: rehearse it on this watch (aloud, or as cue cards), bring its voices over from
/// the iPhone, or rehearse it there with the watch as the remote.
struct ScriptScreen: View {
    @Environment(WatchModel.self) private var model
    let scriptID: UUID

    var body: some View {
        if let script = model.store.script(scriptID) {
            @Bindable var model = model
            List {
                Section {
                    header(script)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                    RehearseButtons(script: script, blocks: nil)
                }
                Section {
                    VoicesRow(script: script)
                } footer: {
                    Text(voicesNote(script))
                }
                Section {
                    NavigationLink(value: Route.part(script.id)) {
                        LabeledContent {
                            Text(script.myRoles.isEmpty ? "Choose" : script.myRoles.map(\.displayName).joined(separator: ", "))
                        } label: {
                            Label("Your Part", systemImage: "person.crop.circle")
                        }
                    }
                    if script.scenes.count > 1 || !script.orderedBookmarks.isEmpty {
                        NavigationLink(value: Route.scenes(script.id)) {
                            LabeledContent {
                                Text("\(script.sceneCount)")
                            } label: {
                                Label("Scenes", systemImage: "list.bullet")
                            }
                        }
                    }
                    Picker(selection: $model.memoryLevel) {
                        ForEach(MemoryLevel.allCases) { level in
                            Label(level.label, systemImage: level.symbol).tag(level)
                        }
                    } label: {
                        Label("My Lines Show As", systemImage: "eye")
                    }
                }
                if model.isReachable {
                    Section {
                        Button { model.play(script.id, mode: .listen) } label: {
                            Label("Listen", systemImage: RehearsalMode.listen.symbol)
                        }
                        Button { model.play(script.id, mode: .perform) } label: {
                            Label("Perform", systemImage: RehearsalMode.perform.symbol)
                        }
                        .disabled(script.myCharacterIDs.isEmpty)
                    } header: {
                        Text("On iPhone")
                    } footer: {
                        Text("Plays on your iPhone, which follows your words. This watch is the remote.")
                    }
                }
            }
            .navigationTitle("Script")
            .onAppear { model.requestAudio(for: script.id) }
        } else {
            // Deleted on the phone while it was open here.
            ContentUnavailableView("Script Removed", systemImage: "questionmark.folder", description: Text("It's no longer on your iPhone."))
        }
    }

    private func header(_ script: Script) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(script.title)
                .font(.system(.title3, design: .serif).weight(.bold))
            if !script.author.isEmpty {
                Text(script.author).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func voicesNote(_ script: Script) -> String {
        if let problem = model.voicesProblem(for: script.id), model.voices(for: script.id) != .ready { return problem }
        return switch model.voices(for: script.id) {
        case .none: "Until then, this watch reads the lines in its own voice. Either way, no iPhone is needed to rehearse."
        case .waiting: model.isReachable ? "Your iPhone is getting them ready." : "They'll come when your iPhone is next nearby. Opening Greenroom on it helps."
        case .downloading: "You can rehearse meanwhile: lines that haven't arrived are read by this watch."
        case .ready: "The cast's voices are on this watch. No iPhone needed."
        }
    }
}

/// The three ways to rehearse here, for a whole script or one scene of it (`blocks`).
struct RehearseButtons: View {
    @Environment(WatchModel.self) private var model
    let script: Script
    let blocks: Range<Int>?

    var body: some View {
        let mine = script.blocks[blocks ?? script.blocks.indices].count { script.isSpoken(by: script.myCharacterIDs, block: $0) }
        let needsPart = script.myCharacterIDs.isEmpty
        Button { model.rehearse(script.id, mode: .perform, blocks: blocks) } label: {
            ActionLabel(title: "Perform", detail: needsPart ? "Choose your part first" : mine == 0 ? "You're not in this one" : "Say your \(counted(mine, "line")) aloud",
                        symbol: RehearsalMode.perform.symbol, color: .white)
        }
        .disabled(needsPart || mine == 0)
        .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(Theme.color(for: script.myRoles.first ?? script.characters.first).gradient)
            .opacity(needsPart || mine == 0 ? 0.45 : 1))
        Button { model.rehearse(script.id, mode: .listen, blocks: blocks) } label: {
            ActionLabel(title: "Listen", detail: blocks == nil ? "Hear the play" : "Hear it from here", symbol: RehearsalMode.listen.symbol, color: Theme.accent)
        }
        NavigationLink(value: Route.runLines(script.id, blocks: blocks)) {
            ActionLabel(title: "Run Lines", detail: needsPart ? "Choose your part first" : runDetail(mine), symbol: "rectangle.on.rectangle.angled", color: Theme.accent)
        }
    }

    /// Where running lines will start.
    private func runDetail(_ mine: Int) -> String {
        let at = model.card(in: script.id)
        return blocks == nil && at > 0 && at < mine ? "Line \(at + 1) of \(mine)" : "Cue cards, in silence"
    }
}

/// A script's voices: get them from the iPhone, watch them come, or let them go.
struct VoicesRow: View {
    @Environment(WatchModel.self) private var model
    let script: Script

    var body: some View {
        switch model.voices(for: script.id) {
        case .none:
            Button {
                Haptic.tap.play()
                model.downloadVoices(for: script.id)
            } label: {
                Label("Download Voices", systemImage: "arrow.down.circle")
            }
        case .waiting:
            progress("Waiting for iPhone", value: nil)
        case .downloading(let fraction):
            progress("Downloading Voices", value: fraction)
        case .ready:
            Label("Voices Downloaded", systemImage: "checkmark.circle.fill")
                .symbolRenderingMode(.multicolor)
                .swipeActions(edge: .trailing) { remove }
        }
    }

    private func progress(_ title: String, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer(minLength: 4)
                if let value {
                    Text(value, format: .percent.precision(.fractionLength(0)))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    ProgressView().frame(width: 20)
                }
            }
            if let value {
                ProgressView(value: value).tint(Theme.accent)
            }
        }
        .swipeActions(edge: .trailing) { remove }
        .accessibilityElement(children: .combine)
    }

    private var remove: some View {
        Button(role: .destructive) { model.removeVoices(for: script.id) } label: {
            Label("Remove", systemImage: "trash")
        }
    }
}

/// A big button's face: what it does, a line of detail, and a symbol.
struct ActionLabel: View {
    let title: String
    let detail: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline)
                Text(detail).font(.caption2).opacity(0.75).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// The play's scenes: tap one to rehearse from there.
struct ScenesScreen: View {
    @Environment(WatchModel.self) private var model
    let scriptID: UUID

    var body: some View {
        if let script = model.store.script(scriptID) {
            let acts = script.acts
            let marks = script.orderedBookmarks
            List {
                // Made on the iPhone or Mac: from the bookmark to the end of its scene.
                if !marks.isEmpty {
                    Section("Bookmarks") {
                        ForEach(marks) { placed in
                            NavigationLink(value: Route.scene(script.id, blocks: script.range(of: placed), title: placed.bookmark.name)) {
                                Label(placed.bookmark.name, systemImage: "bookmark.fill")
                                    .font(.headline)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
                if acts.isEmpty {
                    ForEach(script.scenes) { row($0, title: $0.title, in: script) }
                } else {
                    ForEach(acts) { act in
                        if act.scenes.isEmpty {
                            row(act.asScene, title: act.title, in: script)
                        } else {
                            Section(act.title) {
                                ForEach(act.scenes) { row($0, title: ActHeading.sceneTitle($0.title), in: script) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Scenes")
        }
    }

    private func row(_ scene: SceneRange, title: String, in script: Script) -> some View {
        let mine = script.blocks[scene.range].count { script.isSpoken(by: script.myCharacterIDs, block: $0) }
        return NavigationLink(value: Route.scene(script.id, blocks: scene.range, title: title.localizedCapitalized)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.localizedCapitalized)
                    .font(.headline)
                    .lineLimit(2)
                Text(mine > 0 ? counted(mine, "line") + " of yours" : "You're not in this one")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One scene: rehearse it here, or hear it on the iPhone.
struct SceneScreen: View {
    @Environment(WatchModel.self) private var model
    let scriptID: UUID
    let blocks: Range<Int>
    let title: String

    var body: some View {
        // (A newer copy of the script may have fewer lines than when this was opened.)
        if let script = model.store.script(scriptID), blocks.clamped(to: script.blocks.indices) == blocks {
            List {
                Section {
                    Text(title)
                        .font(.system(.title3, design: .serif).weight(.bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                    RehearseButtons(script: script, blocks: blocks)
                }
                if model.isReachable {
                    Section("On iPhone") {
                        Button { model.play(script.id, mode: .listen, blocks: blocks) } label: {
                            Label("Listen", systemImage: RehearsalMode.listen.symbol)
                        }
                        Button { model.play(script.id, mode: .perform, blocks: blocks) } label: {
                            Label("Perform", systemImage: RehearsalMode.perform.symbol)
                        }
                        .disabled(script.myCharacterIDs.isEmpty)
                    }
                }
            }
            .navigationTitle("Scene")
        } else {
            ContentUnavailableView("Scene Removed", systemImage: "questionmark.folder", description: Text("The script changed on your iPhone."))
        }
    }
}

/// Who you're playing. The iPhone is told, so both agree.
struct PartScreen: View {
    @Environment(WatchModel.self) private var model
    let scriptID: UUID

    var body: some View {
        if let script = model.store.script(scriptID) {
            List {
                Section {
                    ForEach(script.characters.filter(\.isIndividual)) { role in
                        let isMe = script.myCharacterIDs.contains(role.id)
                        Button {
                            Haptic.tap.play()
                            model.toggleMe(role.id, in: script.id)
                        } label: {
                            HStack(spacing: 8) {
                                CharacterAvatar(character: role, size: 26)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(role.displayName).font(.headline).lineLimit(1)
                                    Text(counted(script.lineCount(for: role.id), "line")).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if isMe {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.go)
                                }
                            }
                        }
                        .accessibilityAddTraits(isMe ? .isSelected : [])
                    }
                } footer: {
                    Text("Playing more than one? Choose them all.")
                }
            }
            .navigationTitle("Your Part")
        }
    }
}
