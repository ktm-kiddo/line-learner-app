import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

/// A script as a file to send (AirDrop, Messages, Mail): the script and its cast, no audio.
/// Greenroom on iPhone reads it with the same Kokoro voices, so there's nothing else to send.
nonisolated struct ScriptFile: Transferable {
    /// `.greenroom`, shared with packages (which one a file is comes from its contents).
    static let type = UTType(exportedAs: "org.greenroom.file", conformingTo: .data)
    let script: Script

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: type) { file in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Send-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A file name can't have a slash or colon; the title is the name the other device shows.
            let name = file.script.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let url = folder.appendingPathComponent(name.isEmpty ? "Script" : name).appendingPathExtension(SharedFile.fileExtension)
            try ScriptStore.encoder.encode(file.script).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// "Send Script": the share menu for a script, to AirDrop it to an iPhone and so on, and beside it
/// "Send Script with Audio…", which packs the script with every clip already made for it.
struct SendScriptLink: View {
    @Environment(AppModel.self) private var model
    let script: Script

    var body: some View {
        ShareLink(item: ScriptFile(script: script), preview: SharePreview(script.title)) {
            Label("Send Script", systemImage: "iphone.and.arrow.forward")
        }
        .help("Send this script without audio to your iPhone (AirDrop) or to someone else. It's read there by the same voices.")
        Button("Send Script with Audio…", systemImage: "shippingbox") { model.sendingWithAudio = script.id }
            .help("Send this script with all the audio made for it, so the other device plays every line without making it again.")
    }
}

/// "Send Script with Audio": packs the script and its saved audio into one `.greenroom`
/// (with progress: a long script's audio runs to hundreds of MB), then offers the share menu.
/// The progress lives in this sheet's own state, so each step redraws only the sheet.
struct SendWithAudioView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let script: Script

    private enum Stage { case gathering, packing, done(URL, lines: Int, of: Int, size: Int64), failed(String) }
    @State private var stage = Stage.gathering
    @State private var done: Int64 = 0
    @State private var total: Int64 = 0
    @State private var files = 0

    private var isWorking: Bool {
        switch stage { case .gathering, .packing: true; default: false }
    }

    var body: some View {
        VStack(spacing: 18) {
            icon
            VStack(spacing: 6) {
                Text(headline).font(.title3.bold()).multilineTextAlignment(.center)
                Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isWorking {
                VStack(spacing: 6) {
                    ProgressView(value: fraction).progressViewStyle(.linear)
                    HStack {
                        Text(stepLabel)
                        Spacer()
                        Text(total > 0 ? "\(fileSize(done)) of \(fileSize(total))" : "").monospacedDigit()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            buttons
        }
        .padding(28)
        .frame(width: 440)
        .interactiveDismissDisabled(isWorking)
        .task { await pack() }
    }

    // MARK: Packing

    private func pack() async {
        let folder = Self.sendFolder().appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = script.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent(name.isEmpty ? "Script" : name).appendingPathExtension(ScriptPackage.fileExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let requests = model.audioRequests(for: script)
            let count = try await ScriptPackage.export(script, requests: requests, voices: model.voices,
                                                       cueWords: RehearsalDefaults.cueWords, to: url) { p in
                guard isWorking else { return }
                stage = p.stage == .gathering ? .gathering : .packing
                (done, total, files) = (p.done, p.total, p.files)
            }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            stage = .done(url, lines: count, of: requests.count, size: size)
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            stage = .failed(error.localizedDescription)
        }
    }

    /// Where packages wait to be sent. Each is left until the next send (AirDrop may still be
    /// reading one after this sheet closes), then cleared: they can be hundreds of MB each.
    private static func sendFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SendWithAudio", isDirectory: true)
        let old = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in old {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < Date().addingTimeInterval(-3600) { try? FileManager.default.removeItem(at: item) }
        }
        return folder
    }

    // MARK: Parts

    @ViewBuilder private var icon: some View {
        switch stage {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54)).foregroundStyle(Theme.go)
                .symbolEffect(.bounce, options: .nonRepeating)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 50)).foregroundStyle(Theme.warning)
        default:
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 50))
                .foregroundStyle(LinearGradient(colors: [Theme.color(forIndex: 0), Theme.color(forIndex: 3)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .symbolEffect(.pulse, options: .repeating)
        }
    }

    private var headline: String {
        switch stage {
        case .gathering, .packing: "Packing “\(script.title)”"
        case .done: "Ready to send"
        case .failed: "Couldn't pack the script"
        }
    }

    private var detail: String {
        switch stage {
        case .gathering, .packing:
            return "The script and \(counted(files, "audio file")) go into one file, so the other device plays every line without making it again."
        case let .done(_, lines, total, size):
            let bytes = fileSize(size)
            if lines == 0 { return "No audio has been made for this script yet, so it goes without any (\(bytes)). Prepare All Audio first to include it." }
            return lines < total
                ? "The script and \(lines) of \(total) lines of audio (\(bytes)). The other \(total - lines) are made when they're played; Prepare All Audio first to include them."
                : "The script and all \(lines) lines of audio (\(bytes))."
        case let .failed(message):
            return message
        }
    }

    private var stepLabel: String {
        if case .gathering = stage { return "Step 1 of 2 · Gathering audio" }
        return "Step 2 of 2 · Packing"
    }

    /// Gathering is quick (copies are clones), packing writes every byte again: weight them to match.
    private var fraction: Double {
        let part = total > 0 ? Double(done) / Double(total) : 0
        if case .gathering = stage { return 0.1 * part }
        return 0.1 + 0.9 * part
    }

    @ViewBuilder private var buttons: some View {
        switch stage {
        case .gathering, .packing:
            // Closing the sheet cancels its task, and with it the packing.
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        case let .done(url, _, _, _):
            HStack {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                ShareLink(item: url, preview: SharePreview(script.title)) {
                    Label("Send…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        case .failed:
            Button("Close") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }
}
