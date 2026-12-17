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

    /// Puts the caret at the end of a left-aligned text field (a tap in the empty space on its right),
    /// types, and closes the keyboard.
    @MainActor
    func append(_ app: XCUIApplication, _ text: String, to field: XCUIElement) {
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field is not on screen: \(field)")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.typeText(text)
        closeKeyboard(app)
    }

    /// Closes the keyboard the way a person does: Return. That closes it from a one-line field and from
    /// the empty last exercise row. When the keyboard stays, the failure comes with a screenshot and
    /// with what holds the keyboard, so the cause can be read from the result without running it again.
    @MainActor
    func closeKeyboard(_ app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "there is no keyboard to close")
        let before = focusedElement(app)
        let heldBefore = before.exists ? before.debugDescription : "nothing"
        app.typeText("\n")
        if wait(for: keyboard, toMatch: "exists == false", timeout: 15) {
            return
        }
        shoot(app, "close-keyboard-failed")
        let focused = focusedElement(app)
        var lines = [
            "Keyboard: exists \(keyboard.exists), frame \(keyboard.exists ? keyboard.frame : .zero)",
            "Element with the keyboard before Return: \(heldBefore)",
        ]
        if focused.exists {
            lines.append("Element with the keyboard now: \(focused.debugDescription)")
        } else {
            lines.append("No element reports the keyboard focus now.")
        }
        let note = XCTAttachment(string: lines.joined(separator: "\n"))
        note.name = "close-keyboard-failed-details"
        note.lifetime = .keepAlways
        add(note)
        XCTFail("Return did not close the keyboard. \(lines.joined(separator: " | "))")
    }

    @MainActor
    func focusedElement(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
    }

    /// A text input by its identifier. An exercise row is a field that grows, which is a text view and
    /// not a text field, so the kind is left open.
    @MainActor
    func input(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let kinds = NSPredicate(
            format: "identifier == %@ AND (elementType == %ld OR elementType == %ld)",
            id, Int(XCUIElement.ElementType.textView.rawValue), Int(XCUIElement.ElementType.textField.rawValue)
        )
        return app.descendants(matching: .any).matching(kinds).firstMatch
    }

    /// True once the input with this identifier holds the keyboard.
    @MainActor
    func hasKeyboard(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 5) -> Bool {
        let held = NSPredicate(format: "identifier == %@ AND hasKeyboardFocus == true", id)
        return app.descendants(matching: .any).matching(held).firstMatch.waitForExistence(timeout: timeout)
    }

    /// Types an exercise into the row that holds the keyboard and presses Return, which has to bring up
    /// the next row (`<form>.exercise.<next>`) and give it the keyboard.
    @MainActor
    func typeExercise(_ app: XCUIApplication, _ name: String, form: String, thenRow next: Int) {
        app.typeText(name)
        app.typeText("\n")
        XCTAssertTrue(input(app, "\(form).exercise.\(next)").waitForExistence(timeout: 5), "Return after \(name) added no row")
        XCTAssertTrue(hasKeyboard(app, "\(form).exercise.\(next)"), "Return after \(name) did not move the keyboard to the row below")
    }

    /// The top edge of the bar pinned to the bottom of the form on screen, if there is one.
    @MainActor
    func pinnedBarTop(_ app: XCUIApplication) -> CGFloat? {
        for id in ["editor.summary", "quick.summary", "builder.total"] {
            let line = app.staticTexts[id]
            if line.exists {
                return line.frame.minY
            }
        }
        return nil
    }

    /// Scrolls the form until a row is above the pinned bar. A row under the bar still counts as
    /// hittable, and a tap on it would land on the bar. The drag starts in the form's left margin, so it
    /// scrolls the form and does not turn an open wheel.
    @MainActor
    func reveal(_ app: XCUIApplication, _ row: XCUIElement) {
        for _ in 0..<6 {
            guard let top = pinnedBarTop(app), row.frame.maxY > top - 8 else { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.55))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35)))
        }
        XCTAssertTrue(wait(for: row, toMatch: "isHittable == true"), "a row cannot be reached: \(row)")
        if let top = pinnedBarTop(app) {
            XCTAssertLessThanOrEqual(row.frame.maxY, top, "a row stayed under the pinned bar: \(row)")
        }
    }

    /// Opens a wheel row if it is not open (a tap on `<id>`) and turns its wheels: `turns` pairs a wheel
    /// (0 is the first from the left) with the entry it is turned to, as written on the wheel.
    @MainActor
    func setWheel(_ app: XCUIApplication, _ id: String, _ turns: [(Int, String)]) {
        let row = app.buttons[id]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "there is no row \(id)")
        let picker = app.pickers["\(id).wheel"]
        if !picker.exists {
            reveal(app, row)
            row.tap()
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "a tap on \(id) opened no wheel")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "a keyboard is up while \(id) is set")
        for (wheel, entry) in turns {
            let element = picker.pickerWheels.element(boundBy: wheel)
            XCTAssertTrue(element.waitForExistence(timeout: 5), "\(id) has no wheel \(wheel)")
            element.adjust(toPickerWheelValue: entry)
        }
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

    /// Launches with no workouts and opens the builder ("empty.new") or the quick generate form
    /// ("empty.quick") from the empty list's own buttons. Tests that do not need the starter workouts
    /// start here: the "+" menu keeps the app from reporting idle, and each use of it costs a test two
    /// minutes of waiting.
    @MainActor
    func launchEmpty(opening button: String) -> XCUIApplication {
        let app = launch(store: "-RoundsmithEmptyStore")
        let entry = app.buttons[button]
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "the empty list has no \(button)")
        entry.tap()
        return app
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
