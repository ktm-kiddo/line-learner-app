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

/// The settings you reach for while rehearsing; the rest are one level down, under More Options.
/// Speed, pacing and how much of your line shows live in the rehearsal bar instead.
struct SettingsSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = model.settings
        @Bindable var engine = model.engine
        NavigationStack {
            Form {
                Section {
                    Toggle("Cue Drill", isOn: $engine.cueDrill)
                    Toggle("Leave Gaps for My Lines", isOn: $engine.silenceMyLines)
                } header: {
                    Text("This Session")
                } footer: {
                    Text("Cue drill (Perform) plays only the line before each of yours. Leaving gaps (Listen) gives you time to say your lines along.")
                }
                Section {
                    Picker("Prompt Me When Stuck", selection: $settings.autoHintDelay) {
                        Text("Never").tag(0.0)
                        ForEach([3.0, 5.0, 8.0, 12.0], id: \.self) { Text("After \(Int($0))s").tag($0) }
                    }
                    Toggle("Replay My Line When I Get It Wrong", isOn: $settings.teachAfterMistake)
                    if settings.teachAfterMistake {
                        Toggle("Then Say It Again", isOn: $settings.sayAgainAfterReplay)
                    }
                    Toggle("Chimes", isOn: $settings.playChime)
                } header: {
                    Text("Perform")
                } footer: {
                    Text("Say “Line!” while it's your turn for the next few words.")
                }
                Section("Reading") {
                    Toggle("Read Stage Directions", isOn: $settings.readStageDirections)
                    Toggle("Follow Along", isOn: $settings.autoScroll)
                    LabeledContent("Text Size") {
                        Slider(value: $settings.textScale, in: 0.8...1.5, step: 0.05)
                    }
                }
                Section {
                    NavigationLink("More Options") { MoreSettings() }
                }
            }
            .navigationTitle("Settings")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        // Outside the stack, so they still fire while More Options is open.
        .onChange(of: settings.readStageDirections) { model.engine.replan() }
        .onChange(of: settings.readSceneHeadings) { model.engine.replan() }
        .onChange(of: settings.cueWords) { model.engine.replan() }
    }
}

/// The settings you set once.
private struct MoreSettings: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Perform") {
                LabeledContent("Wait After I Stop") {
                    HStack {
                        Slider(value: $settings.silenceTimeout, in: 0.6...3, step: 0.1)
                        Text(String(format: "%.1fs", settings.silenceTimeout)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Toggle("Strict: Retry Below \(Int(settings.strictThreshold * 100))%", isOn: $settings.strictMode)
                Stepper("Cue Drill: Last \(settings.cueWords) Words", value: $settings.cueWords, in: 2...20)
            }
            Section("Reading") {
                Toggle("Read Scene Headings", isOn: $settings.readSceneHeadings)
            }
            Section {
                Toggle("Even Out Voice Volumes", isOn: $settings.levelVoices)
                Toggle("Trim Silence Around Lines", isOn: $settings.trimSilence)
            } header: {
                Text("Voices")
            } footer: {
                Text("Lines arrive with the voices cast on your Mac. Any that didn't come with audio are read by this iPhone's own voices; for better ones, download Enhanced or Premium voices in Settings → Accessibility → Read & Speak → Voices.")
            }
        }
        .navigationTitle("More Options")
        .inlineTitle()
    }
}
