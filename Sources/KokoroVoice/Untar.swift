import CBZip2
import Foundation

/// Unpacks a .tar.bz2 in-process (iPhone has no `tar` to run), streaming, so a 350 MB archive
/// never sits in memory. Regular files and folders only: links and devices are skipped, and
/// nothing is written outside the destination.
enum Untar {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The download couldn't be unpacked." }
    }

    /// Writes what's under `root` in the archive into `destination`.
    static func extract(_ archive: URL, root: String, to destination: URL) throws {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        var writer = Writer(root: root, destination: destination)
        var stream = bz_stream()
        guard BZ2_bzDecompressInit(&stream, 0, 0) == BZ_OK else { throw Failure() }
        defer { BZ2_bzDecompressEnd(&stream) }
        let chunk = 1 << 20
        var output = [CChar](repeating: 0, count: chunk)
        var finished = false
        while !finished, var data = try input.read(upToCount: chunk), !data.isEmpty {
            try Task.checkCancellation()
            try data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                stream.next_in = bytes.baseAddress?.assumingMemoryBound(to: CChar.self)
                stream.avail_in = UInt32(bytes.count)
                while stream.avail_in > 0, !finished {
                    let status: Int32 = output.withUnsafeMutableBufferPointer { out in
                        stream.next_out = out.baseAddress
                        stream.avail_out = UInt32(chunk)
                        return BZ2_bzDecompress(&stream)
                    }
                    guard status == BZ_OK || status == BZ_STREAM_END else { throw Failure() }
                    let produced = chunk - Int(stream.avail_out)
                    if produced > 0 {
                        try output.withUnsafeBytes { try writer.take($0.prefix(produced)) }
                    }
                    if status == BZ_STREAM_END { finished = true }
                }
            }
        }
        guard finished, writer.isComplete else { throw Failure() }
    }

    /// Takes the tar stream as it's decompressed and writes the files out.
    private struct Writer {
        let root: String
        let destination: URL
        private var header = [UInt8]()
        /// The entry being read: bytes of content left, then padding to the next 512.
        private var remaining = 0
        private var padding = 0
        private var file: FileHandle?
        /// Content kept instead of written: a long name for the next entry.
        private var captured: [UInt8]?
        private var capturedKind: UInt8 = 0
        private var nextName: String?
        private var ended = false

        init(root: String, destination: URL) {
            self.root = root
            self.destination = destination
        }

        var isComplete: Bool { remaining == 0 && file == nil }

        mutating func take(_ bytes: Slice<UnsafeRawBufferPointer>) throws {
            var bytes = bytes[...]
            while !bytes.isEmpty, !ended {
                if remaining > 0 {
                    let part = bytes.prefix(remaining)
                    if captured != nil { captured?.append(contentsOf: part) } else { try file?.write(contentsOf: Data(part)) }
                    remaining -= part.count
                    bytes = bytes.dropFirst(part.count)
                    if remaining == 0 { try finishEntry() }
                } else if padding > 0 {
                    let skip = min(padding, bytes.count)
                    padding -= skip
                    bytes = bytes.dropFirst(skip)
                } else {
                    let part = bytes.prefix(512 - header.count)
                    header.append(contentsOf: part)
                    bytes = bytes.dropFirst(part.count)
                    if header.count == 512 {
                        try startEntry(header)
                        header.removeAll(keepingCapacity: true)
                    }
                }
            }
        }

        private mutating func startEntry(_ block: [UInt8]) throws {
            // Two empty blocks end the archive; one is enough to stop.
            guard block.contains(where: { $0 != 0 }) else { ended = true; return }
            func text(_ range: Range<Int>) -> String {
                String(decoding: block[range].prefix { $0 != 0 }, as: UTF8.self)
            }
            guard let size = Int(text(124..<136).trimmingCharacters(in: .whitespaces), radix: 8) else { throw Failure() }
            let kind = block[156]
            var name = text(0..<100)
            if text(257..<262) == "ustar", case let prefix = text(345..<500), !prefix.isEmpty { name = prefix + "/" + name }
            if let long = nextName { name = long; nextName = nil }
            remaining = size
            padding = (512 - size % 512) % 512
            switch kind {
            case UInt8(ascii: "L"), UInt8(ascii: "x"):
                captured = []
                capturedKind = kind
            case UInt8(ascii: "0"), 0:
                if let url = target(name) {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Failure() }
                    file = try FileHandle(forWritingTo: url)
                }
            case UInt8(ascii: "5"):
                if let url = target(name) { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            default:
                break // links, devices, global headers: their content (if any) is skipped
            }
            if remaining == 0 { try finishEntry() }
        }

        private mutating func finishEntry() throws {
            try file?.close()
            file = nil
            guard let content = captured else { return }
            captured = nil
            let text = String(decoding: content, as: UTF8.self)
            if capturedKind == UInt8(ascii: "L") {
                nextName = text.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            } else {
                // pax records: "<length> key=value\n"
                for record in text.split(separator: "\n") {
                    guard let space = record.firstIndex(of: " ") else { continue }
                    let pair = record[record.index(after: space)...]
                    if pair.hasPrefix("path=") { nextName = String(pair.dropFirst(5)) }
                }
            }
        }

        /// Where an entry goes, or nil if it isn't under `root` or would land outside the destination.
        private func target(_ name: String) -> URL? {
            var parts = name.split(separator: "/").filter { $0 != "." }
            guard !name.hasPrefix("/"), !parts.contains(".."), parts.first.map(String.init) == root else { return nil }
            parts.removeFirst()
            guard !parts.isEmpty else { return nil }
            return destination.appendingPathComponent(parts.joined(separator: "/"))
        }
    }
}
