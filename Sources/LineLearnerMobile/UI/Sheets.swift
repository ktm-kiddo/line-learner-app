#if !os(watchOS)
import SwiftUI
import LineLearnerCore

// MARK: - Scenes

/// The play's acts and scenes. Tap one to go there; ▶ rehearses just that scene.
struct ScenesSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let script: Script

    var body: some View {
        NavigationStack {
            List {
                let acts = script.acts
                if acts.isEmpty {
                    ForEach(script.scenes) { scene in row(scene, title: scene.title) }
                } else {
                    ForEach(acts) { act in
                        if act.scenes.isEmpty {
                            row(act.asScene, title: act.title)
                        } else {
                            Section {
                                row(act.asScene, title: "Whole of \(act.title.capitalized)")
                                ForEach(act.scenes) { scene in row(scene, title: ActHeading.sceneTitle(scene.title)) }
                            } header: {
                                Text(act.title)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Scenes")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ scene: SceneRange, title: String) -> some View {
        let engine = model.engine
        let myLines = script.blocks[scene.range].filter { script.isSpoken(by: script.myCharacterIDs, block: $0) }.count
        let isHere = engine.scriptID == script.id && engine.currentBlockID.flatMap(script.index(ofBlock:)).map(scene.range.contains) == true
        return HStack(spacing: 12) {
            Button {
                if let first = script.blocks[scene.range].first { engine.jump(to: first.id, in: script.id) }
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
                engine.start(scriptID: script.id, from: script.blocks[scene.range].first?.id, range: scene.range)
                dismiss()
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.go)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rehearse just \(title)")
        }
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
                List {
                    Section {
                        ForEach(script.characters.filter(\.isIndividual).sorted { script.lineCount(for: $0.id) > script.lineCount(for: $1.id) }) { role in
                            Button { model.toggleMe(role.id, in: scriptID) } label: {
                                HStack(spacing: 12) {
                                    CharacterAvatar(character: role, size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(role.displayName).foregroundStyle(.primary)
                                        Text(counted(script.lineCount(for: role.id), "line")).font(.caption).foregroundStyle(.secondary)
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
                }
                .navigationTitle("Your Part")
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

    var body: some View {
        @Bindable var settings = model.settings
        @Bindable var engine = model.engine
        NavigationStack {
            Form {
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
                    Text("Scripts added here are read aloud by this \(Screen.deviceName)'s built-in voices. Scripts shared from Greenroom on a Mac bring the Mac's AI voices with them.")
                }
                Section("Script Text Size") {
                    HStack(spacing: 12) {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: $settings.textScale, in: 0.8...1.5, step: 0.05)
                            .accessibilityLabel("Script text size")
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button { model.showTutorial = true } label: {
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
                // Looks and supporting the app: apart from how rehearsals run, so last.
                Section {
                    NavigationLink { ThemesView() } label: {
                        Label {
                            LabeledContent("Theme", value: model.theme.title)
                        } icon: {
                            Image(systemName: "paintpalette").foregroundStyle(.tint)
                        }
                    }
                }
                Section {
                    NavigationLink { SupporterView() } label: {
                        Label {
                            Text(model.supporter.isSupporter ? "Thank You for Your Support" : "Support Greenroom")
                                .fontWeight(.semibold)
                        } icon: {
                            Image(systemName: "heart.fill").foregroundStyle(.tint)
                        }
                    }
                } footer: {
                    if !model.supporter.isSupporter {
                        Text("Unlocks \(Screen.hasAppleWatch ? "the Apple Watch app and " : "")three themes. \(Supporter.oneTime)")
                    }
                }
            }
            .navigationTitle("Settings")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onChange(of: settings.readStageDirections) { model.engine.replan() }
        .onChange(of: settings.readSceneHeadings) { model.engine.replan() }
    }
}
#endif
