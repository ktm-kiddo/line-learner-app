import AppKit
import Foundation
import Testing
import LineLearnerCore
@testable import LineLearnerMobile

/// Adding scripts on the phone itself, with no Mac, and what a fresh install starts with.
@Suite("Adding scripts") @MainActor
struct AddScriptTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("ll-add-\(UUID().uuidString)")
    private func model() -> PhoneModel {
        PhoneModel(root: root.appendingPathComponent("lib"), defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @Test func aTextFileIsReadAndLaidOut() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("Hamlet.txt")
        try "HAMLET: To be, or not to be, that is the question.\nOPHELIA: Good my lord.\nHAMLET: I humbly thank you.\n"
            .write(to: file, atomically: true, encoding: .utf8)
        let text = try await ScriptReader.text(from: file)
        let result = await ScriptReader.parse(text)
        #expect(Set(result.characters.map(\.name)) == ["HAMLET", "OPHELIA"])
        #expect(result.blocks.filter { $0.kind == .dialogue }.count == 3)
    }

    /// RTF, with a whole line in italics taken as a stage direction.
    @Test func rtfKeepsItalicDirectionsApart() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let plain = NSFont.systemFont(ofSize: 12)
        let italic = NSFontManager.shared.convert(plain, toHaveTrait: .italicFontMask)
        let rtf = NSMutableAttributedString(string: "MOM: Come here.\n", attributes: [.font: plain])
        rtf.append(NSAttributedString(string: "She opens the box.\n", attributes: [.font: italic]))
        rtf.append(NSAttributedString(string: "KID: What is it?\n", attributes: [.font: plain]))
        let file = root.appendingPathComponent("Box.rtf")
        try rtf.rtf(from: NSRange(location: 0, length: rtf.length))?.write(to: file)
        let text = try await ScriptReader.text(from: file)
        #expect(text.contains("[She opens the box.]"))
        let result = await ScriptReader.parse(text)
        #expect(result.blocks.contains { $0.kind == .direction && $0.plainText.contains("opens the box") })
    }

    @Test func wordFilesSayWhatToDoInstead() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("Play.docx")
        try Data([0x50, 0x4B]).write(to: file)
        await #expect(throws: ScriptText.ImportError.self) { try await ScriptReader.text(from: file) }
    }

    @Test func anAddedScriptOpensAndAsksWhoYouPlay() {
        let model = model()
        let result = ScriptParser().parse("HAMLET: To be.\nOPHELIA: My lord.\n")
        model.add(result, title: "  Hamlet  ", author: "", source: "HAMLET: To be.\nOPHELIA: My lord.\n")
        let script = try? #require(model.library.scripts.first)
        #expect(script?.title == "Hamlet")
        #expect(model.openScriptID == script?.id && model.askPartFor == script?.id)
    }

    /// A fresh install comes with the sample scene and the tutorial, once.
    @Test func aFreshInstallStartsWithTheSampleAndTutorial() {
        let model = model()
        model.welcomeIfFresh()
        #expect(model.library.scripts.map(\.title) == ["The Box"] && model.showTutorial)
        model.showTutorial = false
        model.library.delete(model.library.scripts[0].id)
        model.welcomeIfFresh()
        #expect(model.library.scripts.isEmpty && !model.showTutorial)
    }

    @Test func otherAppsFilesOpenInAddScript() {
        let model = model()
        model.open(URL(fileURLWithPath: "/tmp/Script.pdf"))
        #expect(model.adding?.url?.lastPathComponent == "Script.pdf")
    }
}
