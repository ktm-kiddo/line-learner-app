import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Turns any supported file into plain script text for the parser.
///
/// Everything happens on-device. Scanned PDFs and photos of paper scripts go through Vision OCR,
/// because school scripts are very often photocopies.
nonisolated enum ScriptImporter {
    enum ImportError: LocalizedError {
        case unsupported(String)
        case empty
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let ext): "“.\(ext)” files aren't supported yet. Try PDF, Word, Final Draft, Fountain, RTF or plain text."
            case .empty: "No text was found in that file."
            case .unreadable(let why): "The file couldn't be read: \(why)"
            }
        }
    }

    static let supportedTypes: [UTType] = [
        .plainText, .utf8PlainText, .rtf, .pdf, .image, .png, .jpeg, .heic,
        UTType(filenameExtension: "docx") ?? .data,
        UTType(filenameExtension: "doc") ?? .data,
        UTType(filenameExtension: "fdx") ?? .xml,
        UTType(filenameExtension: "fountain") ?? .plainText,
        UTType(filenameExtension: "md") ?? .plainText,
        UTType(filenameExtension: "linelearner") ?? .json,
        UTType(filenameExtension: "linelearnerpack") ?? .zip,
    ]

    struct Progress: Sendable {
        var message: String
        var fraction: Double?
    }

    @concurrent
    static func text(from url: URL, progress: @Sendable @escaping (Progress) -> Void = { _ in }) async throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let text: String
        switch ext {
        case "txt", "text", "fountain", "spmd", "md", "markdown":
            text = try readText(url)
        case "rtf", "rtfd", "doc", "docx", "odt", "wordml":
            text = try attributedText(url)
        case "pdf":
            text = try await pdfText(url, progress: progress)
        case "fdx":
            text = try FinalDraftReader.text(from: Data(contentsOf: url))
        case "png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "bmp":
            progress(Progress(message: "Reading text from image…", fraction: nil))
            guard let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw ImportError.unreadable("not an image")
            }
            text = try await OCR.recognize(image)
        default:
            if let t = try? readText(url) { text = t } else { throw ImportError.unsupported(ext) }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.empty }
        return trimmed
    }

    private static func readText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        // UTF-16 only with its byte-order mark: without one, it "decodes" almost any even-length
        // file into nonsense, so Windows-1252 scripts came out as Chinese-looking garbage.
        let bom = [UInt8](data.prefix(2))
        let hasUTF16BOM = bom == [0xFF, 0xFE] || bom == [0xFE, 0xFF]
        let encodings: [String.Encoding] = (hasUTF16BOM ? [.utf16] : []) + [.utf8, .windowsCP1252, .macOSRoman, .isoLatin1]
        for encoding in encodings {
            if let s = String(data: data, encoding: encoding) { return s }
        }
        throw ImportError.unreadable("unknown text encoding")
    }

    /// Word, RTF, ODT and HTML via AppKit's text system — no third-party dependency.
    /// Italic runs (the usual way stage directions are set) are wrapped in brackets so the parser keeps them apart.
    private static func attributedText(_ url: URL) throws -> String {
        do {
            let attributed = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
            return markItalicRuns(attributed)
        } catch {
            throw ImportError.unreadable(error.localizedDescription)
        }
    }

    static func markItalicRuns(_ attributed: NSAttributedString) -> String {
        var out = ""
        let full = attributed.string as NSString
        attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            let chunk = full.substring(with: range)
            let italic = (value as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic) ?? false
            let end = range.location + range.length
            let atLineStart = out.isEmpty || out.hasSuffix("\n")
            let atLineEnd = chunk.hasSuffix("\n") || end >= full.length || full.character(at: end) == 10
            // Only whole-line italics become directions; inline emphasis ("I *hate* this") stays as-is.
            if italic, atLineStart, atLineEnd {
                out += chunk.components(separatedBy: "\n").map { line -> String in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    guard t.count > 1, !t.hasPrefix("("), !t.hasPrefix("[") else { return line }
                    return "[\(t)]"
                }.joined(separator: "\n")
            } else {
                out += chunk
            }
        }
        return out
    }

    /// Text layer first; pages without one (scans) fall back to OCR.
    private static func pdfText(_ url: URL, progress: @Sendable @escaping (Progress) -> Void) async throws -> String {
        guard let document = PDFDocument(url: url) else { throw ImportError.unreadable("not a valid PDF") }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            progress(Progress(message: "Reading page \(index + 1) of \(document.pageCount)…", fraction: Double(index) / Double(document.pageCount)))
            let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.count > 20 {
                pages.append(text)
            } else if let image = render(page) {
                progress(Progress(message: "Scanning page \(index + 1) of \(document.pageCount)…", fraction: Double(index) / Double(document.pageCount)))
                pages.append(try await OCR.recognize(image))
            }
        }
        return pages.joined(separator: "\n\n")
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2.5
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }
}

