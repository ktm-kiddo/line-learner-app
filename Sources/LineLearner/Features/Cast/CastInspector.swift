import SwiftUI
import LineLearnerCore

struct CastInspector: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(AppModel.self) private var model
    let script: Script
    @State private var castingProvider = AppleSpeechProvider.providerID
    @State private var casting = false
    @State private var expanded: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                VoicesBanner(script: script)
                VStack(spacing: 8) {
                    ForEach(sortedCast) { role in
                        CastRow(script: script, role: role, isExpanded: expanded == role.id) {
                            withAnimation(.smooth(duration: 0.25)) { expanded = expanded == role.id ? nil : role.id }
                        }
                    }
                }
                NarratorRow(script: script)
                autoCast
            }
            .padding(16)
        }
        .onAppear {
            castingProvider = model.castingProviderID // the default, or Apple Voices while it isn't set up
            if AutoTest.scenario == "typing" { expanded = sortedCast.first?.id }
        }
    }

    private var sortedCast: [Role] {
        script.characters.sorted {
            let a = script.myCharacterIDs.contains($0.id), b = script.myCharacterIDs.contains($1.id)
            if a != b { return a }
            return script.lineCount(for: $0.id) > script.lineCount(for: $1.id)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cast").font(.title2.bold())
            let lines = script.blocks.filter { $0.kind == .dialogue }.count
            Text("\(counted(script.characters.count, "character")) · \(counted(lines, "line")) · \(counted(script.sceneCount, "scene"))")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var autoCast: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Cast everyone again").font(.headline)
            Text("Picks a distinct voice for every character, to suit their casting note, gender and age.")
                .font(.caption).foregroundStyle(.secondary)
            let ready = model.voices.providers.filter(\.isReady)
            HStack {
                // One kind of voice ready: nothing to choose between.
                if ready.count > 1 {
                    Picker("Provider", selection: $castingProvider) {
                        ForEach(ready, id: \.id) { p in Text(p.displayName).tag(p.id) }
                    }
                    .labelsHidden()
                }
                Button {
                    casting = true
                    let id = script.id, provider = ready.contains { $0.id == castingProvider } ? castingProvider : ready.first?.id ?? castingProvider
                    Task {
                        defer { casting = false }
                        await model.recast(id, providerID: provider)
                    }
                } label: {
                    if casting { ProgressView().controlSize(.small) } else { Label("Cast", systemImage: "wand.and.stars") }
                }
                .disabled(casting || ready.isEmpty)
            }
            // Voices that aren't set up yet: one click to where they're downloaded or signed in to.
            let notReady = model.voices.providers.filter { !$0.isReady && $0.id != KokoroProvider.providerID }
            if !notReady.isEmpty, model.settings.advancedVoices {
                Menu("More Voices") {
                    ForEach(notReady, id: \.id) { p in
                        Button(p.setupLabel) {
                            model.settingsTab = SettingsView.voicesTab
                            openSettings()
                        }
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
            }
        }
    }
}

// MARK: - Character row

private struct CastRow: View {
    @Environment(AppModel.self) private var model
    let script: Script
    let role: Role
    let isExpanded: Bool
    let toggle: () -> Void
    @State private var hovering = false
    @State private var chevronHover = false
    @State private var mergeTarget: Role?

    var body: some View {
        let isMine = script.myCharacterIDs.contains(role.id)
        let color = Theme.color(for: role)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // The whole name area picks the character, like the chips above the script.
                if role.isIndividual {
                    Button { model.toggleMe(role.id) } label: { nameLabel.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .onHover { hovering = $0 }
                        .help(isMine ? "Stop playing \(role.displayName)" : "I'm playing \(role.displayName)")
                } else {
                    nameLabel
                }
                if role.isIndividual {
                    Button { model.toggleMe(role.id) } label: {
                        Image(systemName: isMine ? "theatermasks.fill" : "theatermasks")
                            .font(.system(size: 15))
                            .foregroundStyle(isMine ? color : .secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(isMine ? color.opacity(0.18) : .clear))
                    }
                    .buttonStyle(.plain)
                    .help(isMine ? "You're playing \(role.name)" : "I'm playing \(role.name)")
                }
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(chevronHover || isExpanded ? .primary : .secondary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.primary.opacity(chevronHover ? 0.1 : isExpanded ? 0.06 : 0)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { chevronHover = $0 }
                .help(isExpanded ? "Hide voice settings" : "Voice settings")
            }
            if role.isIndividual {
                VoicePicker(selection: role.voice, role: role, script: script) { voice in
                    model.update { s in if let i = s.characters.firstIndex(where: { $0.id == role.id }) { s.characters[i].voice = voice } }
                }
            } else {
                Text(role.isChorus ? "Spoken together by the cast." : "Spoken together by \(role.groupMemberIDs.compactMap { script.character($0)?.displayName }.joined(separator: " & ")).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if isExpanded { details.transition(.opacity.combined(with: .move(edge: .top))) }
        }
        .confirmationDialog("Merge \(role.displayName) into \(mergeTarget?.displayName ?? "")?", isPresented: $mergeTarget.isPresent()) {
            Button("Merge") {
                if let target = mergeTarget { merge(into: target.id) }
                mergeTarget = nil
            }
        } message: {
            Text("All of \(role.displayName)'s lines become \(mergeTarget?.displayName ?? "")'s, and \(role.displayName) is removed from the cast.")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isMine ? color.opacity(hovering ? 0.13 : 0.08) : Color.primary.opacity(hovering ? 0.07 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isMine ? color.opacity(0.35) : hovering ? color.opacity(0.25) : .clear))
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var nameLabel: some View {
        HStack(spacing: 10) {
            CharacterAvatar(character: role, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(role.displayName).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var subtitle: String {
        let count = script.lineCount(for: role.id)
        var parts = ["\(count) \(count == 1 ? "line" : "lines")"]
        if role.age != .unknown && role.age != .adult { parts.append(role.age.label.lowercased()) }
        if role.gender != .unknown { parts.append(role.gender.rawValue) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var details: some View {
        let binding = RoleBinding(model: model, roleID: role.id)
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: binding.string(\.name))
            TextField("Casting note (e.g. “nervous 8-year-old”)", text: binding.string(\.descriptor), axis: .vertical)
                .lineLimit(1...3)
            HStack {
                Picker("Gender", selection: binding.gender) { ForEach(Gender.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                Picker("Age", selection: binding.age) { ForEach(AgeGroup.allCases, id: \.self) { Text($0.label).tag($0) } }
            }
            .labelsHidden()
            if let voice = role.voice {
                LabeledContent("Speed") {
                    Slider(value: binding.rate, in: 0.6...1.6)
                    Text(String(format: "%.2f×", voice.rate)).monospacedDigit().font(.caption).frame(width: 42)
                }
                if model.voices.provider(voice.providerID).supportsPitch {
                    LabeledContent("Pitch") {
                        Slider(value: binding.pitch, in: 0.6...1.6)
                        Text(String(format: "%.2f", voice.pitch)).monospacedDigit().font(.caption).frame(width: 42)
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(Theme.characterColors.indices, id: \.self) { i in
                    Circle().fill(Theme.characterColors[i]).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.white, lineWidth: role.colorIndex % Theme.characterColors.count == i ? 2 : 0))
                        .onTapGesture { binding.setColor(i) }
                }
            }
            Button("Record Lines…", systemImage: "mic") {
                model.recordingSession = RecordingSession(scriptID: script.id, speakerID: role.id)
            }
            .disabled(script.lineCount(for: role.id) == 0)
            .help("Record your own takes of \(role.displayName)'s lines, to play instead of the voice")
            Menu("Merge into…") {
                ForEach(script.characters.filter { $0.id != role.id }) { other in
                    Button(other.displayName) { mergeTarget = other }
                }
            }
            .fixedSize()
            .help("Use when the same character appears under two names (e.g. MOM and MOTHER).")
        }
        .controlSize(.small)
        .textFieldStyle(.roundedBorder)
    }

    private func merge(into target: UUID) {
        let wasMine = script.myCharacterIDs.contains(role.id)
        model.voices.moveRecordings(of: script.blocks, from: role.id, to: target)
        model.update { s in
            for i in s.blocks.indices where s.blocks[i].characterID == role.id { s.blocks[i].characterID = target }
            if let t = s.characters.firstIndex(where: { $0.id == target }) { s.characters[t].aliases.append(role.name) }
            s.characters.removeAll { $0.id == role.id }
            // Group cues ("MOTHER & KID") now mean the merged character.
            for i in s.characters.indices where s.characters[i].groupMemberIDs.contains(role.id) {
                s.characters[i].groupMemberIDs = s.characters[i].groupMemberIDs.map { $0 == role.id ? target : $0 }
                    .reduce(into: [UUID]()) { if !$0.contains($1) { $0.append($1) } }
            }
            s.myCharacterIDs.remove(role.id)
            if wasMine { s.myCharacterIDs.insert(target) }
        }
        model.engine.replan()
    }
}

/// Bindings into one character inside the selected script.
private struct RoleBinding {
    let model: AppModel
    let roleID: UUID

    private func get<T>(_ kp: KeyPath<Role, T>, _ fallback: T) -> T {
        model.selectedScript?.character(roleID)?[keyPath: kp] ?? fallback
    }
    private func set(_ change: @escaping (inout Role) -> Void) {
        model.update { s in if let i = s.characters.firstIndex(where: { $0.id == roleID }) { change(&s.characters[i]) } }
    }

    func string(_ kp: WritableKeyPath<Role, String>) -> Binding<String> {
        Binding(get: { get(kp, "") }, set: { v in set { $0[keyPath: kp] = v } })
    }
    var gender: Binding<Gender> { Binding(get: { get(\.gender, .unknown) }, set: { v in set { $0.gender = v } }) }
    var age: Binding<AgeGroup> { Binding(get: { get(\.age, .unknown) }, set: { v in set { $0.age = v } }) }
    var rate: Binding<Double> {
        Binding(get: { get(\.voice, nil)?.rate ?? 1 }, set: { v in set { $0.voice?.rate = (v * 20).rounded() / 20 } })
    }
    var pitch: Binding<Double> {
        Binding(get: { get(\.voice, nil)?.pitch ?? 1 }, set: { v in set { $0.voice?.pitch = (v * 20).rounded() / 20 } })
    }
    func setColor(_ i: Int) { set { $0.colorIndex = i } }
}

// MARK: - Narrator

private struct NarratorRow: View {
    @Environment(AppModel.self) private var model
    let script: Script
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "text.book.closed.fill")
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.narrator.gradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Narrator").font(.headline)
                    Text("Reads stage directions").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.settings.readStageDirections }, set: { model.settings.readStageDirections = $0; model.engine.replan() }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            VoicePicker(selection: script.narrator, role: nil) { voice in model.update { $0.narrator = voice } }
            // Only for voices designed from a description (Breeze, or instruction-following cloud
            // models); for the rest a note would change nothing.
            if let voice = script.narrator,
               model.voices.provider(voice.providerID).usesInstructions(for: SpeechRequest(text: "", voice: voice, direction: nil, persona: nil)) {
                TextField("Casting note (default: \(VoiceCasting.defaultNarratorNote))",
                          text: Binding(get: { script.narratorNote }, set: { note in model.update { $0.narratorNote = note } }), axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .help("Describe the narrator's voice, e.g. “warm, older British storyteller”. Lines are re-rendered in the new voice when next played.")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
    }
}

// MARK: - Voice picker

struct VoicePicker: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(AppModel.self) private var model
    let selection: VoiceSelection?
    let role: Role?
    /// The script the character is in, for auditions (none for the narrator).
    var script: Script? = nil
    let onSelect: (VoiceSelection) -> Void
    @State private var auditioning = false

    /// The kind of voice to audition: the one they have, unless it's a designed voice (Breeze
    /// has ↻ for another) or isn't on offer here.
    private var auditionProvider: String? {
        guard role?.isIndividual == true, script != nil else { return nil }
        let ready = model.voices.providers.filter(\.isReady).map(\.id).filter { $0 != BreezeProvider.providerID }
        if let current = selection?.providerID, ready.contains(current) { return current }
        return selection?.providerID == BreezeProvider.providerID ? nil : ready.first
    }

    @ViewBuilder private func voiceButtons(_ provider: any SpeechProvider) -> some View {
        let voices = model.voices.voiceCatalog[provider.id] ?? []
        if voices.isEmpty {
            Button(model.voices.catalogErrors[provider.id] ?? "Load voices…") {
                Task { await model.voices.loadVoices(provider.id, force: true) }
            }
        }
        ForEach(voices) { voice in
            Button {
                var v = VoiceSelection(providerID: provider.id, voiceID: voice.id, displayName: voice.name, model: model.voices.model(for: provider.id))
                if let current = selection { v.rate = current.rate; if provider.supportsPitch { v.pitch = current.pitch } }
                onSelect(v)
            } label: {
                let mark = selection?.voiceID == voice.id && selection?.providerID == provider.id
                Label("\(voice.name)\(voice.detail.isEmpty ? "" : " — \(voice.detail)")", systemImage: mark ? "checkmark" : genderSymbol(voice.gender))
            }
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                let ready = model.voices.providers.filter(\.isReady)
                if ready.count == 1, let only = ready.first {
                    // One kind of voice: its voices, with no menu to go through first.
                    voiceButtons(only)
                } else {
                    ForEach(ready, id: \.id) { provider in
                        Menu(provider.displayName) { voiceButtons(provider) }
                    }
                }
                // Not set up yet: say what it takes, and go straight there.
                let notReady = model.voices.providers.filter { !$0.isReady }
                if !notReady.isEmpty, model.settings.advancedVoices {
                    Section("More Voices") {
                        ForEach(notReady, id: \.id) { provider in
                            Button(provider.setupLabel) {
                                model.settingsTab = SettingsView.voicesTab
                                openSettings()
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                    // Breeze voices are all designed from the casting note (older casts stored "Designed voice N").
                    Text(selection.map { $0.providerID == BreezeProvider.providerID ? BreezeProvider.designedVoiceName : $0.displayName } ?? "Default voice")
                        .lineLimit(1)
                    if let p = selection?.providerID, p != AppleSpeechProvider.providerID {
                        Text(model.voices.provider(p).displayName).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .menuStyle(.button)
            .controlSize(.small)
            // Again after signing in, so cloud voices appear without relaunching.
            .task(id: model.voices.signInVersion) {
                for p in VoiceService.providerIDs where model.voices.provider(p).isReady { await model.voices.loadVoices(p) }
            }

            Button {
                if let selection { model.preview(selection, role: role) }
            } label: {
                if model.previewingVoice == selection && selection != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "play.circle.fill").font(.system(size: 18))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(selection == nil)
            .help("Preview this voice")
            if let role, let script, let provider = auditionProvider {
                Button { auditioning = true } label: {
                    Image(systemName: "person.wave.2.fill").font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Audition other voices for \(role.displayName)")
                .popover(isPresented: $auditioning, arrowEdge: .trailing) {
                    AuditionList(script: script, role: role, providerID: provider) { voice in onSelect(voice) }
                }
            }
            // Breeze designs the voice from the casting note: ↻ designs a different one for it.
            if let selection, selection.providerID == BreezeProvider.providerID {
                Button {
                    onSelect(BreezeProvider.nextVariant(selection))
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Design a different voice from the same casting note")
            }
        }
    }

    private func genderSymbol(_ g: Gender) -> String {
        switch g {
        case .female: "person.crop.circle"
        case .male: "person.crop.circle.fill"
        case .unknown: "circle.dotted"
        }
    }
}
