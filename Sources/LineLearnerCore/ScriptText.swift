#if canImport(PDFKit) && canImport(Vision)
import CoreGraphics
import Foundation
import PDFKit
import Vision

/// Turns script files into plain text for the parser, on the Mac and the iPhone alike (each app
/// adds the formats only its own system reads, such as Word on the Mac).
///
/// Everything happens on-device. Scanned PDFs and photos of paper scripts go through Vision OCR,
/// because school scripts are very often photocopies.
public nonisolated enum ScriptText {
    public enum ImportError: LocalizedError {
        case unsupported(String)
        case empty
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .unsupported(let ext): "“.\(ext)” files aren't supported yet. Try PDF, Final Draft, Fountain, RTF or plain text."
            case .empty: "No text was found in that file."
            case .unreadable(let why): "The file couldn't be read: \(why)"
            }
        }
    }

    public struct Progress: Sendable {
        public var message: String
        public var fraction: Double?
        public init(message: String, fraction: Double? = nil) { (self.message, self.fraction) = (message, fraction) }
    }

    public static let textExtensions: Set<String> = ["txt", "text", "fountain", "spmd", "md", "markdown"]
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "bmp"]

    /// Text, PDF and Final Draft files; nil for any other kind, which the app reads itself.
    public static func text(from url: URL, progress: @Sendable @escaping (Progress) -> Void = { _ in }) async throws -> String? {
        switch url.pathExtension.lowercased() {
        case let ext where textExtensions.contains(ext): try readText(url)
        case "pdf": try await pdfText(url, progress: progress)
        case "fdx": try FinalDraftReader.text(from: Data(contentsOf: url))
        default: nil
        }
    }

    /// Checks something was found, and tidies the ends.
    public static func checked(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.empty }
        return trimmed
    }

    public static func readText(_ url: URL) throws -> String {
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

    /// Wraps whole lines set in italics (the usual way stage directions are set) in brackets, so
    /// the parser keeps them apart. `isItalic` reads a run's font, which each platform types differently.
    public static func markItalicRuns(_ attributed: NSAttributedString, isItalic: (Any?) -> Bool) -> String {
        var out = ""
        let full = attributed.string as NSString
        attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            let chunk = full.substring(with: range)
            let italic = isItalic(value)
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
    public static func pdfText(_ url: URL, progress: @Sendable @escaping (Progress) -> Void) async throws -> String {
        guard let document = PDFDocument(url: url) else { throw ImportError.unreadable("not a valid PDF") }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { pages.append(""); continue }
            progress(Progress(message: "Reading page \(index + 1) of \(document.pageCount)…", fraction: Double(index) / Double(document.pageCount)))
            let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.count > 20 {
                pages.append(text)
            } else if let image = render(page) {
                progress(Progress(message: "Scanning page \(index + 1) of \(document.pageCount)…", fraction: Double(index) / Double(document.pageCount)))
                pages.append(try await OCR.recognize(image))
            } else {
                pages.append("") // keeps every page in its place, for the page numbers
            }
        }
        // Each page headed by "=== Page N ===", so the script remembers where its pages begin.
        return PageMarker.join(pages)
    }

    /// Photos or scans of pages, in order.
    public static func text(fromPages images: [CGImage], progress: @Sendable @escaping (Progress) -> Void = { _ in }) async throws -> String {
        var pages: [String] = []
        for (index, image) in images.enumerated() {
            progress(Progress(message: "Reading page \(index + 1) of \(images.count)…", fraction: Double(index) / Double(images.count)))
            pages.append(try await OCR.recognize(image))
        }
        return PageMarker.join(pages)
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2.5
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }
}

// MARK: - OCR

public nonisolated enum OCR {
    /// Accurate text recognition that preserves line structure (crucial for cue detection).
    public static func recognize(_ image: CGImage) async throws -> String {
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
public nonisolated final class FinalDraftReader: NSObject, XMLParserDelegate {
    private var out = ""
    /// Open paragraphs, innermost last: dual dialogue nests paragraphs inside a paragraph.
    private var stack: [(type: String, text: String)] = []
    /// Title page and notes aren't part of the play.
    private var skipDepth = 0

    public static func text(from data: Data) throws -> String {
        let reader = FinalDraftReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw ScriptText.ImportError.unreadable(parser.parserError?.localizedDescription ?? "invalid XML") }
        return reader.out
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if ["TitlePage", "ScriptNotes", "HeaderAndFooter", "SmartType"].contains(name) { skipDepth += 1 }
        if name == "Paragraph", skipDepth == 0 {
            stack.append((attributes["Type"] ?? "Action", ""))
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if skipDepth == 0, !stack.isEmpty { stack[stack.count - 1].text += string }
    }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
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
#endif
