import XCTest
import LineLearnerCore

/// The script page's Current Line button, driven with real touches in the Simulator.
final class CurrentLineTests: XCTestCase {
    /// A long script, imported at launch, opens on its first line.
    @MainActor private func launchWithLongScript() throws -> XCUIApplication {
        let role = Role(name: "HAMLET")
        let blocks = [Block(kind: .sceneHeading, text: "ACT ONE OPENING")]
            + (1...150).map { Block(kind: .dialogue, text: "This is spoken line number \($0) of a long scene.", characterID: role.id) }
        let script = Script(title: "Long Scene", characters: [role], blocks: blocks)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Long Scene.linelearner")
        try encoder.encode(script).write(to: file)

        let app = XCUIApplication()
        app.launchEnvironment["LL_SKIP_WELCOME"] = "1"
        app.launchEnvironment["LL_IMPORT"] = file.path
        app.launch()
        XCTAssertTrue(app.staticTexts["ACT ONE OPENING"].waitForExistence(timeout: 10))
        return app
    }

    /// Tapped while the page is still coasting from a flick, the button takes you back.
    @MainActor func testJumpsBackWhileScrolling() throws {
        let app = try launchWithLongScript()
        let page = app.scrollViews.firstMatch
        for _ in 0..<4 { page.swipeUp(velocity: .fast) }
        let button = app.buttons["Go to the current line"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))

        // Flick, and tap the button straight away, while the page is still moving.
        LLSkipWaitingForIdle()
        page.swipeUp(velocity: .fast)
        button.tap()
        let heading = app.staticTexts["ACT ONE OPENING"]
        XCTAssertTrue(heading.waitForExistence(timeout: 3) && heading.isHittable, "Still away from the current line after tapping Current Line mid-scroll")
    }

    /// The same, once the page has come to rest: the control for the test above.
    @MainActor func testJumpsBackWhenStill() throws {
        let app = try launchWithLongScript()
        let page = app.scrollViews.firstMatch
        for _ in 0..<4 { page.swipeUp(velocity: .fast) }
        let button = app.buttons["Go to the current line"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))

        LLSkipWaitingForIdle()
        page.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 3)
        button.tap()
        let heading = app.staticTexts["ACT ONE OPENING"]
        XCTAssertTrue(heading.waitForExistence(timeout: 3) && heading.isHittable, "Still away from the current line after tapping Current Line")
    }
}
