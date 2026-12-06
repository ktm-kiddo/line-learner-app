import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import LineLearnerCore

/// A script as a file to send (AirDrop, Messages, Mail): the script and its cast, no audio.
/// Greenroom on iPhone reads it with the same Kokoro voices, so there's nothing else to send.
nonisolated struct ScriptFile: Transferable {
    static let type = UTType(exportedAs: "org.linelearner.script", conformingTo: .json)
    let script: Script

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: type) { file in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Send-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A file name can't have a slash or colon; the title is the name the other device shows.
            let name = file.script.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let url = folder.appendingPathComponent(name.isEmpty ? "Script" : name).appendingPathExtension(ScriptStore.fileExtension)
            try ScriptStore.encoder.encode(file.script).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// "Send Script": the share menu for a script, to AirDrop it to an iPhone and so on.
struct SendScriptLink: View {
    let script: Script

    var body: some View {
        ShareLink(item: ScriptFile(script: script), preview: SharePreview(script.title)) {
            Label("Send Script", systemImage: "iphone.and.arrow.forward")
        }
        .help("Send this script to your iPhone (AirDrop) or to someone else. It's read there by the same voices.")
    }
}
