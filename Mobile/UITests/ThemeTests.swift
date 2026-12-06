import XCTest

/// The theme picker, driven with real touches in the Simulator (in light mode).
final class ThemeTests: XCTestCase {
    /// A theme chosen in the picker changes the picker itself straight away, not once it's closed,
    /// and Greenroom goes back to the phone's own light appearance.
    @MainActor func testPickerChangesWhileOpen() throws {
        let app = XCUIApplication()
        app.launchEnvironment["LL_SKIP_WELCOME"] = "1"
        app.launch()

        // Settings is in the library, without opening a script.
        app.buttons["Settings"].firstMatch.tap()
        let theme = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Theme'")).firstMatch
        for _ in 0..<5 where !theme.isHittable { app.swipeUp() }
        theme.tap()
        XCTAssertTrue(app.buttons["Greenroom"].waitForExistence(timeout: 5))

        for (name, dark) in [("Ghost Light", true), ("Greenroom", false), ("Curtain Up", true), ("Prompt Book", false), ("Greenroom", false)] {
            app.buttons[name].tap()
            Thread.sleep(forTimeInterval: 0.6)
            let shot = XCUIScreen.main.screenshot()
            save(shot, "picker-\(name)")
            XCTAssertEqual(isDark(shot), dark, "The picker isn't drawn in \(name)'s appearance while open")
        }
    }

    /// The picker's background, at the left edge halfway down, where only the page shows.
    private func isDark(_ shot: XCUIScreenshot) -> Bool {
        let image = shot.image.cgImage!
        let x = 4, y = image.height / 2
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3 < 128
    }

    /// `LL_SHOTS=<folder>` keeps the screenshots, to look at.
    private func save(_ shot: XCUIScreenshot, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["LL_SHOTS"] else { return }
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
