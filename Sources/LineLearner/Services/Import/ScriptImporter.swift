import AppKit
import Foundation
import UniformTypeIdentifiers
import LineLearnerCore

/// Turns any supported file into plain script text for the parser: the formats the iPhone reads
/// too (`ScriptText`: text, PDF, Final Draft, scans), plus Word and the rest of AppKit's text system.
nonisolated enum ScriptImporter {
    static let supportedTypes: [UTType] = [
        .plainText, .utf8PlainText, .rtf, .pdf, .image, .png, .jpeg, .heic,
        UTType(filenameExtension: "docx") ?? .data,
        UTType(filenameExtension: "doc") ?? .data,
        UTType(filenameExtension: "fdx") ?? .xml,
        UTType(filenameExtension: "fountain") ?? .plainText,
        UTType(filenameExtension: "md") ?? .plainText,
        UTType(filenameExtension: SharedFile.fileExtension) ?? .data,
        UTType(filenameExtension: "linelearner") ?? .json,
        UTType(filenameExtension: "linelearnerpack") ?? .zip,
    ]

    typealias Progress = ScriptText.Progress

    @concurrent
    static func text(from url: URL, progress: @Sendable @escaping (Progress) -> Void = { _ in }) async throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if let text = try await ScriptText.text(from: url, progress: progress) {
            return try ScriptText.checked(text)
        }
        let text: String
        switch ext {
        case "rtf", "rtfd", "doc", "docx", "odt", "wordml":
            text = try attributedText(url)
        case let ext where ScriptText.imageExtensions.contains(ext):
            progress(Progress(message: "Reading text from image…"))
            guard let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw ScriptText.ImportError.unreadable("not an image")
            }
            text = try await OCR.recognize(image)
        default:
            if let t = try? ScriptText.readText(url) { text = t } else { throw ScriptText.ImportError.unsupported(ext) }
        }
        return try ScriptText.checked(text)
    }

    /// Word, RTF, ODT and HTML via AppKit's text system — no third-party dependency.
    private static func attributedText(_ url: URL) throws -> String {
        do {
            let attributed = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
            return ScriptText.markItalicRuns(attributed) { ($0 as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) ?? false }
        } catch {
            throw ScriptText.ImportError.unreadable(error.localizedDescription)
        }
    }
}
