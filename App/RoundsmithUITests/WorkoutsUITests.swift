import XCTest

/// Drives the workout list and the quick generate form. Every launch gets its own store in memory (seeded
/// with the starter workouts, or empty), so no test sees what another left behind, and silent test audio.
final class WorkoutsUITests: RoundsmithUITestCase {
    @MainActor
    func testQuickGenerateBuildsAWorkoutFromWhatIsTypedAndStartsIt() throws {
        let app = launch()
        let week1 = app.buttons["workout.Week 1"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the workout list never appeared")

        openQuickGenerate(app)
        let first = input(app, "quick.exercise.0")
        XCTAssertTrue(first.waitForExistence(timeout: 10), "the quick generate form never opened")
        let summary = app.staticTexts["quick.summary"]
        XCTAssertEqual(summary.label, "1 round · 0:30 total")
        let rounds = app.buttons["quick.rounds"]
        XCTAssertEqual(rounds.label, "Rounds, 1 · one per exercise")
        shoot(app, "10-quick-form")

        // One row per exercise: Return goes to a new row below, and Return on the empty last row closes
        // the keyboard.
        first.tap()
        typeExercise(app, "Squat", form: "quick", thenRow: 1)
        typeExercise(app, "Lunge", form: "quick", thenRow: 2)
        closeKeyboard(app)
        XCTAssertEqual(first.value as? String, "Squat")
        XCTAssertEqual(input(app, "quick.exercise.1").value as? String, "Lunge")
        XCTAssertTrue(wait(for: rounds, toMatch: "label == %@", "Rounds, 2 · one per exercise"),
                      "the rounds did not follow the exercises: \(rounds.label)")

        // Times are set with wheels, and no keyboard comes up for them. Work 45 s: two exercises, one
        // round each, 2 x 45 + 30 = 120 s. Rest 15 s and 3 rounds: 3 x 45 + 2 x 15 = 165 s.
        let work = app.buttons["quick.work"]
        XCTAssertEqual(work.label, "Work, 30 sec")
        setWheel(app, "quick.work", [(1, "45 sec")])
        XCTAssertTrue(wait(for: work, toMatch: "label == %@", "Work, 45 sec"), "the Work row did not follow its wheel: \(work.label)")
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "2 rounds · 2:00 total"),
                      "the total did not follow the Work wheel: \(summary.label)")
        shoot(app, "11-quick-wheel-open")
        setWheel(app, "quick.rest", [(1, "15 sec")])
        XCTAssertFalse(app.pickers["quick.work.wheel"].exists, "two wheel rows are open at once")
        setWheel(app, "quick.rounds", [(0, "3 rounds")])
        XCTAssertTrue(wait(for: rounds, toMatch: "label == %@", "Rounds, 3"), "the Rounds row did not follow its wheel: \(rounds.label)")
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "3 rounds · 2:45 total"),
                      "the total did not follow the form: \(summary.label)")
        shoot(app, "11-quick-form-filled")

        app.buttons["quick.saveAndStart"].tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Save and start did not open the player")
        XCTAssertEqual(app.staticTexts["player.total"].label, "2:45 in all")
        XCTAssertTrue(wait(for: start, toMatch: "isEnabled == true"), "Start never became ready")
        startAndPauseAtTheFirstStep(app)
        XCTAssertEqual(app.staticTexts["player.kind"].label, "Work")
        XCTAssertEqual(app.staticTexts["player.stepName"].label, "Squat")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 1 of 3")
        XCTAssertEqual(app.staticTexts["player.countdown"].label, "45 seconds left in this step")
        XCTAssertEqual(app.staticTexts["player.next"].label, "Next: Rest")
        shoot(app, "12-quick-started")

        // It was saved, at the top of the list.
        endWorkout(app)
        let mine = app.buttons["workout.My workout"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "the generated workout is not in the list")
        XCTAssertTrue(isAbove(mine, week1), "the generated workout is not at the top")
        shoot(app, "13-list-with-generated")
    }

    @MainActor
    func testQuickGenerateSavesWithoutStartingAndRefusesAnEmptyForm() throws {
        let app = launchEmpty(opening: "empty.quick")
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
        input(app, "quick.exercise.0").tap()
        app.typeText("Plank")
        XCTAssertTrue(wait(for: issue, toMatch: "exists == false"), "the problem stayed after it was fixed")

        // Something is typed now, so Cancel asks first, and "Keep editing" keeps the form as it was.
        app.buttons["quick.cancel"].tap()
        let discard = app.buttons["Discard changes"]
        let keep = app.buttons["Keep editing"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "Cancel threw a typed exercise away without asking")
        XCTAssertTrue(keep.exists, "the question shows no way to keep editing")
        shoot(app, "50-quick-discard")
        keep.tap()
        XCTAssertTrue(wait(for: discard, toMatch: "exists == false"), "the question did not close")
        XCTAssertEqual(input(app, "quick.exercise.0").value as? String, "Plank", "Keep editing lost what was typed")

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
        XCTAssertTrue(scrollList(app, to: app.buttons["workout.Easy day"]), "Easy day was not added")
    }

    // MARK: The keyboard and the wheels

    /// With the keyboard up, the field being typed into is on screen between the navigation bar and the
    /// pinned bar, and the pinned bar (total, Save) is above the keyboard.
    @MainActor
    private func checkKeyboardUp(_ app: XCUIApplication, field: XCUIElement, shot: String) throws {
        if !field.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(wait(for: field, toMatch: "isHittable == true"), "a field cannot be reached: \(field)")
        field.tap()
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
        XCTAssertFalse(app.buttons["keyboard.done"].exists, "there is a Done button next to Save again")
        XCTAssertTrue(save.isHittable, "Save and start cannot be pressed while the keyboard is up")
        XCTAssertLessThanOrEqual(save.frame.maxY, keyboard.frame.minY + 1, "the keyboard covers the Save buttons")
        XCTAssertTrue(field.isHittable, "the field with the keyboard is covered")
        XCTAssertLessThanOrEqual(field.frame.maxY, summary.frame.minY + 1, "the field with the keyboard is under the pinned bar")
        XCTAssertGreaterThanOrEqual(field.frame.minY, bar.frame.maxY - 1, "the field with the keyboard is under the navigation bar")
        XCTAssertGreaterThan(field.frame.height, 10, "the field with the keyboard has no height")
    }

    @MainActor
    func testTheFieldBeingTypedIntoStaysAboveTheKeyboardAndWheelsNeedNoKeyboard() throws {
        let app = launchEmpty(opening: "empty.quick")
        let first = input(app, "quick.exercise.0")
        XCTAssertTrue(first.waitForExistence(timeout: 10), "the quick generate form never opened")
        let keyboard = app.keyboards.firstMatch

        // The name: Return closes the keyboard.
        try checkKeyboardUp(app, field: app.textFields["quick.name"], shot: "20-keyboard-name")
        closeKeyboard(app)

        // Exercise rows: typed, and one deleted by its own button.
        try checkKeyboardUp(app, field: first, shot: "21-keyboard-exercise")
        typeExercise(app, "Squat", form: "quick", thenRow: 1)
        typeExercise(app, "Lunge", form: "quick", thenRow: 2)
        shoot(app, "22-exercise-rows")
        // Dragging the form closes the keyboard too.
        // (The drag starts on the form, above the pinned bar.)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)))
        XCTAssertTrue(wait(for: keyboard, toMatch: "exists == false", timeout: 5), "dragging the form did not close the keyboard")
        app.swipeDown()
        let delete = app.buttons["quick.exercise.delete.0"]
        XCTAssertTrue(wait(for: delete, toMatch: "isHittable == true"), "the first exercise has no delete button")
        delete.tap()
        XCTAssertTrue(wait(for: first, toMatch: "value == %@", "Lunge"), "deleting the first exercise did not move the second up")
        XCTAssertEqual(app.buttons["quick.rounds"].label, "Rounds, 1 · one per exercise")

        // The last row of the form: its wheels open below it, and a time takes minutes and seconds.
        // 1 round of 30 s and a cool-down of 2 min 5 s.
        let coolDown = app.buttons["quick.coolDown"]
        reveal(app, coolDown)
        XCTAssertEqual(coolDown.label, "Cool-down, None")
        coolDown.tap()
        XCTAssertTrue(app.pickers["quick.coolDown.wheel"].waitForExistence(timeout: 5), "a tap on Cool-down opened no wheel")
        shoot(app, "23-wheel-cool-down")
        setWheel(app, "quick.coolDown", [(0, "2 min"), (1, "5 sec")])
        XCTAssertTrue(wait(for: coolDown, toMatch: "label == %@", "Cool-down, 2 min 5 sec"),
                      "the Cool-down row did not follow its wheels: \(coolDown.label)")
        let summary = app.staticTexts["quick.summary"]
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "1 round · 2:35 total"),
                      "the total did not follow the Cool-down wheels: \(summary.label)")
        XCTAssertFalse(keyboard.exists, "a keyboard came up for a time")

        // A second tap on the row closes its wheels.
        reveal(app, coolDown)
        coolDown.tap()
        XCTAssertTrue(wait(for: app.pickers["quick.coolDown.wheel"], toMatch: "exists == false", timeout: 5),
                      "a second tap on Cool-down left its wheels open")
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
        XCTAssertFalse(app.buttons["list.add"].exists, "the error screen offers to make a workout")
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
        XCTAssertFalse(app.buttons["list.add"].exists, "a workout can be added to a list that could not be read")
        shoot(app, "25-list-not-read")

        app.buttons["storeError.retry"].tap()
        XCTAssertTrue(app.buttons["workout.Week 1"].waitForExistence(timeout: 10), "Try again did not show the list")
        XCTAssertTrue(app.buttons["list.add"].isEnabled, "the list is back and a workout still cannot be added")
    }

    /// The screens around the player with the phone in dark, for the pictures: every other test runs in light.
    @MainActor
    func testTheScreensInDark() throws {
        // The next test starts in light, whatever happens in this one.
        addTeardownBlock {
            await MainActor.run {
                XCUIDevice.shared.appearance = .light
            }
        }
        let app = launch()
        let week1 = app.buttons["workout.Week 1"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the workout list never appeared")
        XCTAssertTrue(turnDark(), "the workout list did not turn dark with the phone")
        shoot(app, "60-dark-list")

        app.buttons["list.settings"].tap()
        XCTAssertTrue(app.switches["settings.voice"].waitForExistence(timeout: 10), "Settings never opened")
        assertDark("Settings")
        shoot(app, "61-dark-settings")
        app.buttons["settings.done"].tap()
        XCTAssertTrue(wait(for: week1, toMatch: "isHittable == true"), "Done did not return to the list")

        week1.tap()
        XCTAssertTrue(app.buttons["player.start"].waitForExistence(timeout: 10), "the player never opened")
        assertDark("the start screen")
        shoot(app, "62-dark-ready")
        app.buttons["player.close"].tap()
        XCTAssertTrue(wait(for: week1, toMatch: "isHittable == true"), "the list did not come back")

        app.buttons["workout.menu.Week 1"].tap()
        let edit = app.buttons["Edit workout"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the row menu has no Edit workout")
        edit.tap()
        let block = app.buttons["block.0"]
        XCTAssertTrue(block.waitForExistence(timeout: 10), "the builder never opened")
        assertDark("the builder")
        shoot(app, "63-dark-builder")
        block.tap()
        XCTAssertTrue(app.staticTexts["step.summary"].waitForExistence(timeout: 10), "the step editor never opened")
        shoot(app, "64-dark-step-editor")
    }

    /// Turns the phone dark and says whether the screen followed. The Simulator can drop a change asked for
    /// while it is still busy, so it is asked again until the picture itself is dark.
    @MainActor
    private func turnDark() -> Bool {
        for _ in 0..<4 {
            XCUIDevice.shared.appearance = .dark
            if waitForDark(seconds: 6) { return true }
            XCUIDevice.shared.appearance = .light
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return false
    }

    @MainActor
    private func waitForDark(seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let light = ScreenPicture.lightness(XCUIScreen.main.screenshot().image), light < 0.4 { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        } while Date() < end
        return false
    }

    @MainActor
    private func assertDark(_ screen: String) {
        XCTAssertTrue(waitForDark(seconds: 5), "\(screen) is light with the phone in dark")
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