// MARK: - OCR

nonisolated enum OCR {
    /// Accurate text recognition that preserves line structure (crucial for cue detection).
    static func recognize(_ image: CGImage) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // perform() is synchronous, so read the results afterwards: no continuation to resume twice.
        try VNImageRequestHandler(cgImage: image).perform([request])
        return layout(request.results ?? [])
    }

    /// Rebuilds reading order and inserts blank lines where vertical gaps are large,
    /// so screenplay blocks stay separated.
    private static func layout(_ observations: [VNRecognizedTextObservation]) -> String {
        let pieces = observations.compactMap { obs -> (box: CGRect, text: String)? in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            return (obs.boundingBox, text)
        }
        .sorted { $0.box.midY > $1.box.midY }
        // Pieces that overlap vertically are one printed line ("HAMLET." and its speech),
        // read left to right, even when Vision splits them or their centres differ slightly.
        var rows: [[(box: CGRect, text: String)]] = []
        for piece in pieces {
            if let last = rows.last?.last, min(last.box.maxY, piece.box.maxY) - max(last.box.minY, piece.box.minY) > 0.5 * min(last.box.height, piece.box.height) {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        let lines = rows.map { row -> (box: CGRect, text: String) in
            let sorted = row.sorted { $0.box.minX < $1.box.minX }
            return (sorted.reduce(sorted[0].box) { $0.union($1.box) }, sorted.map(\.text).joined(separator: " "))
        }
        guard !lines.isEmpty else { return "" }
        let heights = lines.map(\.box.height).sorted()
        let typical = heights[heights.count / 2]
        var out = ""
        var previous: CGRect?
        for line in lines {
            if let previous, previous.minY - line.box.maxY > typical * 0.9 { out += "\n" }
            out += line.text + "\n"
            previous = line.box
        }
        return out
    }
}

// MARK: - Final Draft

/// Reads Final Draft `.fdx` XML, whose paragraphs are already typed (Scene Heading, Character, Dialogue…).
/// Output is Fountain, so the rest of the pipeline treats it like any other script — with full confidence.
nonisolated final class FinalDraftReader: NSObject, XMLParserDelegate {
    private var out = ""
    /// Open paragraphs, innermost last: dual dialogue nests paragraphs inside a paragraph.
    private var stack: [(type: String, text: String)] = []
    /// Title page and notes aren't part of the play.
    private var skipDepth = 0

    static func text(from data: Data) throws -> String {
        let reader = FinalDraftReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw ScriptImporter.ImportError.unreadable(parser.parserError?.localizedDescription ?? "invalid XML") }
        return reader.out
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if ["TitlePage", "ScriptNotes", "HeaderAndFooter", "SmartType"].contains(name) { skipDepth += 1 }
        if name == "Paragraph", skipDepth == 0 {
            stack.append((attributes["Type"] ?? "Action", ""))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if skipDepth == 0, !stack.isEmpty { stack[stack.count - 1].text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if ["TitlePage", "ScriptNotes", "HeaderAndFooter", "SmartType"].contains(name) { skipDepth = max(0, skipDepth - 1); return }
        guard name == "Paragraph", skipDepth == 0, let paragraph = stack.popLast() else { return }
        let text = paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch paragraph.type {
        case "Scene Heading": out += "\n.\(text)\n\n"
        case "Character": out += "\n@\(text)\n"
        case "Parenthetical": out += (text.hasPrefix("(") ? text : "(\(text))") + "\n"
        case "Dialogue": out += text + "\n"
        case "Transition": out += "\n> \(text)\n\n"
        default: out += "\n!\(text)\n\n"
        }
    }
}
