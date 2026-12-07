#if !os(watchOS)
import PhotosUI
import SwiftUI
import LineLearnerCore
#if os(iOS)
import VisionKit
#endif

/// Adds a script on this phone, with no Mac: from a file (PDF, Final Draft, Fountain, RTF, text),
/// a scan of paper pages, photos of them, or pasted text. Greenroom lays it out (who says what,
/// stage directions, scenes) and shows what it found before adding it.
struct AddScriptView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// A file to start from (opened in Greenroom from another app).
    var initialURL: URL?

    @State private var text = ""
    @State private var title = ""
    @State private var author = ""
    @State private var result: ParseResult?
    @State private var parsedText = ""
    @State private var status: String?
    @State private var progress: Double?
    @State private var error: String?
    @State private var choosingFile = false
    @State private var scanning = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var editing = false
    @State private var promptCopied = false
    @State private var parseTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                if let status {
                    working(status)
                } else if let result {
                    review(result)
                } else {
                    choose
                }
            }
            .navigationTitle("Add a Script")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if result != nil, status == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { add() }
                            .fontWeight(.semibold)
                            .disabled(result?.blocks.isEmpty ?? true)
                    }
                }
            }
            .navigationDestination(isPresented: $editing) { editor }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: ScriptReader.fileTypes) { picked in
            if case .success(let url) = picked { read(url) }
        }
        .onChange(of: photos) { _, items in if !items.isEmpty { read(items) } }
        #if os(iOS)
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { pages in
                scanning = false
                if !pages.isEmpty { read(pages) }
            }
            .ignoresSafeArea()
        }
        #endif
        .onChange(of: text) { _, _ in scheduleParse() }
        .task { if let initialURL { read(initialURL) } }
        .onDisappear { parseTask?.cancel() }
    }

    // MARK: Choosing where it comes from

    private var choose: some View {
        Form {
            Group {
                Section {
                    // Plain, so only the icons take the tint and the names read as text.
                    Group {
                        Button { choosingFile = true } label: {
                            Choice(symbol: "doc.badge.plus", title: "Choose a File", detail: "PDF, Final Draft, Fountain, RTF or text")
                        }
                        #if os(iOS)
                        if VNDocumentCameraViewController.isSupported {
                            Button { scanning = true } label: {
                                Choice(symbol: "doc.viewfinder", title: "Scan Pages", detail: "Point the camera at a paper script")
                            }
                        }
                        #endif
                        PhotosPicker(selection: $photos, maxSelectionCount: 60, matching: .images) {
                            Choice(symbol: "photo.on.rectangle", title: "Photos of Pages", detail: "Pages you've already photographed, in order")
                        }
                        Button { editing = true } label: {
                            Choice(symbol: "doc.on.clipboard", title: "Paste or Type Text", detail: "From an email, a website or a document")
                        }
                    }
                    .buttonStyle(.plain)
                } footer: {
                    Text("Everything is read on this \(Screen.deviceName). Word documents: save them as a PDF first.")
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Messy script, or a hard-to-read scan?", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                        Text("Copy this prompt into ChatGPT, Claude or Gemini along with your script, then paste the reply into Greenroom.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        // Side by side, or one above the other when the text is large.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { promptButton; pasteReplyButton }
                            VStack(alignment: .leading, spacing: 10) { promptButton; pasteReplyButton }
                        }
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("Greenroom on a Mac can also make the cast's voices with AI voice models and share the script here with them.")
                }
            }
            .listRowBackground(model.theme.card)
        }
        .themedList(model.theme)
    }

    private var promptButton: some View {
        Button(promptCopied ? "Copied" : "Copy AI Prompt", systemImage: promptCopied ? "checkmark" : "doc.on.clipboard") {
            #if os(iOS)
            UIPasteboard.general.string = FormattingPrompt.text
            #endif
            promptCopied = true
            Task { try? await Task.sleep(for: .seconds(2)); promptCopied = false }
        }
        .buttonStyle(.bordered)
    }

    /// Where the chatbot's reply goes: the text editor, with its Paste button. (Not read from the
    /// clipboard here: that asks permission every time.)
    private var pasteReplyButton: some View {
        Button("Paste the Reply", systemImage: "arrow.down.doc") { editing = true }
        .buttonStyle(.borderedProminent)
    }

    private func working(_ status: String) -> some View {
        VStack(spacing: 14) {
            if let progress { ProgressView(value: progress).frame(maxWidth: 240) } else { ProgressView() }
            Text(status).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Text

    private var editor: some View {
        TextEditor(text: $text)
            .font(.system(.callout, design: .monospaced))
            .padding(.horizontal, 12)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Paste the script here.\n\nAny common layout works:\n\nKID\n(whispering)\nMom?\n\n— or —\n\nHAMLET: To be, or not to be…")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17).padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle(result == nil ? "Paste Text" : "Edit Text")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { editing = false }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                #if os(iOS)
                ToolbarItem(placement: .bottomBar) {
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first { text = text.isEmpty ? pasted : text + "\n" + pasted }
                    }
                }
                #endif
            }
    }

    // MARK: What was found

    private func review(_ r: ParseResult) -> some View {
        let parsed = Script(title: "", characters: r.characters, blocks: r.blocks)
        let lines = r.blocks.filter { $0.kind == .dialogue }.count
        return Form {
            Group {
                Section {
                    TextField("Title", text: $title)
                    TextField("Author (optional)", text: $author)
                }
                Section {
                    LabeledContent("Layout", value: r.format.rawValue)
                    LabeledContent("Found", value: [counted(r.characters.filter(\.isIndividual).count, "character"), counted(lines, "line"),
                                                    counted(max(1, parsed.sceneCount), "scene")].joined(separator: " · "))
                    if !r.characters.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(r.characters.filter(\.isIndividual)) { role in
                                    Text(role.displayName)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .foregroundStyle(Theme.color(for: role))
                                        .background(Capsule().fill(Theme.color(for: role).opacity(0.14)))
                                }
                            }
                        }
                    }
                } header: {
                    Text("What Greenroom Found")
                } footer: {
                    if r.uncertainBlockCount > 0 {
                        Text("\(counted(r.uncertainBlockCount, "part")) of it may not be laid out right (marked below). You can edit the text, or have a chatbot tidy it up first.")
                    } else if lines == 0 {
                        Text("No one's lines were found. Edit the text so each line starts with who says it, like “HAMLET: To be…”.")
                    }
                }
                Section {
                    ForEach(r.blocks.prefix(80)) { block in
                        PreviewRow(block: block, role: r.characters.first { $0.id == block.characterID })
                    }
                    if r.blocks.count > 80 {
                        Text("…and \(r.blocks.count - 80) more").font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Preview")
                }
                Section {
                    Button("Edit the Text", systemImage: "pencil") { editing = true }
                    if r.uncertainBlockCount > 0 { promptButton }
                }
            }
            .listRowBackground(model.theme.card)
        }
        .themedList(model.theme)
    }

    // MARK: Reading

    private func read(_ url: URL) {
        if SharedFile.isShared(url) {
            // Greenroom's own files go straight in, with any voices from the Mac.
            dismiss()
            model.open(url)
            return
        }
        if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
        extract("Reading \(url.lastPathComponent)…") { report in
            // Files opened from other apps are copied into Documents/Inbox: once read, the copy isn't needed.
            defer { if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) } }
            return try await ScriptReader.text(from: url, progress: report)
        }
    }

    private func read(_ items: [PhotosPickerItem]) {
        photos = []
        extract("Reading the photos…") { report in
            var images: [CGImage] = []
            for item in items {
                if let data = try await item.loadTransferable(type: Data.self), let image = ScriptReader.image(from: data) { images.append(image) }
            }
            return try ScriptText.checked(try await ScriptText.text(fromPages: images, progress: report))
        }
    }

    private func read(_ pages: [CGImage]) {
        extract("Reading the pages…") { report in
            try ScriptText.checked(try await ScriptText.text(fromPages: pages, progress: report))
        }
    }

    private func extract(_ message: String, _ work: @escaping (@escaping @Sendable (ScriptText.Progress) -> Void) async throws -> String) {
        error = nil
        status = message
        progress = nil
        Task {
            do {
                let found = try await work { p in Task { @MainActor in status = p.message; progress = p.fraction } }
                result = await ScriptReader.parse(found)
                parsedText = found
                text = found
                if let t = result?.title { title = t }
                if let a = result?.author, author.isEmpty { author = a }
            } catch {
                self.error = error.localizedDescription
            }
            status = nil
        }
    }

    /// Typing or editing the text lays it out again, a moment after you stop.
    private func scheduleParse() {
        guard text != parsedText else { return }
        parseTask?.cancel()
        let snapshot = text
        parseTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let parsed = await ScriptReader.parse(snapshot)
            guard !Task.isCancelled else { return }
            let previousTitle = result?.title
            result = snapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : parsed
            parsedText = snapshot
            if let t = parsed.title, title.isEmpty || title == previousTitle { title = t }
            if let a = parsed.author, author.isEmpty { author = a }
        }
    }

    private func add() {
        guard let result else { return }
        dismiss()
        model.add(result, title: title, author: author, source: parsedText)
    }
}

// MARK: - Pieces

private struct Choice: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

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
            .font(.caption)
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                if block.kind == .dialogue {
                    Text(role?.displayName ?? "?").font(.caption.weight(.bold)).foregroundStyle(Theme.color(for: role))
                }
                Text(block.plainText)
                    .font(block.kind == .sceneHeading ? .footnote.weight(.bold) : block.kind == .direction ? .footnote.italic() : .footnote)
                    .foregroundStyle(block.kind == .direction ? .secondary : .primary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            if block.confidence < ScriptParser.reviewThreshold {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(Theme.warning)
                    .accessibilityLabel("May not be laid out right")
            }
        }
    }
}

#if os(iOS)
/// The system's document camera: finds the page, flattens it, and hands back each one.
private struct DocumentScanner: UIViewControllerRepresentable {
    let done: ([CGImage]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([CGImage]) -> Void
        init(done: @escaping ([CGImage]) -> Void) { self.done = done }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).cgImage })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done([]) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}
#endif
#endif
