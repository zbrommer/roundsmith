import XCTest

/// What the workout list, quick generate and builder UI tests share. Every launch gets its own store in
/// memory (seeded with the starter workouts, or empty) and silent test audio, so no test sees what
/// another left behind.
class RoundsmithUITestCase: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func launch(store: String = "-RoundsmithMemoryStore", staged: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-RoundsmithSilentAudio", store] + staged
        app.launch()
        return app
    }

    @MainActor
    func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func wait(for element: XCUIElement, toMatch format: String, _ argument: String = "", timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: format, argument)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Taps a number field the way a finger does (one plain tap, wherever it lands), types, and closes the
    /// keyboard. The field may already hold a number: the tap selects it, so what is typed replaces it.
    @MainActor
    func type(_ app: XCUIApplication, _ text: String, into field: XCUIElement) {
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field is not on screen: \(field)")
        field.tap()
        app.typeText(text)
        closeKeyboard(app)
    }

    /// Puts the caret at the end of a left-aligned text field (a tap in the empty space on its right),
    /// types, and closes the keyboard.
    @MainActor
    func append(_ app: XCUIApplication, _ text: String, to field: XCUIElement) {
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field is not on screen: \(field)")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.typeText(text)
        closeKeyboard(app)
    }

    /// The Done button of the pinned bar. It is always in the bar; it is switched on only while a field
    /// has the keyboard.
    static let doneIsOn = "exists == true AND isEnabled == true"
    static let doneIsOff = "exists == false OR isEnabled == false"

    /// Presses the Done button in the bar above the keyboard, once, so the keyboard does not cover the
    /// next field. When that does not close the keyboard, the failure comes with a screenshot and with
    /// what the Done button and the element holding the keyboard looked like, so the cause can be read
    /// from the result without running it again.
    @MainActor
    func closeKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(wait(for: done, toMatch: Self.doneIsOn, timeout: 5), "the bar has no Done button that is switched on")
        let frameAtTap = done.frame
        done.tap()
        if wait(for: done, toMatch: Self.doneIsOff), wait(for: app.keyboards.firstMatch, toMatch: "exists == false", timeout: 5) {
            return
        }
        shoot(app, "close-keyboard-failed")
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        var lines = [
            "Done frame when tapped: \(frameAtTap)",
            "Done now: exists \(done.exists), hittable \(done.exists && done.isHittable), enabled \(done.exists && done.isEnabled), frame \(done.exists ? done.frame : .zero)",
            "Keyboard: exists \(app.keyboards.firstMatch.exists), frame \(app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame : .zero)",
        ]
        if focused.exists {
            lines.append("Element with the keyboard: \(focused.debugDescription)")
        } else {
            lines.append("No element reports the keyboard focus.")
        }
        let note = XCTAttachment(string: lines.joined(separator: "\n"))
        note.name = "close-keyboard-failed-details"
        note.lifetime = .keepAlways
        add(note)
        XCTFail("Done did not close the keyboard. \(lines.joined(separator: " | "))")
    }

    /// The first element whose label contains `words`, whatever kind of element it is.
    @MainActor
    func text(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// True when `upper` is above `lower` on screen.
    @MainActor
    func isAbove(_ upper: XCUIElement, _ lower: XCUIElement) -> Bool {
        upper.frame.minY < lower.frame.minY
    }

    /// "+" on the list, then one entry of its menu ("New workout" or "Quick generate").
    @MainActor
    func addWorkout(_ app: XCUIApplication, entry: String) {
        let add = app.buttons["list.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the list has no + button")
        add.tap()
        let item = app.buttons[entry]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the + menu has no \(entry)")
        item.tap()
    }

    @MainActor
    func openQuickGenerate(_ app: XCUIApplication) {
        addWorkout(app, entry: "Quick generate")
    }

    /// Leaves a block editor by the back button of its navigation bar.
    @MainActor
    func goBack(_ app: XCUIApplication, from title: String) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "there is no \(title) screen to go back from")
        bar.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(wait(for: bar, toMatch: "exists == false"), "the back button did not leave \(title)")
    }
}
