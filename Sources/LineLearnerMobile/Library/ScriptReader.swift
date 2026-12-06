#if !os(watchOS)
import Foundation
import ImageIO
import UniformTypeIdentifiers
import LineLearnerCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Reads a script file on this phone into text for the parser: what the Mac reads (`ScriptText`)
/// bar Word, which iOS has no reader for.
enum ScriptReader {
    /// What Add Script's file picker offers: scripts to read, and Greenroom's own files.
    static let fileTypes: [UTType] = [
        .pdf, .plainText, .utf8PlainText, .rtf, .image,
        UTType(filenameExtension: "fdx") ?? .xml,
        UTType(filenameExtension: "fountain") ?? .plainText,
        UTType(filenameExtension: "md") ?? .plainText,
        UTType(filenameExtension: SharedFile.fileExtension) ?? .data,
        UTType(filenameExtension: Library.scriptExtension) ?? .json,
        UTType(filenameExtension: Library.packageExtension) ?? .zip,
    ]

    @concurrent
    nonisolated static func text(from url: URL, progress: @Sendable @escaping (ScriptText.Progress) -> Void = { _ in }) async throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if let text = try await ScriptText.text(from: url, progress: progress) {
            return try ScriptText.checked(text)
        }
        let text: String
        switch ext {
        case "rtf":
            text = try rtfText(url)
        case "doc", "docx", "odt", "pages":
            throw ScriptText.ImportError.unreadable("Word and Pages documents can't be opened here. Save it as a PDF and add that instead.")
        case let ext where ScriptText.imageExtensions.contains(ext):
            guard let image = image(from: try Data(contentsOf: url)) else { throw ScriptText.ImportError.unreadable("not an image") }
            text = try await ScriptText.text(fromPages: [image], progress: progress)
        default:
            if let t = try? ScriptText.readText(url) { text = t } else { throw ScriptText.ImportError.unsupported(ext) }
        }
        return try ScriptText.checked(text)
    }

    /// A photo's pixels, whatever its format.
    nonisolated static func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Upright, as it was taken: a phone photo is often stored sideways with a note to rotate it.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 4000]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated private static func rtfText(_ url: URL) throws -> String {
        do {
            let attributed = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            return ScriptText.markItalicRuns(attributed) { font in
                #if canImport(UIKit)
                (font as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitItalic) ?? false
                #else
                (font as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) ?? false
                #endif
            }
        } catch {
            throw ScriptText.ImportError.unreadable(error.localizedDescription)
        }
    }

    @concurrent
    nonisolated static func parse(_ text: String) async -> ParseResult {
        ScriptParser().parse(text)
    }
}
#endif
