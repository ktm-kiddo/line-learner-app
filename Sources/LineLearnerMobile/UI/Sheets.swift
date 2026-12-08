#if !os(watchOS)
import SwiftUI
import LineLearnerCore

// MARK: - Scenes

/// The play's acts and scenes, under the places you bookmarked. Tap one to go there; ▶ rehearses
/// from there, carrying on through the rest of the play.
struct ScenesSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// As it was when the sheet opened; `current` has the bookmarks changed since.
    let script: Script
    @State private var renaming: Bookmark?
    @State private var newName = ""

    private var current: Script { model.library.script(script.id) ?? script }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    bookmarks
                    let acts = script.acts
                    if acts.isEmpty {
                        ForEach(script.scenes) { scene in row(scene, title: scene.title) }
                    } else {
                        ForEach(acts) { act in
                            if act.scenes.isEmpty {
                                row(act.asScene, title: act.title)
                            } else {
                                Section {
                                    ForEach(act.scenes) { scene in row(scene, title: ActHeading.sceneTitle(scene.title)) }
                                } header: {
                                    Text(act.title)
                                }
                            }
                        }
                    }
                }
                .listRowBackground(model.theme.card)
            }
            .themedList(model.theme)
            .navigationTitle("Scenes")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Rename Bookmark", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let id = renaming?.id { model.library.update(script.id) { $0.renameBookmark(id, to: newName) } }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .selectsAllWhenEditing(renaming != nil)
        }
        .balancedSideInsets()
        .presentationDetents([.medium, .large])
    }

    /// Your bookmarks, and a button that bookmarks the line the rehearsal is on.
    @ViewBuilder private var bookmarks: some View {
        let script = current
        let engine = model.engine
        let marks = script.orderedBookmarks
        let here = engine.scriptID == script.id ? engine.currentBlockID : nil
        Section {
            ForEach(marks) { placed in
                let mark = placed.bookmark
                HStack(spacing: 12) {
                    Button {
                        model.goTo(mark.blockID, in: script.id)
                        dismiss()
                    } label: {
                        Label {
                            Text(mark.name)
                                .font(.body.weight(here == mark.blockID ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        } icon: {
                            Image(systemName: "bookmark.fill").foregroundStyle(.tint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        engine.start(scriptID: script.id, from: mark.blockID)
                        dismiss()
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.go)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rehearse from \(mark.name)")
                }
                .swipeActions {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        model.library.update(script.id) { $0.removeBookmark(mark.id) }
                    }
                    Button("Rename", systemImage: "pencil") {
                        newName = mark.name
                        renaming = mark
                    }
                }
                .contextMenu {
                    Button("Rename…", systemImage: "pencil") {
                        newName = mark.name
                        renaming = mark
                    }
                    Button("Remove Bookmark", systemImage: "bookmark.slash", role: .destructive) {
                        model.library.update(script.id) { $0.removeBookmark(mark.id) }
                    }
                }
            }
            if let here, script.bookmark(onBlock: here) == nil {
                Button("Bookmark the Current Line", systemImage: "bookmark") {
                    var added: Bookmark?
                    model.library.update(script.id) { added = $0.addBookmark(onBlock: here) }
                    // Straight to its name, which starts as the line's own words.
                    if let added {
                        newName = added.name
                        renaming = added
                    }
                }
            }
        } header: {
            if !marks.isEmpty { Text("Bookmarks") }
        } footer: {
            if marks.isEmpty { Text("Bookmark a line to jump back to it from here. Touch and hold any line in the script to bookmark it.") }
        }
    }

    private func row(_ scene: SceneRange, title: String) -> some View {
        let engine = model.engine
        let myLines = script.blocks[scene.range].filter { script.isSpoken(by: script.myCharacterIDs, block: $0) }.count
        let isHere = engine.scriptID == script.id && engine.currentBlockID.flatMap(script.index(ofBlock:)).map(scene.range.contains) == true
        return HStack(spacing: 12) {
            Button {
                if let first = script.blocks[scene.range].first { model.goTo(first.id, in: script.id) }
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.body.weight(isHere ? .semibold : .regular))
                        .foregroundStyle(.primary)
                    if !script.myCharacterIDs.isEmpty {
                        Text(myLines == 0 ? "You're not in this" : counted(myLines, "line") + " for you")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                engine.start(scriptID: script.id, from: script.blocks[scene.range].first?.id)
                dismiss()
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.go)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rehearse from \(title)")
        }
    }
}

// MARK: - Even side insets

extension View {
    /// On a device whose safe area is deeper on one side than the other (a status column down one
    /// edge of an unfolded phone), pads the shallow side to match, so a sheet's content sits centred
    /// instead of pushed to one side. A no-op where the sides already match.
    func balancedSideInsets() -> some View { modifier(BalancedSideInsets()) }
}

private struct BalancedSideInsets: ViewModifier {
    @State private var insets = EdgeInsets()

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.leading, max(0, insets.trailing - insets.leading))
            .safeAreaPadding(.trailing, max(0, insets.leading - insets.trailing))
            // Read outside the padding above, so it sees the sheet's own insets, not ours.
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
    }
}

