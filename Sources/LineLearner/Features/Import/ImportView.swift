import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

/// Paste or drop a script on the left; see it structured live on the right.
struct ImportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var initialURL: URL?
    var initialText = ""

    @State private var text = ""
    @State private var title = ""
    @State private var author = ""
    @State private var result: ParseResult?
    /// The exact text `result` was parsed from.
    @State private var resultSource = ""
    @State private var aiResult: ParseResult?
    @State private var status: String?
    @State private var progress: Double?
    @State private var error: String?
    @State private var promptCopied = false
    @State private var isDropTargeted = false
    @State private var parseTask: Task<Void, Never>?
    @State private var aiTask: Task<Void, Never>?
    @State private var creating = false

    private var shown: ParseResult? { aiResult ?? result }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                source
                    .frame(minWidth: 360, idealWidth: 440)
                Divider()
                preview
                    .frame(minWidth: 380, idealWidth: 480)
                    .background(.background)
            }
            Divider()
            footer
        }
        .frame(minWidth: 860, minHeight: 600)
        .onAppear {
            if let initialURL { load(initialURL) } else if !initialText.isEmpty { text = initialText }
        }
        .onChange(of: text) { _, _ in scheduleParse() }
        .onDisappear { parseTask?.cancel(); aiTask?.cancel() }
    }

    // MARK: Source pane

    private var source: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Add a Script").font(.title2.bold())
                Spacer()
                Button(promptCopied ? "Copied" : "Copy AI Prompt", systemImage: promptCopied ? "checkmark" : "doc.on.clipboard") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(FormattingPrompt.text, forType: .string)
                    promptCopied = true
                    Task { try? await Task.sleep(for: .seconds(2)); promptCopied = false }
                }
                .help("Copies a prompt for ChatGPT, Claude or Gemini: paste it with your script (or attach the PDF), then paste the reply here. It lays the script out exactly the way Line Learner reads best.")
                Button("Choose File…", systemImage: "doc.badge.plus") {
                    if let url = model.openFilePanel() { load(url) }
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                if text.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Paste your script here, or drop a file.")
                            .font(.title3.weight(.medium))
                        Text("PDF (even scanned) · Word · Final Draft · Fountain · RTF · text · photos of pages")
                            .font(.callout)
                        Text("""
                        Any common layout works:

                        KID
                        (whispering)
                        Mom?

                        — or —

                        HAMLET: To be, or not to be…
                        """)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.top, 8)
                    }
                    .foregroundStyle(.tertiary)
                    // Line the headline up with the caret (the editor's 10 pt padding plus the text
                    // view's 5 pt line padding), so the caret sits centred on it rather than above.
                    .padding(.leading, 15).padding(.trailing, 16).padding(.top, 8)
                    .allowsHitTesting(false)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(.background))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.12),
                                                                      style: StrokeStyle(lineWidth: isDropTargeted ? 2.5 : 1, dash: isDropTargeted ? [6] : [])))
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                load(url)
                return true
            } isTargeted: { isDropTargeted = $0 }

            if let status {
                HStack(spacing: 8) {
                    if let progress { ProgressView(value: progress).frame(width: 120) } else { ProgressView().controlSize(.small) }
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
        .padding(20)
        .background(.background.secondary)
    }

    // MARK: Preview pane

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let shown {
                stats(shown)
                    .padding(20)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown.blocks.prefix(400)) { block in
                            PreviewRow(block: block, role: shown.characters.first { $0.id == block.characterID })
                        }
                        if shown.blocks.count > 400 {
                            Text("…and \(shown.blocks.count - 400) more blocks").foregroundStyle(.secondary).padding()
                        }
                    }
                    .padding(.vertical, 12)
                }
            } else {
                ContentUnavailableView("Live Preview", systemImage: "wand.and.rays",
                                       description: Text("As soon as there's text, you'll see it split into scenes, stage directions and each character's lines."))
            }
        }
    }

    private func stats(_ r: ParseResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(aiResult != nil ? "Structured with AI" : "Detected: \(r.format.rawValue)")
                    .font(.headline)
                Spacer()
                ConfidenceBadge(confidence: r.confidence, uncertain: r.uncertainBlockCount)
            }
            HStack(spacing: 16) {
                Stat(value: r.characters.count, label: "characters")
                Stat(value: r.blocks.filter { $0.kind == .dialogue }.count, label: "lines")
                Stat(value: r.blocks.filter { $0.kind == .direction }.count, label: "directions")
                let parsed = Script(title: "", characters: r.characters, blocks: r.blocks)
                if parsed.acts.contains(where: \.isAct) {
                    Stat(value: parsed.acts.filter(\.isAct).count, label: "acts")
                }
                Stat(value: max(1, parsed.sceneCount), label: "scenes")
            }
            WordFlow(spacing: 6, lineSpacing: 6) {
                ForEach(r.characters) { role in
                    Chip(text: role.displayName, color: Theme.color(for: role))
                }
            }
            aiButton
        }
    }

    @ViewBuilder private var aiButton: some View {
        let engine = model.settings.analysisEngine
        if engine != .rulesOnly {
            HStack {
                Button {
                    runAI()
                } label: {
                    Label(aiResult == nil ? "Improve with AI" : "Re-run AI", systemImage: "sparkles")
                }
                .disabled(aiTask != nil || text.isEmpty)
                Text(engine == .onDevice ? "On-device · private · free" : model.settings.openRouterChatModel)
                    .font(.caption).foregroundStyle(.secondary)
                if aiResult != nil {
                    Spacer()
                    Button("Use Rules Result") { aiResult = nil }.controlSize(.small)
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).frame(maxWidth: 280)
            TextField("Author (optional)", text: $author).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button {
                create()
            } label: {
                if creating { ProgressView().controlSize(.small) } else { Text("Create Script") }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled((shown?.blocks.isEmpty ?? true) || creating)
        }
        .padding(16)
    }

    // MARK: Actions

    private func load(_ url: URL) {
        error = nil
        if url.pathExtension.lowercased() == ScriptPackage.fileExtension {
            status = "Importing script and audio…"
            Task {
                do {
                    try await model.importPackage(url)
                    status = nil
                    dismiss()
                } catch {
                    status = nil
                    self.error = error.localizedDescription
                }
            }
            return
        }
        if url.pathExtension.lowercased() == ScriptStore.fileExtension {
            do {
                let script = try model.store.importShared(from: url)
                model.selectedScriptID = script.id
                dismiss()
            } catch { self.error = error.localizedDescription }
            return
        }
        status = "Reading \(url.lastPathComponent)…"
        progress = nil
        Task {
            do {
                let extracted = try await ScriptImporter.text(from: url) { p in
                    Task { @MainActor in status = p.message; progress = p.fraction }
                }
                text = extracted
                if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
                status = nil
            } catch {
                status = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func scheduleParse() {
        parseTask?.cancel()
        // The text changed: an AI pass over the old text no longer applies.
        aiTask?.cancel()
        aiTask = nil
        aiResult = nil
        let snapshot = text
        parseTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let parsed = await Self.parse(snapshot)
            guard !Task.isCancelled else { return }
            let previousTitle = result?.title
            result = snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : parsed
            resultSource = snapshot
            // Follow the detected title unless the user typed their own.
            if let t = parsed.title, title.isEmpty || title == previousTitle { title = t }
            if let a = parsed.author, author.isEmpty { author = a }
        }
    }

    @concurrent
    nonisolated private static func parse(_ text: String) async -> ParseResult {
        ScriptParser().parse(text)
    }

    private func runAI() {
        guard let result else { return }
        let client: any LLMClient
        do {
            client = try model.analysisClient()
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        status = "Analysing with \(client.name)…"
        progress = 0
        // The text the result was parsed from, so line numbers and labels line up.
        let raw = resultSource
        aiTask = Task {
            defer { aiTask = nil; status = nil; progress = nil }
            do {
                let refinement = try await ScriptAnalyzer.refine(raw: raw, fallback: result, client: client) { p in
                    Task { @MainActor in progress = p }
                }
                guard !Task.isCancelled, resultSource == raw else { return }
                aiResult = refinement.result
                error = refinement.summary
            } catch is CancellationError {
            } catch {
                self.error = "AI analysis failed: \(error.localizedDescription) The built-in result is still available."
            }
        }
    }

    private func create() {
        guard let shown else { return }
        creating = true
        Task {
            await model.createScript(from: shown, title: title, author: author, source: resultSource)
            creating = false
            dismiss()
        }
    }
}

// MARK: - Pieces

private struct PreviewRow: View {
    let block: Block
    let role: Role?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                switch block.kind {
                case .sceneHeading: Image(systemName: "film").foregroundStyle(.primary)
                case .direction: Image(systemName: "text.alignleft").foregroundStyle(.tertiary)
                case .transition: Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                case .dialogue: Circle().fill(Theme.color(for: role)).frame(width: 8, height: 8)
                }
            }
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                if block.kind == .dialogue {
                    Text(role?.name ?? "?").font(.caption.weight(.bold)).foregroundStyle(Theme.color(for: role))
                }
                Text(block.plainText)
                    .font(block.kind == .sceneHeading ? .callout.weight(.bold) : block.kind == .direction ? .callout.italic() : .callout)
                    .foregroundStyle(block.kind == .direction ? .secondary : .primary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            if block.confidence < ScriptParser.reviewThreshold {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(Theme.warning).help("Uncertain — you can fix it after creating")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }
}

private struct Stat: View {
    let value: Int
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(.title2.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ConfidenceBadge: View {
    let confidence: Double
    let uncertain: Int
    var body: some View {
        let color = confidence >= 0.85 ? Theme.go : confidence >= 0.65 ? Color.orange : Color.red
        HStack(spacing: 6) {
            // A whole symbol, not a partly-filled ring: "Looks great" at 90% read as unfinished.
            Image(systemName: uncertain == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(color)
            Text(uncertain == 0 ? "Looks great" : "\(uncertain) to review")
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
        }
        .help("How confident Line Learner is about the structure: \(Int(confidence * 100))%")
    }
}
