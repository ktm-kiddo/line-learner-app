import Foundation
import Testing
@testable import LineLearnerCore

@Suite("Shared .greenroom files")
struct SharedFileTests {
    private func file(_ name: String, _ bytes: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sharedfile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    @Test func greenroomFilesAreToldApartByTheirContents() throws {
        let script = try file("The Box.greenroom", Data(#"{"title":"The Box"}"#.utf8))
        let package = try file("The Box.greenroom", Data([0x50, 0x4B, 0x03, 0x04, 0, 0]))
        #expect(SharedFile.kind(of: script) == .script)
        #expect(SharedFile.kind(of: package) == .package)
    }

    @Test func oldFilesStillOpen() {
        #expect(SharedFile.kind(of: URL(fileURLWithPath: "/x/Old.linelearner")) == .script)
        #expect(SharedFile.kind(of: URL(fileURLWithPath: "/x/Old.LINELEARNERPACK")) == .package)
        #expect(SharedFile.isShared(URL(fileURLWithPath: "/x/Old.linelearnerpack")))
    }

    @Test func otherFilesAreNotGreenroomFiles() {
        #expect(SharedFile.kind(of: URL(fileURLWithPath: "/x/Hamlet.pdf")) == nil)
        #expect(!SharedFile.isShared(URL(fileURLWithPath: "/x/Hamlet.fountain")))
    }
}
