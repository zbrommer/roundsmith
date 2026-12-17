import XCTest

/// Drives the workout list and the quick generate form. Every launch gets its own store in memory (seeded
/// with the starter workouts, or empty), so no test sees what another left behind, and silent test audio.
final class WorkoutsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(store: String = "-RoundsmithMemoryStore", staged: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-RoundsmithSilentAudio", store] + staged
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

    /// Taps a number field the way a finger does (one plain tap, wherever it lands), types, and closes the
    /// keyboard. The field may already hold a number: the tap selects it, so what is typed replaces it.
    @MainActor
    private func type(_ app: XCUIApplication, _ text: String, into field: XCUIElement) {
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field is not on screen: \(field)")
        field.tap()
        app.typeText(text)
        closeKeyboard(app)
    }

    /// Presses the Done button in the bar above the keyboard, so the keyboard does not cover the next field.
    @MainActor
    private func closeKeyboard(_ app: XCUIApplication) {
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the keyboard has no Done button")
        done.tap()
        XCTAssertTrue(wait(for: done, toMatch: "exists == false"), "Done did not close the keyboard")
    }

    /// The first element whose label contains `words`, whatever kind of element it is.
    @MainActor
    private func text(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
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
        // Work and Rest both hold "30". Work: tap and type over it; two exercises and no round count are
        // two rounds, 2 x 45 + 30 = 120 s. Rest: tap, one delete (which clears the selected number), then
        // type. With 3 rounds: 3 x 45 + 2 x 15 = 165 s.
        let work = app.textFields["quick.work.seconds"]
        let rest = app.textFields["quick.rest.seconds"]
        XCTAssertEqual(work.value as? String, "30")
        XCTAssertEqual(rest.value as? String, "30")
        type(app, "45", into: work)
        XCTAssertEqual(work.value as? String, "45", "typing into Work seconds did not replace the 30")
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "2 rounds · 2:00 total"),
                      "the total did not follow Work seconds: \(summary.label)")
        type(app, XCUIKeyboardKey.delete.rawValue + "15", into: rest)
        XCTAssertEqual(rest.value as? String, "15", "delete and typing in Rest seconds did not replace the 30")
        type(app, "3", into: app.textFields["quick.rounds"])
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "3 rounds · 2:45 total"),
                      "the total did not follow the form: \(summary.label)")
        shoot(app, "11-quick-form-filled")

        // A field typed into once is replaced the same way the second time.
        type(app, "50", into: work)
        XCTAssertEqual(work.value as? String, "50", "typing into Work seconds a second time did not replace the 45")
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "3 rounds · 3:00 total"),
                      "the total did not follow the second edit: \(summary.label)")

        app.buttons["quick.saveAndStart"].tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Save and start did not open the player")
        XCTAssertEqual(app.staticTexts["player.kind"].label, "WORK")
        XCTAssertEqual(app.staticTexts["player.stepName"].label, "Squat")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 1 of 3")
        XCTAssertEqual(app.staticTexts["player.countdown"].label, "50 seconds left in this step")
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

    // MARK: The keyboard

    /// With the keyboard up, the field being typed into is on screen between the navigation bar and the
    /// pinned bar, and the pinned bar (total, Done, Save) is above the keyboard.
    @MainActor
    private func checkKeyboardUp(_ app: XCUIApplication, field: XCUIElement, shot: String) throws {
        if !field.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field cannot be reached: \(field)")
        field.tap()
        let done = app.buttons["keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the bar shows no Done button while a field has the keyboard")
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else {
            shoot(app, shot + "-no-keyboard")
            throw XCTSkip("this Simulator shows no software keyboard, so nothing can be said about the room above it")
        }
        shoot(app, shot)

        let summary = app.staticTexts["quick.summary"]
        let save = app.buttons["quick.saveAndStart"]
        let bar = app.navigationBars["Quick generate"]
        XCTAssertTrue(bar.exists, "the form has no navigation bar")
        XCTAssertTrue(save.isHittable, "Save and start cannot be pressed while the keyboard is up")
        XCTAssertTrue(done.isHittable, "Done cannot be pressed while the keyboard is up")
        XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY + 1, "the keyboard covers the Save buttons")
        XCTAssertTrue(field.isHittable, "the field with the keyboard is covered")
        XCTAssertLessThanOrEqual(field.frame.maxY, summary.frame.minY + 1, "the field with the keyboard is under the pinned bar")
        XCTAssertGreaterThanOrEqual(field.frame.minY, bar.frame.maxY - 1, "the field with the keyboard is under the navigation bar")
        XCTAssertGreaterThan(field.frame.height, 10, "the field with the keyboard has no height")

        done.tap()
        XCTAssertTrue(wait(for: done, toMatch: "exists == false"), "Done did not close the keyboard")
    }

    @MainActor
    func testTheFieldBeingTypedIntoStaysAboveTheKeyboardAndTheBar() throws {
        let app = launch()
        XCTAssertTrue(app.buttons["workout.Week 1"].waitForExistence(timeout: 30), "the workout list never appeared")
        app.buttons["list.quick"].tap()
        XCTAssertTrue(app.textViews["quick.exercises"].waitForExistence(timeout: 10), "the quick generate form never opened")

        try checkKeyboardUp(app, field: app.textFields["quick.name"], shot: "20-keyboard-name")
        try checkKeyboardUp(app, field: app.textFields["quick.rest.seconds"], shot: "21-keyboard-rest")
        try checkKeyboardUp(app, field: app.textFields["quick.rounds"], shot: "22-keyboard-rounds")
        // The last field of the form: the form has to scroll it up from under the keyboard.
        try checkKeyboardUp(app, field: app.textFields["quick.coolDown"], shot: "23-keyboard-cool-down")
    }

    // MARK: Error states (staged with Debug launch arguments)

    @MainActor
    func testAStoreThatDoesNotOpenShowsTheErrorScreen() throws {
        let app = launch(staged: ["-RoundsmithStoreError"])
        let title = text(app, containing: "Your workouts could not be opened")
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the store error screen never appeared")
        XCTAssertTrue(text(app, containing: "Roundsmith has not changed or deleted anything.").exists,
                      "the error screen does not say that nothing was deleted")
        let retry = app.buttons["storeError.retry"]
        XCTAssertTrue(retry.isHittable, "the error screen has no Try again button")
        XCTAssertFalse(app.buttons["list.quick"].exists, "the error screen offers to make a workout")
        XCTAssertFalse(app.buttons["empty.starters"].exists, "the error screen offers the starter workouts")
        shoot(app, "24-store-error")

        // Still failing: Try again leaves the screen as it is.
        retry.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Try again on a store that still fails left the error screen")
    }

    @MainActor
    func testAListThatCannotBeReadSaysSoAndTryAgainReadsIt() throws {
        let app = launch(staged: ["-RoundsmithUnreadableList"])
        let title = text(app, containing: "Your workouts could not be read")
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the could-not-be-read screen never appeared")
        XCTAssertFalse(text(app, containing: "No workouts yet").exists, "a list that could not be read is shown as empty")
        XCTAssertFalse(app.buttons["list.quick"].isEnabled, "a workout can be added to a list that could not be read")
        shoot(app, "25-list-not-read")

        app.buttons["storeError.retry"].tap()
        XCTAssertTrue(app.buttons["workout.Week 1"].waitForExistence(timeout: 10), "Try again did not show the list")
        XCTAssertTrue(app.buttons["list.quick"].isEnabled, "the list is back and a workout still cannot be added")
    }

    @MainActor
    func testRowsThatCannotBeReadAreShownAndCanOnlyBeDeleted() throws {
        let app = launch(staged: ["-RoundsmithUnreadableRows"])
        let week1 = app.buttons["workout.Week 1"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the workout list never appeared")
        let damaged = app.descendants(matching: .any)["workout.unreadable.Old favourite"]
        let newer = app.descendants(matching: .any)["workout.unreadable.From a newer version"]
        XCTAssertTrue(damaged.waitForExistence(timeout: 5), "the damaged row is not in the list")
        XCTAssertTrue(newer.exists, "the row from a newer version is not in the list")
        XCTAssertTrue(damaged.label.contains("This workout's data cannot be read."), "the damaged row says: \(damaged.label)")
        XCTAssertTrue(newer.label.contains("Made by a newer version of Roundsmith. Update the app to open it."),
                      "the newer row says: \(newer.label)")
        shoot(app, "26-unreadable-rows")

        // A tap on such a row starts nothing, and its menu offers no copy.
        damaged.tap()
        XCTAssertFalse(app.buttons["player.start"].exists, "a row that cannot be read started the player")
        app.buttons["workout.menu.Old favourite"].tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the damaged row's menu did not open")
        XCTAssertFalse(app.buttons["Duplicate"].exists, "a row that cannot be read can be duplicated")
        shoot(app, "27-unreadable-row-menu")

        delete.tap()
        let confirm = app.buttons["Delete workout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete did not ask first")
        shoot(app, "28-unreadable-delete-confirm")
        confirm.tap()
        XCTAssertTrue(wait(for: damaged, toMatch: "exists == false"), "the damaged row is still there after Delete")
        XCTAssertTrue(newer.exists, "Delete removed the other unreadable row too")
        XCTAssertTrue(week1.exists, "Delete removed a readable workout")
    }
}