extension View {
    /// Where one side's safe area is deeper than the other (that same status column), lets this
    /// view run under it and span the whole screen width, folded or unfolded. Where the sides
    /// match, it stays inside the safe area, no wider than `otherwiseMaxWidth`.
    func spanningLopsidedInsets(otherwiseMaxWidth maxWidth: CGFloat = .infinity) -> some View {
        modifier(SpanningLopsidedInsets(maxWidth: maxWidth))
    }
}

private struct SpanningLopsidedInsets: ViewModifier {
    let maxWidth: CGFloat
    @State private var lopsided = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: lopsided ? .infinity : maxWidth)
            .ignoresSafeArea(.container, edges: lopsided ? .horizontal : [])
            .onGeometryChange(for: Bool.self) {
                abs($0.safeAreaInsets.leading - $0.safeAreaInsets.trailing) > 1
            } action: { lopsided = $0 }
    }
}

// MARK: - Your part

/// Who you're playing. Their lines wait for you in Perform mode.
struct CastSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let scriptID: UUID

    var body: some View {
        NavigationStack {
            if let script = model.library.script(scriptID) {
                // Counted once: a count per row (and per comparison in the sort) went through the
                // whole play each time, and made every tap here slow on a long one.
                let counts = script.lineCounts()
                List {
                    Group {
                        Section {
                            ForEach(script.castByLines()) { role in
                                Button { model.toggleMe(role.id, in: scriptID) } label: {
                                    HStack(spacing: 12) {
                                        CharacterAvatar(character: role, size: 34)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(role.displayName).foregroundStyle(.primary)
                                            Text(counted(counts[role.id] ?? 0, "line")).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if script.myCharacterIDs.contains(role.id) {
                                            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.color(for: role))
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            Text("I'm playing…")
                        } footer: {
                            Text("In Perform mode the cast reads everyone else's lines and waits for you to say yours. Choose more than one if you double up.")
                        }
                        if !script.myCharacterIDs.isEmpty {
                            Section {
                                Button("Nobody — Just Listen") { model.playNobody(in: scriptID) }
                            }
                        }
                        CastVoicesSection(script: script)
                    }
                    .listRowBackground(model.theme.card)
                }
                .themedList(model.theme)
                .navigationTitle("Cast")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Settings

/// Everything there is to set, on one page. Speed and how much of your line shows are on the
/// rehearsal bar, where you change them as you go.
struct SettingsSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Shown from here: the root's tutorial sheet can't appear while this sheet is up.
    @State private var showTutorial = false

    var body: some View {
        @Bindable var settings = model.settings
        @Bindable var engine = model.engine
        NavigationStack {
            Form {
                Group {
                    // Opened from the library, there's no rehearsal yet.
                    if model.openScriptID != nil {
                        Section("This Rehearsal") {
                            Toggle(isOn: $engine.cueDrill) {
                                Text("Cue Drill")
                                Text("In Perform, hear only the end of the line before each of yours.")
                            }
                            Toggle(isOn: $engine.silenceMyLines) {
                                Text("Leave Gaps for My Lines")
                                Text("In Listen, your lines are silent so you can say them along.")
                            }
                        }
                    }
                    if let scriptID = model.openScriptID {
                        PrepareScriptSection(scriptID: scriptID)
                    }
                    Section {
                        Picker("Pacing", selection: $settings.pacing) {
                            ForEach(Pacing.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("Pacing")
                    } footer: {
                        Text(settings.pacing.summary)
                    }
                    Section("When I Get a Line Wrong") {
                        Picker("When I Get a Line Wrong", selection: $settings.mistakeHelp) {
                            ForEach(MistakeHelp.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    Section("Perform") {
                        Toggle(isOn: $settings.promptWhenStuck) {
                            Text("Prompt Me When I'm Stuck")
                            Text("Shows your next few words after a few seconds of silence. Saying “Line!” always does.")
                        }
                        Toggle("Chime When It's My Turn", isOn: $settings.playChime)
                    }
                    Section {
                        Toggle("Stage Directions", isOn: $settings.readStageDirections)
                        Toggle("Scene Headings", isOn: $settings.readSceneHeadings)
                    } header: {
                        Text("Read Aloud")
                    } footer: {
                        Text("What's read aloud besides the lines.")
                    }
                    Section("Voices") {
                        VoicesDownloadRow(canDelete: true)
                    }
                    #if !os(watchOS)
                    if let sync = model.library.sync {
                        ICloudSyncSection(sync: sync)
                    }
                    #endif
                    Section("Script Text Size") {
                        HStack(spacing: 12) {
                            Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                            Slider(value: $settings.textScale, in: 0.8...1.5, step: 0.05)
                                .accessibilityLabel("Script text size")
                            Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        Button { showTutorial = true } label: {
                            Label {
                                Text("How Greenroom Works").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "questionmark.circle").foregroundStyle(.tint)
                            }
                        }
                        NavigationLink { PrivacyView() } label: {
                            Label {
                                Text("Privacy")
                            } icon: {
                                Image(systemName: "hand.raised").foregroundStyle(.tint)
                            }
                        }
                    }
                    // Looks: apart from how rehearsals run, so last.
                    Section {
                        NavigationLink { ThemesView() } label: {
                            Label {
                                LabeledContent("Theme", value: model.theme.title)
                            } icon: {
                                Image(systemName: "paintpalette").foregroundStyle(.tint)
                            }
                        }
                    }
                }
                .listRowBackground(model.theme.card)
            }
            .themedList(model.theme)
            .navigationTitle("Settings")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(isPresented: $showTutorial) {
            TutorialView().environment(model).themed(model.theme)
        }
        // The tutorial's last page can open the sample scene: get out of its way.
        .onChange(of: model.path) { dismiss() }
        .onChange(of: settings.readStageDirections) { model.engine.replan() }
        .onChange(of: settings.readSceneHeadings) { model.engine.replan() }
    }
}
extension View {
    /// Selects the whole text of a field as you start editing it, so a name can be typed over at
    /// once. For an alert's text field, which SwiftUI gives no selection to set.
    @ViewBuilder func selectsAllWhenEditing(_ active: Bool) -> some View {
        #if os(iOS)
        onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard active, let field = note.object as? UITextField else { return }
            // After UIKit has placed the caret, or it replaces the selection.
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        #else
        self
        #endif
    }
}
#endif

#if !os(watchOS)
/// Settings → iCloud: keeping scripts in step with the user's other devices.
struct ICloudSyncSection: View {
    @Bindable var sync: ScriptSync

    var body: some View {
        Section {
            Toggle("Sync Scripts with iCloud", isOn: $sync.isOn)
            if let summary = sync.status.summary {
                Text(summary).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("Your scripts on every iPhone, iPad and Mac signed in to your iCloud account. Their audio stays on each device.")
        }
    }
}
#endif
