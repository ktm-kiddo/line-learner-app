import Compression
import Foundation

/// Reads zip archives: enough for Line Learner packages, which the Mac writes with `ditto`.
/// Handles stored and deflated entries, sizes kept only in the central directory (ditto writes
/// data descriptors), and Zip64. iOS has no `ditto` or unzip API, hence this.
///
/// Entries are streamed to disk in chunks, so a package of hundreds of megabytes never sits in memory.
nonisolated struct ZipArchive: Sendable {
    struct Entry: Sendable {
        var path: String
        var method: UInt16
        var compressedSize: UInt64
        var size: UInt64
        var localHeaderOffset: UInt64
        var isDirectory: Bool { path.hasSuffix("/") }
        /// The file's name, from the last path component.
        var name: String { String(path.split(separator: "/").last ?? "") }
        /// macOS resource-fork shadows ("__MACOSX/._x"), not real files.
        var isMetadata: Bool { path.hasPrefix("__MACOSX/") || name.hasPrefix("._") }
    }

    enum ZipError: LocalizedError {
        case notAZip, unsupported(String), corrupt(String)
        var errorDescription: String? {
            switch self {
            case .notAZip: "That file isn't a Line Learner script package."
            case .unsupported(let why): "This package uses a format Line Learner can't read (\(why))."
            case .corrupt(let why): "This package is damaged (\(why)). Try sharing it again."
            }
        }
    }

    let url: URL
    let entries: [Entry]

    init(url: URL) throws {
        self.url = url
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length >= 22 else { throw ZipError.notAZip }

        // The end-of-central-directory record sits in the last 22 bytes plus any comment (≤ 64 KB).
        let tailLength = min(length, 22 + 65_535 + 20)
        let tail = try Self.read(handle, at: length - tailLength, count: Int(tailLength))
        guard let eocd = Self.lastIndex(of: 0x0605_4b50, in: tail) else { throw ZipError.notAZip }
        var count = UInt64(tail.u16(eocd + 10))
        var directorySize = UInt64(tail.u32(eocd + 12))
        var directoryOffset = UInt64(tail.u32(eocd + 16))

        // Zip64: the real values live in another record, found through a locator just before this one.
        if count == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            guard eocd >= 20, tail.u32(eocd - 20) == 0x0706_4b50 else { throw ZipError.corrupt("no Zip64 locator") }
            let record = try Self.read(handle, at: tail.u64(eocd - 20 + 8), count: 56)
            guard record.u32(0) == 0x0606_4b50 else { throw ZipError.corrupt("no Zip64 directory") }
            count = record.u64(32)
            directorySize = record.u64(40)
            directoryOffset = record.u64(48)
        }
        guard directoryOffset + directorySize <= length else { throw ZipError.corrupt("directory past the end") }

        let directory = try Self.read(handle, at: directoryOffset, count: Int(directorySize))
        var entries: [Entry] = []
        entries.reserveCapacity(Int(count))
        var p = 0
        while entries.count < count {
            guard p + 46 <= directory.count, directory.u32(p) == 0x0201_4b50 else { throw ZipError.corrupt("bad directory entry") }
            let flags = directory.u16(p + 8)
            let method = directory.u16(p + 10)
            var compressed = UInt64(directory.u32(p + 20))
            var size = UInt64(directory.u32(p + 24))
            let nameLength = Int(directory.u16(p + 28))
            let extraLength = Int(directory.u16(p + 30))
            let commentLength = Int(directory.u16(p + 32))
            var offset = UInt64(directory.u32(p + 42))
            guard p + 46 + nameLength + extraLength <= directory.count else { throw ZipError.corrupt("bad directory entry") }
            if flags & 1 != 0 { throw ZipError.unsupported("encrypted") }
            let path = String(decoding: directory[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)

            // Zip64 sizes and offset, in that order, for each field that overflowed.
            var e = p + 46 + nameLength
            let extraEnd = e + extraLength
            while e + 4 <= extraEnd {
                let id = directory.u16(e), length = Int(directory.u16(e + 2))
                if id == 0x0001 {
                    var q = e + 4
                    if size == 0xFFFF_FFFF, q + 8 <= e + 4 + length { size = directory.u64(q); q += 8 }
                    if compressed == 0xFFFF_FFFF, q + 8 <= e + 4 + length { compressed = directory.u64(q); q += 8 }
                    if offset == 0xFFFF_FFFF, q + 8 <= e + 4 + length { offset = directory.u64(q) }
                }
                e += 4 + length
            }
            entries.append(Entry(path: path, method: method, compressedSize: compressed, size: size, localHeaderOffset: offset))
            p = extraEnd + commentLength
        }
        self.entries = entries
    }

    /// Writes one entry's contents to `destination`, replacing anything there.
    func extract(_ entry: Entry, to destination: URL, onBytes: ((Int) -> Void)? = nil) throws {
        guard entry.method == 0 || entry.method == 8 else { throw ZipError.unsupported("compression method \(entry.method)") }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let header = try Self.read(input, at: entry.localHeaderOffset, count: 30)
        guard header.u32(0) == 0x0403_4b50 else { throw ZipError.corrupt("bad entry header") }
        let dataStart = entry.localHeaderOffset + 30 + UInt64(header.u16(26)) + UInt64(header.u16(28))

        let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        do {
            let output = try FileHandle(forWritingTo: temp)
            var written: UInt64 = 0
            do {
                defer { try? output.close() }
                try input.seek(toOffset: dataStart)
                var remaining = entry.compressedSize
                let write: (Data) throws -> Void = { data in
                    try output.write(contentsOf: data)
                    written += UInt64(data.count)
                }
                let inflater = entry.method == 8
                    ? try OutputFilter(.decompress, using: .zlib) { data in if let data { try write(data) } } : nil
                while remaining > 0 {
                    let chunk = try input.read(upToCount: Int(min(remaining, 1 << 20))) ?? Data()
                    guard !chunk.isEmpty else { throw ZipError.corrupt("cut short") }
                    remaining -= UInt64(chunk.count)
                    if let inflater { try inflater.write(chunk) } else { try write(chunk) }
                    onBytes?(chunk.count)
                }
                try inflater?.finalize()
            }
            guard written == entry.size else { throw ZipError.corrupt("\(entry.name) has the wrong size") }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temp, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// An entry's contents in memory, for small files (the script, the index).
    func data(of entry: Entry) throws -> Data {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try extract(entry, to: temp)
        return try Data(contentsOf: temp)
    }

    // MARK: Bytes

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw ZipError.corrupt("cut short") }
        return Data(data) // re-based, so indices start at 0
    }

    private static func lastIndex(of signature: UInt32, in data: Data) -> Int? {
        var i = data.count - 22
        while i >= 0 {
            if data.u32(i) == signature { return i }
            i -= 1
        }
        return nil
    }
}

private nonisolated extension Data {
    func u16(_ i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
    func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) | UInt64(u32(i + 4)) << 32 }
}
