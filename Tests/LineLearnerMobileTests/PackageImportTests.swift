import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

/// Packages made the way the Mac makes them (`ditto`), read by the phone's own zip reader.
@Suite("Package import") @MainActor
struct PackageImportTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ll-mobile-\(UUID().uuidString)")

    // MARK: Zip reading

    @Test(arguments: [["-c", "-k"], ["-c", "-k", "--zlibCompressionLevel", "0", "--sequesterRsrc"]])
    func readsDittoArchives(_ flags: [String]) throws {
        let folder = root.appendingPathComponent("in/Line Learner Script")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("audio"), withIntermediateDirectories: true)
        let small = Data("hello".utf8)
        let big = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 7) }) // > one read chunk
        try small.write(to: folder.appendingPathComponent("a.txt"))
        try big.write(to: folder.appendingPathComponent("audio/b.bin"))
        try Data().write(to: folder.appendingPathComponent("empty"))
        let zip = root.appendingPathComponent("test.zip")
        try ditto(flags + [folder.path, zip.path])

        let archive = try ZipArchive(url: zip)
        let files = archive.entries.filter { !$0.isDirectory && !$0.isMetadata }
        #expect(Set(files.map(\.path)) == ["a.txt", "audio/b.bin", "empty"])
        let out = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for entry in files {
            let target = out.appendingPathComponent(entry.name)
            try archive.extract(entry, to: target)
            #expect(try Data(contentsOf: target) == Data(contentsOf: folder.appendingPathComponent(entry.path)))
        }
    }

    @Test func readsStoredEntries() throws {
        let folder = root.appendingPathComponent("stored")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) })
        try data.write(to: folder.appendingPathComponent("x.bin"))
        let zip = root.appendingPathComponent("stored.zip")
        try run("/usr/bin/zip", ["-0", "-q", "-j", zip.path, folder.appendingPathComponent("x.bin").path])
        let archive = try ZipArchive(url: zip)
        let entry = try #require(archive.entries.first)
        #expect(entry.method == 0)
        #expect(try archive.data(of: entry) == data)
    }

    @Test func rejectsOtherFiles() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("not.linelearnerpack")
        try Data("just some text, not a zip".utf8).write(to: file)
        #expect(throws: ZipArchive.ZipError.self) { try ZipArchive(url: file) }
    }

    // MARK: Library

    @Test func importsAPackageWithItsAudio() async throws {
        let (script, kid, parent) = sample()
        let pack = try makePackage(script, clips: [
            .init(speaker: kid.uuidString, text: "Mom?", direction: nil, clips: [.init(file: hash(1) + ".caf")]),
            .init(speaker: parent.uuidString, text: "Just a second.", direction: "without looking up",
                  clips: [.init(file: hash(2) + ".mp3", rate: 1.2)]),
        ], audio: [hash(1) + ".caf", hash(2) + ".mp3", hash(3) + ".wav"])
        let library = Library(root: root.appendingPathComponent("lib"))
        let result = try await library.importFile(pack)

        #expect(result.script.id == script.id)
        #expect(!result.replaced)
        #expect(result.audioFiles == 2) // only the files the index uses
        #expect(!result.needsNewerPackage)
        #expect(library.hasAudio(script.id))
        let clips = try #require(library.clips(for: .character(parent), text: "Just a second.", direction: "without looking up", in: script.id))
        #expect(clips.map(\.url.lastPathComponent) == [hash(2) + ".mp3"])
        #expect(clips.first?.rate == 1.2)
        // Replaying a line after a mistake asks without its direction.
        #expect(library.clips(for: .character(parent), text: "Just a second.", direction: nil, in: script.id) != nil)
        #expect(library.clips(for: .character(kid), text: "Something else", direction: nil, in: script.id) == nil)

        // A fresh library reads it all back from disk.
        let reopened = Library(root: root.appendingPathComponent("lib"))
        #expect(reopened.script(script.id)?.title == "The Box")
        #expect(reopened.clips(for: .character(kid), text: "Mom?", direction: nil, in: script.id) != nil)
    }

    @Test func sharingAgainUpdatesTheScriptAndKeepsWhoYouPlay() async throws {
        var (script, kid, _) = sample()
        let library = Library(root: root.appendingPathComponent("lib"))
        _ = try await library.importFile(makePackage(script, clips: [
            .init(speaker: kid.uuidString, text: "Mom?", direction: nil, clips: [.init(file: hash(1) + ".caf")]),
        ], audio: [hash(1) + ".caf"], name: "v1"))
        library.update(script.id) { $0.myCharacterIDs = [kid] }

        // Edited on the Mac: the line changed, so it has new audio, and the old clip is unused.
        script.blocks[1].segments = [.spoken("Mum?")]
        script.title = "The Box (revised)"
        let result = try await library.importFile(makePackage(script, clips: [
            .init(speaker: kid.uuidString, text: "Mum?", direction: nil, clips: [.init(file: hash(4) + ".caf")]),
        ], audio: [hash(4) + ".caf"], name: "v2"))

        #expect(result.replaced)
        #expect(library.scripts.count == 1)
        #expect(library.script(script.id)?.title == "The Box (revised)")
        #expect(library.script(script.id)?.myCharacterIDs == [kid])
        #expect(library.clips(for: .character(kid), text: "Mum?", direction: nil, in: script.id) != nil)
        let audio = try FileManager.default.contentsOfDirectory(atPath: library.audioDirectory.path)
        #expect(audio == [hash(4) + ".caf"])

        library.delete(script.id)
        #expect(library.scripts.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.audioDirectory.path).isEmpty)
    }

    @Test func flagsPackagesFromOlderMacVersions() async throws {
        let (script, _, _) = sample()
        let pack = try makePackage(script, clips: nil, audio: [hash(1) + ".caf"])
        let library = Library(root: root.appendingPathComponent("lib"))
        let result = try await library.importFile(pack)
        #expect(result.needsNewerPackage)
        #expect(!library.hasAudio(script.id))
    }

    @Test func importsAPlainScript() async throws {
        let (script, _, _) = sample()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("The Box.linelearner")
        try Library.encoder.encode(script).write(to: file)
        let library = Library(root: root.appendingPathComponent("lib"))
        let result = try await library.importFile(file)
        #expect(result.script.blocks.count == script.blocks.count)
        #expect(!result.needsNewerPackage)
    }

    @Test func importsGreenroomFilesOfBothKinds() async throws {
        let (script, kid, _) = sample()
        let library = Library(root: root.appendingPathComponent("lib"))
        let pack = try makePackage(script, clips: [.init(speaker: kid.uuidString, text: "Mom?", direction: nil, clips: [.init(file: hash(1) + ".caf")])],
                                   audio: [hash(1) + ".caf"], fileExtension: "greenroom")
        let packed = try await library.importFile(pack)
        #expect(packed.audioFiles == 1)
        #expect(library.hasAudio(script.id))

        let plain = root.appendingPathComponent("The Box.greenroom")
        try Library.encoder.encode(script).write(to: plain)
        let result = try await library.importFile(plain)
        #expect(result.script.blocks.count == script.blocks.count)
        #expect(result.replaced)
    }

    // MARK: Voices

    @Test func voicesPreferTheMacsAudio() async throws {
        let (script, kid, parent) = sample()
        let library = Library(root: root.appendingPathComponent("lib"))
        _ = try await library.importFile(makePackage(script, clips: [
            .init(speaker: kid.uuidString, text: "Mom?", direction: nil, clips: [.init(file: hash(1) + ".caf")]),
            .init(speaker: parent.uuidString, text: "Just a second.", direction: "without looking up", clips: [.init(file: hash(2) + ".caf")]),
        ], audio: [hash(1) + ".caf", hash(2) + ".caf"]))
        let voices = Voices(library: library, settings: Settings(defaults: UserDefaults(suiteName: UUID().uuidString)!),
                            cacheDirectory: root.appendingPathComponent("cache"))

        let line = voices.parts(for: .character(kid), text: "Mom?", direction: nil, in: script)
        #expect(line.map(\.source) == [.file(library.audioDirectory.appendingPathComponent(hash(1) + ".caf"))])
        #expect(line.allSatisfy(voices.isReady))
        // A cue-drill cue that wasn't shared plays the whole line in the character's voice.
        let cue = voices.parts(for: .character(parent), text: "…a second.", direction: "without looking up", fullLine: "Just a second.", in: script)
        #expect(cue.map(\.source) == [.file(library.audioDirectory.appendingPathComponent(hash(2) + ".caf"))])
        // No audio: read here, by Kokoro if its voices are on this machine, otherwise a built-in voice.
        let narration = voices.parts(for: .narrator, text: "The lights fade.", direction: nil, in: script)
        switch narration.first?.source {
        case .device(let text, _): #expect(!voices.hasKokoro && text == "The lights fade.")
        case .kokoro(let text, _, _): #expect(voices.hasKokoro && text == "The lights fade.")
        default: Issue.record("expected a voice of this device's")
        }
        #expect(voices.parts(for: .narrator, text: "//", direction: nil, in: script).isEmpty)
    }

    // MARK: Helpers

    private func sample() -> (Script, kid: UUID, parent: UUID) {
        let kid = Role(name: "KID"), parent = Role(name: "PARENT", colorIndex: 1, gender: .female)
        let script = Script(title: "The Box", characters: [kid, parent], blocks: [
            Block(kind: .sceneHeading, text: "INT. KITCHEN - NIGHT"),
            Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
            Block(kind: .dialogue, characterID: parent.id, segments: [.parenthetical("without looking up"), .spoken("Just a second.")]),
            Block(kind: .direction, text: "The lights fade."),
        ])
        return (script, kid.id, parent.id)
    }

    private func hash(_ n: Int) -> String { String(repeating: String(n), count: 40) }

    /// A package laid out and zipped exactly as the Mac's "Share Script with Audio" does it.
    private func makePackage(_ script: Script, clips: [ClipIndex.Entry]?, audio: [String], name: String = "pack", fileExtension: String = "linelearnerpack") throws -> URL {
        let folder = root.appendingPathComponent("\(name)/Line Learner Script")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("audio"), withIntermediateDirectories: true)
        try Library.encoder.encode(script).write(to: folder.appendingPathComponent("script.linelearner"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("manifest.json"))
        if let clips { try Library.encoder.encode(ClipIndex(entries: clips)).write(to: folder.appendingPathComponent(ClipIndex.fileName)) }
        for file in audio { try Data("audio \(file)".utf8).write(to: folder.appendingPathComponent("audio/\(file)")) }
        let pack = root.appendingPathComponent("\(name).\(fileExtension)")
        try ditto(["-c", "-k", "-V", "--zlibCompressionLevel", "0", "--sequesterRsrc", folder.path, pack.path])
        return pack
    }

    private func ditto(_ arguments: [String]) throws { try run("/usr/bin/ditto", arguments) }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
