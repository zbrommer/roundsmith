import XCTest

final class LaunchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Launches the app, checks the name and the model line are on screen, and keeps a screenshot.
    @MainActor
    func testLaunchShowsTheAppName() throws {
        let app = XCUIApplication()
        app.launch()

        let name = app.staticTexts["appName"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), "the app name never appeared")
        XCTAssertEqual(name.label, "Roundsmith")

        let modelLine = app.staticTexts["modelLine"]
        XCTAssertTrue(modelLine.exists, "the workout model line is missing")
        XCTAssertTrue(
            modelLine.label.hasPrefix("Workout model v"),
            "unexpected model line: \(modelLine.label)"
        )

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "launch"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
