import XCTest
import LineLearnerCore

/// The App Store screenshots: a library of a few plays (the app's own sample scene and
/// public-domain excerpts), Perform, Listen, the cast, Add a Script and a theme, saved to
/// `LL_SHOTS` as `0<n>-<name>.png`. Run on a fresh install with its status bar
/// overridden; `appstore/screenshots.sh` does all of that.
final class AppStoreScreenshots: XCTestCase {
    private var app: XCUIApplication!

    @MainActor func testScreenshots() throws {
        guard ProcessInfo.processInfo.environment["LL_SHOTS"] != nil else { throw XCTSkip("LL_SHOTS not set") }
        app = XCUIApplication()
        let base = ["LL_SKIP_WELCOME": "1", "LL_MUTED": "1", "LL_NO_MIC": "1"]

        // The library: each play imported by its own launch, the sample scene last.
        for (title, text) in Self.plays + [("The Box", SampleScript.fountain)] {
            app.launchEnvironment = base.merging(["LL_IMPORT": try scriptFile(title, text).path]) { $1 }
            app.launch()
            XCTAssertTrue(app.buttons["Your Part"].waitForExistence(timeout: 15), "\(title) didn't open")
            if title != "The Box" { app.terminate() }
        }

        // Who you play: Kid.
        app.buttons["Your Part"].firstMatch.tap()
        let kid = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Kid'")).firstMatch
        XCTAssertTrue(kid.waitForExistence(timeout: 5))
        kid.tap()
        shot("3-cast")
        app.buttons["Done"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)

        // Perform, a few lines in, on one of Kid's lines.
        app.buttons["Perform"].firstMatch.tap()
        for _ in 0..<4 { app.buttons["Next line"].firstMatch.tap(); Thread.sleep(forTimeInterval: 0.4) }
        shot("1-perform")

        // How your lines are shown.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show my lines as'")).firstMatch.tap()
        shot("6-memory")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        Thread.sleep(forTimeInterval: 0.5)

        // Listen.
        app.buttons["Listen"].firstMatch.tap()
        for _ in 0..<2 { app.buttons["Next line"].firstMatch.tap(); Thread.sleep(forTimeInterval: 0.4) }
        shot("2-listen")

        // The library, and adding a script.
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add a Script"].firstMatch.waitForExistence(timeout: 5))
        shot("4-library")
        app.buttons["Add a Script"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Choose a File"].waitForExistence(timeout: 5))
        shot("5-add")
    }

    @MainActor private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 1.5)
        guard let folder = ProcessInfo.processInfo.environment["LL_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("0\(name).png"))
    }

    private func scriptFile(_ title: String, _ text: String) throws -> URL {
        let result = ScriptParser().parse(text)
        let script = Script(title: title, author: "", characters: result.characters, blocks: result.blocks, sourceText: text)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(title).linelearner")
        try encoder.encode(script).write(to: file)
        return file
    }

    /// Public-domain excerpts, so the library looks like an actor's.
    private static let plays: [(String, String)] = [
        ("The Seagull", """
        ACT ONE

        MEDVEDENKO: Why do you always wear black?
        MASHA: I am in mourning for my life. I am unhappy.
        MEDVEDENKO: Why? I don't understand. You are in good health; though your father is not very well off, he has got enough.
        """),
        ("A Midsummer Night's Dream", """
        ACT TWO, SCENE ONE

        PUCK: How now, spirit! whither wander you?
        FAIRY: Over hill, over dale, thorough bush, thorough brier, over park, over pale, thorough flood, thorough fire, I do wander everywhere, swifter than the moon's sphere.
        """),
        ("Romeo and Juliet", """
        ACT TWO, SCENE TWO

        JULIET: O Romeo, Romeo! wherefore art thou Romeo? Deny thy father and refuse thy name; or, if thou wilt not, be but sworn my love, and I'll no longer be a Capulet.
        ROMEO: Shall I hear more, or shall I speak at this?
        JULIET: 'Tis but thy name that is my enemy; thou art thyself, though not a Montague.
        """),
        ("The Importance of Being Earnest", """
        ACT ONE

        ALGERNON: Did you hear what I was playing, Lane?
        LANE: I didn't think it polite to listen, sir.
        ALGERNON: I'm sorry for that, for your sake. I don't play accurately — any one can play accurately — but I play with wonderful expression.
        """),
    ]
}
