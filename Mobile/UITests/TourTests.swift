import XCTest

/// The first launch and adding a script, on whatever device the tests run on (an iPhone, the
/// iPhone Duo, an iPad), with a screenshot of each screen for checking the layout.
/// Run on a freshly installed app: `LL_SHOTS=<folder>` keeps the screenshots.
final class TourTests: XCTestCase {
    @MainActor func testFirstLaunchAndAddingAScript() throws {
        let app = XCUIApplication()
        app.launchEnvironment["LL_SUPPORTER"] = "0"
        app.launch()

        // First launch: the tutorial, over the sample scene.
        guard app.staticTexts["Welcome to Greenroom"].waitForExistence(timeout: 10) else {
            throw XCTSkip("Not a fresh install: the tutorial has been seen")
        }
        shot("1-tutorial")
        let next = app.buttons["Next"]
        while next.exists { next.tap() }
        XCTAssertTrue(app.staticTexts["Try It Now"].waitForExistence(timeout: 3))
        shot("2-tutorial-last")
        // The sample is only added to an empty library (other UI tests, run first, add a script).
        guard app.buttons["Open “The Box”"].exists else {
            throw XCTSkip("Not a fresh install: the library already had a script, so there's no sample")
        }
        app.buttons["Open “The Box”"].tap()
        XCTAssertTrue(app.staticTexts["INT. KITCHEN - NIGHT"].waitForExistence(timeout: 5), "The sample scene didn't open")
        shot("3-sample")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            Thread.sleep(forTimeInterval: 1)
            shot("3b-sample-landscape")
            XCUIDevice.shared.orientation = .portrait
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["The Box"].waitForExistence(timeout: 5))
        shot("4-library")

        app.buttons["Add a Script"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Choose a File"].waitForExistence(timeout: 5))
        shot("5-add")
        app.buttons["Cancel"].tap()

        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Pacing"].waitForExistence(timeout: 5))
        shot("6-settings")
        app.swipeUp()
        app.swipeUp()
        shot("7-settings-bottom")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Support Greenroom'")).firstMatch.exists)

        // A script from a text file: laid out, added, and asking who you play.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Hamlet Act 3.txt")
        try "HAMLET: To be, or not to be, that is the question.\nOPHELIA: Good my lord, how does your honour for this many a day?\nHAMLET: I humbly thank you; well, well, well.\n"
            .write(to: file, atomically: true, encoding: .utf8)
        app.terminate()
        app.launchEnvironment["LL_ADD"] = file.path
        app.launch()
        XCTAssertTrue(app.staticTexts["What Greenroom Found"].waitForExistence(timeout: 10), "The file wasn't laid out")
        shot("8-add-review")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["I'm playing…"].waitForExistence(timeout: 5) || app.staticTexts["I'M PLAYING…"].exists,
                      "Adding didn't ask who you're playing")
        XCTAssertTrue(app.buttons["HAMLET"].exists || app.staticTexts["Hamlet"].exists || app.staticTexts["HAMLET"].exists)
        shot("9-add-cast")
    }

    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["LL_SHOTS"] else { return }
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(device)-\(name).png"))
    }
}
