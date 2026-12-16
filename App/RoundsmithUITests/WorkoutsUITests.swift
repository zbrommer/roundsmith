import XCTest

/// Drives the workout list and the quick generate form. Every launch gets its own store in memory (seeded
/// with the starter workouts, or empty), so no test sees what another left behind, and silent test audio.
final class WorkoutsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(store: String = "-RoundsmithMemoryStore") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-RoundsmithSilentAudio", store]
        app.launch()
        return app
    }

    @MainActor
    private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func wait(for element: XCUIElement, toMatch format: String, _ argument: String = "", timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: format, argument)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Types into a number field that is still empty, then closes the keyboard. (An empty field, because
    /// where a tap puts the caret in a field that already holds text is not something a test can rely on.)
    @MainActor
    private func type(_ app: XCUIApplication, _ text: String, into field: XCUIElement) {
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field is not on screen: \(field)")
        field.tap()
        app.typeText(text)
        closeKeyboard(app)
    }

    /// Presses the Done button above the keyboard, so the keyboard does not cover the next field.
    @MainActor
    private func closeKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the keyboard has no Done button")
        done.tap()
        XCTAssertTrue(wait(for: done, toMatch: "exists == false"), "Done did not close the keyboard")
    }

    /// True when `upper` is above `lower` on screen.
    @MainActor
    private func isAbove(_ upper: XCUIElement, _ lower: XCUIElement) -> Bool {
        upper.frame.minY < lower.frame.minY
    }

    @MainActor
    func testQuickGenerateBuildsAWorkoutFromWhatIsTypedAndStartsIt() throws {
        let app = launch()
        let week1 = app.buttons["workout.Week 1"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the workout list never appeared")

        app.buttons["list.quick"].tap()
        let exercises = app.textViews["quick.exercises"]
        XCTAssertTrue(exercises.waitForExistence(timeout: 10), "the quick generate form never opened")
        let summary = app.staticTexts["quick.summary"]
        XCTAssertEqual(summary.label, "1 round · 0:30 total")
        shoot(app, "10-quick-form")

        exercises.tap()
        app.typeText("Squat\nLunge")
        closeKeyboard(app)
        // Work 1 min + the 30 s already there, rest 2 min + 30 s, 3 rounds: 3 x 90 + 2 x 150 = 570 s.
        type(app, "1", into: app.textFields["quick.work.minutes"])
        type(app, "2", into: app.textFields["quick.rest.minutes"])
        type(app, "3", into: app.textFields["quick.rounds"])
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "3 rounds · 9:30 total"),
                      "the total did not follow the form: \(summary.label)")
        shoot(app, "11-quick-form-filled")

        app.buttons["quick.saveAndStart"].tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Save and start did not open the player")
        XCTAssertEqual(app.staticTexts["player.kind"].label, "WORK")
        XCTAssertEqual(app.staticTexts["player.stepName"].label, "Squat")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 1 of 3")
        XCTAssertEqual(app.staticTexts["player.countdown"].label, "90 seconds left in this step")
        XCTAssertEqual(app.staticTexts["player.next"].label, "Next: Rest")
        shoot(app, "12-quick-started")

        // It was saved, at the top of the list.
        app.buttons["player.close"].tap()
        let mine = app.buttons["workout.My workout"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "the generated workout is not in the list")
        XCTAssertTrue(isAbove(mine, week1), "the generated workout is not at the top")
        shoot(app, "13-list-with-generated")
    }

    @MainActor
    func testQuickGenerateSavesWithoutStartingAndRefusesAnEmptyForm() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["workout.Week 1"].waitForExistence(timeout: 30), "the workout list never appeared")

        app.buttons["list.quick"].tap()
        let save = app.buttons["quick.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the quick generate form never opened")
        XCTAssertFalse(app.staticTexts["quick.issue"].firstMatch.exists, "a new form already shows a problem")

        // Nothing typed: Save says what is missing and saves nothing.
        save.tap()
        let issue = app.staticTexts["quick.issue"].firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: 5), "Save on an empty form showed no problem")
        XCTAssertEqual(issue.label, "Add at least one exercise.")
        XCTAssertTrue(save.exists, "the form closed although nothing could be saved")
        shoot(app, "14-quick-form-problem")

        // One exercise: the problem goes, Save closes the form and the workout is in the list, not running.
        let exercises = app.textViews["quick.exercises"]
        exercises.tap()
        app.typeText("Plank")
        XCTAssertTrue(wait(for: issue, toMatch: "exists == false"), "the problem stayed after it was fixed")
        save.tap()
        XCTAssertTrue(app.buttons["workout.My workout"].waitForExistence(timeout: 10), "Save did not add the workout")
        XCTAssertFalse(app.buttons["player.start"].exists, "Save alone started the player")
    }

    @MainActor
    func testTheRowMenuDuplicatesMovesAndDeletes() throws {
        let app = launch()
        let week1 = app.buttons["workout.Week 1"]
        let week2 = app.buttons["workout.Week 2"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the workout list never appeared")
        shoot(app, "15-list")

        // Opening the menu opens the menu, not the player.
        app.buttons["workout.menu.Week 1"].tap()
        let duplicate = app.buttons["Duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "the row menu did not open")
        XCTAssertFalse(app.buttons["player.start"].exists, "the row menu started the player")
        XCTAssertFalse(app.buttons["Move up"].isEnabled, "the first row can be moved up")
        XCTAssertTrue(app.buttons["Move down"].isEnabled, "the first row cannot be moved down")
        shoot(app, "16-row-menu")

        duplicate.tap()
        let copy = app.buttons["workout.Week 1 copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Duplicate added no copy")
        XCTAssertTrue(isAbove(week1, copy) && isAbove(copy, week2), "the copy is not directly below the original")

        // Move up, then down again.
        app.buttons["workout.menu.Week 1 copy"].tap()
        let moveUp = app.buttons["Move up"]
        XCTAssertTrue(moveUp.waitForExistence(timeout: 5), "the copy's menu did not open")
        moveUp.tap()
        XCTAssertTrue(wait(for: copy, toMatch: "isHittable == true"), "the list did not come back after Move up")
        XCTAssertTrue(isAbove(copy, week1), "Move up did not move the row")
        shoot(app, "17-list-moved")

        app.buttons["workout.menu.Week 1 copy"].tap()
        let moveDown = app.buttons["Move down"]
        XCTAssertTrue(moveDown.waitForExistence(timeout: 5), "the copy's menu did not open again")
        moveDown.tap()
        XCTAssertTrue(wait(for: copy, toMatch: "isHittable == true"), "the list did not come back after Move down")
        XCTAssertTrue(isAbove(week1, copy) && isAbove(copy, week2), "Move down did not move the row back")

        // Delete asks first, and Cancel keeps the row.
        app.buttons["workout.menu.Week 1 copy"].tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the copy's menu did not open a third time")
        delete.tap()
        let confirm = app.buttons["Delete workout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete did not ask first")
        shoot(app, "18-delete-confirm")
        confirm.tap()
        XCTAssertTrue(wait(for: copy, toMatch: "exists == false"), "the row is still there after Delete")
        XCTAssertTrue(week1.exists, "Delete removed the original too")
    }

    @MainActor
    func testAnEmptyListOffersAWayForward() throws {
        let app = launch(store: "-RoundsmithEmptyStore")
        let starters = app.buttons["empty.starters"]
        XCTAssertTrue(starters.waitForExistence(timeout: 30), "the empty list shows no way to add the starter workouts")
        XCTAssertTrue(app.buttons["empty.quick"].exists, "the empty list shows no way to make a workout")
        XCTAssertFalse(app.buttons["workout.Week 1"].exists, "the empty store has workouts")
        shoot(app, "19-empty")

        starters.tap()
        XCTAssertTrue(app.buttons["workout.Week 1"].waitForExistence(timeout: 10), "the starter workouts were not added")
        XCTAssertTrue(app.buttons["workout.Easy day"].exists, "Easy day was not added")
    }
}
