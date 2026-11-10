import AppKit
import SwiftUI
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

/// `LL_SNAPSHOT=<folder> ./scripts/test.sh --filter Snapshot`: renders the script page at iPhone
/// width, off-screen, to check the layout. macOS draws its own versions of system controls, so
/// these show the page itself, not the iOS chrome around it.
@Suite("Snapshots", .enabled(if: ProcessInfo.processInfo.environment["LL_SNAPSHOT"] != nil)) @MainActor
struct SnapshotTests {
    @Test(arguments: [ColorScheme.light, .dark])
    func scriptPage(_ scheme: ColorScheme) throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LL_SNAPSHOT"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kid = Role(name: "KID", colorIndex: 0), parent = Role(name: "PARENT", colorIndex: 1, gender: .female)
        let blocks = [
            Block(kind: .sceneHeading, text: "INT. KITCHEN - NIGHT"),
            Block(kind: .direction, text: "The room is dimly lit, save for the warm glow of a single lamp above the table."),
            Block(kind: .dialogue, text: "Mom?", characterID: kid.id),
            Block(kind: .dialogue, characterID: parent.id, segments: [.parenthetical("without looking up"), .spoken("Just a second, sweetie. Let me finish this email.")]),
            Block(kind: .direction, text: "Pause."),
            Block(kind: .dialogue, text: "It's not about the email. It's about the box I found in the garage this morning.", characterID: kid.id),
            Block(kind: .dialogue, text: "Okay. What's in the box?", characterID: parent.id),
        ]
        let line = LineMatcher(line: blocks[5].spokenText)
        let contexts: [BlockContext] = [
            BlockContext(), BlockContext(), BlockContext(isMine: true, mode: .perform, memory: .firstLetters),
            BlockContext(isCurrent: false), BlockContext(),
            BlockContext(isCurrent: true, isMine: true, mode: .perform, memory: .firstLetters,
                         match: line.match("it's not about the email it's about"), hintRange: 7..<10, isListening: true),
            BlockContext(),
        ]
        let page = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                BlockView(block: block, role: [kid, parent].first { $0.id == block.characterID }, context: contexts[i])
            }
        }
        .frame(width: 393)
        .padding(.vertical, 12)
        .background(scheme == .dark ? Color.black : Color.white)
        .environment(\.colorScheme, scheme)

        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("page-\(scheme == .dark ? "dark" : "light").png"))
    }
}
