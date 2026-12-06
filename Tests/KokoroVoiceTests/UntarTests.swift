import Foundation
import Testing
@testable import KokoroVoice

/// Unpacking Kokoro's voices in-process, against archives made by the system's own `tar`.
struct UntarTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("untar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func tar(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func unpacksFilesFoldersAndLongNames() throws {
        let work = try scratch()
        defer { try? FileManager.default.removeItem(at: work) }
        let root = work.appendingPathComponent("model")
        let deep = root.appendingPathComponent("espeak-ng-data/" + String(repeating: "long-folder-name/", count: 8))
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        // Bigger than the 1 MB chunks it's read in, and not a multiple of a tar block.
        var big = Data(count: 3_000_001)
        for i in stride(from: 0, to: big.count, by: 4099) { big[i] = UInt8(truncatingIfNeeded: i) }
        try big.write(to: root.appendingPathComponent("model.onnx"))
        try Data("tokens".utf8).write(to: root.appendingPathComponent("tokens.txt"))
        try Data().write(to: root.appendingPathComponent("empty"))
        try Data("deep".utf8).write(to: deep.appendingPathComponent("phontab"))
        try Data("not wanted".utf8).write(to: work.appendingPathComponent("outside.txt"))
        let archive = work.appendingPathComponent("a.tar.bz2")
        try tar(["-cjf", archive.path, "model", "outside.txt"], in: work)

        let out = work.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try Untar.extract(archive, root: "model", to: out)
        #expect(try Data(contentsOf: out.appendingPathComponent("model.onnx")) == big)
        #expect(try String(contentsOf: out.appendingPathComponent("tokens.txt"), encoding: .utf8) == "tokens")
        #expect(try Data(contentsOf: out.appendingPathComponent("empty")).isEmpty)
        let unpackedDeep = out.appendingPathComponent("espeak-ng-data/" + String(repeating: "long-folder-name/", count: 8) + "phontab")
        #expect(try String(contentsOf: unpackedDeep, encoding: .utf8) == "deep")
        // Only what's under the root comes out.
        #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("outside.txt").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["empty", "espeak-ng-data", "model.onnx", "tokens.txt"])
    }

    @Test func refusesADamagedArchive() throws {
        let work = try scratch()
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work.appendingPathComponent("model"), withIntermediateDirectories: true)
        try Data(count: 200_000).write(to: work.appendingPathComponent("model/file"))
        let archive = work.appendingPathComponent("a.tar.bz2")
        try tar(["-cjf", archive.path, "model"], in: work)
        let whole = try Data(contentsOf: archive)
        try whole.prefix(whole.count / 2).write(to: archive)
        #expect(throws: (any Error).self) { try Untar.extract(archive, root: "model", to: work.appendingPathComponent("out")) }
    }
}

/// `LL_KOKORO_ARCHIVE=<kokoro-multi-lang-v1_0.tar.bz2> LL_KOKORO_OUT=<folder>`: the real voices
/// unpacked the way an iPhone does it, into a folder to compare with `tar`'s and render from.
struct RealArchiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LL_KOKORO_ARCHIVE"] != nil))
    func unpacksTheRealVoices() throws {
        let environment = ProcessInfo.processInfo.environment
        let archive = URL(fileURLWithPath: environment["LL_KOKORO_ARCHIVE"]!)
        let out = URL(fileURLWithPath: environment["LL_KOKORO_OUT"]!, isDirectory: true)
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let start = Date()
        try Untar.extract(archive, root: KokoroModel.standard.archive.deletingPathExtension().deletingPathExtension().lastPathComponent, to: out)
        print("unpacked in \(Date().timeIntervalSince(start)) s")
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("model.onnx").path))
    }
}
