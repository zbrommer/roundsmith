import XCTest

/// Drives the builder: a workout made from scratch, what a refused save says, an edit of a starter
/// workout, and the hand-over from the quick generate form.
final class BuilderUITests: RoundsmithUITestCase {
    @MainActor
    private func openList() -> (XCUIApplication, XCUIElement) {
        let app = launch()
        let week1 = app.buttons["workout.Week 1"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the workout list never appeared")
        return (app, week1)
    }

    @MainActor
    private func openEditor(_ app: XCUIApplication, for name: String) -> XCUIElement {
        app.buttons["workout.menu.\(name)"].tap()
        let edit = app.buttons["Edit workout"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the row menu has no Edit workout")
        edit.tap()
        let field = app.textFields["builder.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the builder never opened")
        return field
    }

    @MainActor
    func testAWorkoutIsBuiltFromScratchSavedAndRun() throws {
        let (app, week1) = openList()
        addWorkout(app, entry: "Step by step")
        let name = app.textFields["builder.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the builder never opened")
        let total = app.staticTexts["builder.total"]
        XCTAssertEqual(total.label, "Total 0:00 · 0 steps")
        XCTAssertFalse(app.staticTexts["builder.problems"].exists, "a new workout already shows problems")
        shoot(app, "30-builder-empty")

        name.tap()
        app.typeText("Morning")
        closeKeyboard(app)

        // A warm-up step of 10 seconds with a tip. The time is set with wheels that are always there.
        app.buttons["builder.addStep"].tap()
        let step = app.staticTexts["step.summary"]
        XCTAssertTrue(step.waitForExistence(timeout: 10), "Add step did not open the step editor")
        XCTAssertEqual(step.label, "WORK · Work · 0:30")
        XCTAssertTrue(app.buttons["step.kind.work"].isSelected, "the step's kind is not marked")
        app.buttons["step.kind.warmUp"].tap()
        XCTAssertTrue(wait(for: step, toMatch: "label == %@", "WARM-UP · Warm-up · 0:30"),
                      "the kind did not change the step: \(step.label)")
        XCTAssertFalse(app.buttons["step.kind.work"].isSelected, "two kinds are marked")
        setWheel(app, "step.time", [(1, "10 sec")])
        XCTAssertTrue(wait(for: step, toMatch: "label == %@", "WARM-UP · Warm-up · 0:10"), "the time did not follow its wheel: \(step.label)")
        shoot(app, "31-step-wheel")
        let tip = app.textFields["step.tip"]
        reveal(app, tip)
        tip.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tip did not take the keyboard")
        shoot(app, "31-step-keyboard")
        app.typeText("Easy pace")
        closeKeyboard(app)
        shoot(app, "31-step-editor")
        goBack(app, from: "Step")

        let first = app.buttons["block.0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), "the step is not in the builder")
        XCTAssertTrue(first.label.contains("Warm-up") && first.label.contains("0:10"), "the step row says: \(first.label)")

        // A repeat block: 5 s work, 5 s rest, two exercises, one round each.
        app.buttons["builder.addRepeat"].tap()
        let summary = app.staticTexts["editor.summary"]
        let work = app.buttons["repeat.work"]
        XCTAssertTrue(work.waitForExistence(timeout: 10), "Add repeat block did not open its editor")
        setWheel(app, "repeat.work", [(1, "5 sec")])
        setWheel(app, "repeat.rest", [(1, "5 sec")])
        XCTAssertTrue(wait(for: work, toMatch: "label == %@", "Work, 5 sec"), "the Work row did not follow its wheel: \(work.label)")
        // "Add exercise" gives the keyboard to the empty row the block starts with; Return goes on
        // from row to row. A field with the keyboard closes the open wheel.
        let firstExercise = input(app, "repeat.exercise.0")
        app.buttons["repeat.addExercise"].tap()
        XCTAssertTrue(hasKeyboard(app, "repeat.exercise.0"), "Add exercise did not give the empty row the keyboard")
        XCTAssertTrue(wait(for: app.pickers["repeat.rest.wheel"], toMatch: "exists == false", timeout: 5),
                      "a wheel stayed open while a field has the keyboard")
        typeExercise(app, "Squat", form: "repeat", thenRow: 1)
        typeExercise(app, "Lunge", form: "repeat", thenRow: 2)
        closeKeyboard(app)
        XCTAssertEqual(firstExercise.value as? String, "Squat")
        XCTAssertEqual(input(app, "repeat.exercise.1").value as? String, "Lunge")
        XCTAssertTrue(wait(for: summary, toMatch: "label == %@", "2 rounds · 0:05 work · 0:05 rest · 0:15"),
                      "the repeat editor does not show what was typed: \(summary.label)")
        shoot(app, "32-repeat-editor")
        goBack(app, from: "Repeat block")

        XCTAssertTrue(wait(for: total, toMatch: "label == %@", "Total 0:25 · 4 steps"),
                      "the total did not follow the blocks: \(total.label)")
        let second = app.buttons["block.1"]
        XCTAssertTrue(second.label.contains("Squat, Lunge"), "the repeat row says: \(second.label)")
        shoot(app, "33-builder-filled")

        // Saved at the top of the list, and it runs: the warm-up with its tip, then the first exercise.
        app.buttons["builder.save"].tap()
        let mine = app.buttons["workout.Morning"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "Save did not add the workout")
        XCTAssertTrue(isAbove(mine, week1), "the new workout is not at the top")
        XCTAssertTrue(mine.label.contains("0:25"), "the list row says: \(mine.label)")
        mine.tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the player never opened")
        XCTAssertEqual(app.staticTexts["player.title"].label, "Morning")
        XCTAssertEqual(app.staticTexts["player.total"].label, "0:25 in all")
        XCTAssertTrue(wait(for: start, toMatch: "isEnabled == true"), "Start never became ready")
        startAndPauseAtTheFirstStep(app)
        XCTAssertEqual(app.staticTexts["player.stepName"].label, "Warm-up")
        XCTAssertEqual(app.staticTexts["player.countdown"].label, "10 seconds left in this step")
        XCTAssertEqual(app.staticTexts["player.tip"].label, "Easy pace")
        XCTAssertEqual(app.staticTexts["player.next"].label, "Next: Squat")
        shoot(app, "34-built-in-player")
    }

    @MainActor
    func testARefusedSaveSaysWhatIsMissingAndCancelAsksFirst() throws {
        let app = launchEmpty(opening: "empty.new")
        let save = app.buttons["builder.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the builder never opened")

        // Nothing entered: Save saves nothing and says what is missing.
        save.tap()
        let problems = app.staticTexts["builder.problems"]
        XCTAssertTrue(problems.waitForExistence(timeout: 5), "Save on an empty workout showed no problem")
        XCTAssertEqual(problems.label, "Fix 2 problems to save")
        XCTAssertTrue(text(app, containing: "Give the workout a name.").exists, "the missing name is not named")
        XCTAssertTrue(text(app, containing: "Add at least one step.").exists, "the missing steps are not named")
        XCTAssertTrue(save.exists, "the builder closed although nothing could be saved")
        shoot(app, "35-builder-problems")

        // The problems follow what is entered. A repeat block without an exercise says so on its row.
        let name = app.textFields["builder.name"]
        name.tap()
        app.typeText("Mine")
        closeKeyboard(app)
        app.buttons["builder.addRepeat"].tap()
        let issue = app.staticTexts["editor.issue"].firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: 10), "the repeat editor does not say what is missing")
        XCTAssertEqual(issue.label, "Add at least one exercise.")
        shoot(app, "36-editor-problem")
        goBack(app, from: "Repeat block")
        XCTAssertTrue(wait(for: problems, toMatch: "label == %@", "Fix 1 problem to save"),
                      "the count did not follow the workout: \(problems.label)")
        XCTAssertTrue(app.buttons["block.0"].label.contains("Add at least one exercise."),
                      "the block's row does not say what is missing: \(app.buttons["block.0"].label)")
        shoot(app, "37-builder-block-problem")

        // Cancel with unsaved work asks, both answers are on screen, and discarding leaves the list as
        // it was.
        app.buttons["builder.cancel"].tap()
        let discard = app.alerts.buttons["Discard changes"]
        let keep = app.alerts.buttons["Keep editing"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "Cancel threw unsaved work away without asking")
        XCTAssertTrue(keep.isHittable, "the question does not show Keep editing")
        XCTAssertTrue(discard.isHittable, "the question does not show Discard changes")
        shoot(app, "38-discard-confirm")
        keep.tap()
        XCTAssertTrue(wait(for: discard, toMatch: "exists == false"), "Keep editing left the question open")
        XCTAssertTrue(wait(for: save, toMatch: "isHittable == true"), "Keep editing closed the builder")
        XCTAssertEqual(app.textFields["builder.name"].value as? String, "Mine", "Keep editing lost what was entered")
        app.buttons["builder.cancel"].tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "Cancel did not ask the second time")
        discard.tap()
        XCTAssertTrue(wait(for: app.buttons["empty.new"], toMatch: "isHittable == true"), "the list did not come back")
        XCTAssertFalse(app.buttons["workout.Mine"].exists, "a discarded workout was saved")
    }

    @MainActor
    func testAStarterWorkoutIsEditedAndACancelledEditChangesNothing() throws {
        let (app, week1) = openList()
        let name = openEditor(app, for: "Week 1")
        XCTAssertEqual(name.value as? String, "Week 1")
        XCTAssertTrue(app.navigationBars["Edit workout"].exists, "the builder does not say it is editing")
        let total = app.staticTexts["builder.total"]
        XCTAssertEqual(total.label, "Total 21:30 · 21 steps")
        shoot(app, "39-builder-week1")

        // Rename, swap the first two blocks, copy one and delete the copy.
        append(app, " B", to: name)
        XCTAssertEqual(name.value as? String, "Week 1 B")
        let first = app.buttons["block.0"]
        let second = app.buttons["block.1"]
        let firstLabel = first.label
        let secondLabel = second.label
        XCTAssertNotEqual(firstLabel, secondLabel)
        app.buttons["block.menu.0"].tap()
        let moveDown = app.buttons["Move down"]
        XCTAssertTrue(moveDown.waitForExistence(timeout: 5), "the block menu did not open")
        XCTAssertFalse(app.buttons["Move up"].isEnabled, "the first block can be moved up")
        XCTAssertTrue(app.buttons["Edit step"].exists, "a step's menu does not offer Edit step")
        shoot(app, "40-block-menu")
        moveDown.tap()
        XCTAssertTrue(wait(for: first, toMatch: "label == %@", secondLabel), "Move down did not move the block")
        XCTAssertEqual(second.label, firstLabel)

        app.buttons["block.menu.0"].tap()
        let duplicate = app.buttons["Duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "the block menu did not open again")
        duplicate.tap()
        XCTAssertTrue(wait(for: total, toMatch: "label != %@", "Total 21:30 · 21 steps"), "Duplicate added no block")
        XCTAssertEqual(app.buttons["block.1"].label, secondLabel, "the copy is not directly below the original")
        app.buttons["block.menu.1"].tap()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the copy's menu did not open")
        delete.tap()
        XCTAssertTrue(wait(for: total, toMatch: "label == %@", "Total 21:30 · 21 steps"), "Delete did not remove the copy")

        // Delete did not ask, so it can be undone: the bar says what went, and Undo puts it back.
        let undoLine = app.staticTexts["builder.undoLine"]
        XCTAssertTrue(undoLine.waitForExistence(timeout: 5), "a deleted block cannot be brought back")
        XCTAssertTrue(undoLine.label.hasPrefix("Deleted “"), "the undo bar says: \(undoLine.label)")
        shoot(app, "49-builder-undo")
        app.buttons["builder.undo"].tap()
        XCTAssertTrue(wait(for: total, toMatch: "label != %@", "Total 21:30 · 21 steps"), "Undo did not bring the block back")
        XCTAssertEqual(app.buttons["block.1"].label, secondLabel, "Undo did not put the block back where it was")
        XCTAssertTrue(wait(for: undoLine, toMatch: "exists == false"), "the undo bar stayed after Undo")
        // Delete it again, for good this time.
        app.buttons["block.menu.1"].tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the copy's menu did not open a second time")
        delete.tap()
        XCTAssertTrue(wait(for: total, toMatch: "label == %@", "Total 21:30 · 21 steps"), "the second Delete did not remove the copy")
        shoot(app, "41-builder-reordered")

        // Save: the same row has the new name and the new order.
        app.buttons["builder.save"].tap()
        let renamed = app.buttons["workout.Week 1 B"]
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "Save did not rename the workout")
        XCTAssertFalse(week1.exists, "the old name is still in the list")
        XCTAssertTrue(isAbove(renamed, app.buttons["workout.Week 2"]), "the edited workout lost its place")
        renamed.tap()
        XCTAssertTrue(app.buttons["player.start"].waitForExistence(timeout: 10), "the player never opened")
        XCTAssertTrue(wait(for: app.buttons["player.start"], toMatch: "isEnabled == true"), "Start never became ready")
        startAndPauseAtTheFirstStep(app)
        XCTAssertEqual(app.staticTexts["player.stepName"].label, "Arm circles", "the saved workout kept the old order")
        endWorkout(app)
        XCTAssertTrue(wait(for: renamed, toMatch: "isHittable == true"), "the list did not come back")

        // Edit again, change, Cancel, discard: nothing changed.
        let again = openEditor(app, for: "Week 1 B")
        append(app, "C", to: again)
        app.buttons["builder.cancel"].tap()
        let discard = app.buttons["Discard changes"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "Cancel threw the change away without asking")
        discard.tap()
        XCTAssertTrue(wait(for: renamed, toMatch: "isHittable == true"), "the list did not come back after Discard")
        XCTAssertFalse(app.buttons["workout.Week 1 BC"].exists, "a discarded change was saved")

        // An edit with no change closes without asking.
        _ = openEditor(app, for: "Week 1 B")
        app.buttons["builder.cancel"].tap()
        XCTAssertTrue(wait(for: renamed, toMatch: "isHittable == true"), "Cancel without a change did not close the builder")
        XCTAssertFalse(discard.exists, "Cancel without a change asked about discarding")
    }

    @MainActor
    func testQuickGenerateHandsItsWorkoutToTheBuilder() throws {
        let app = launchEmpty(opening: "empty.quick")
        let exercises = input(app, "quick.exercise.0")
        XCTAssertTrue(exercises.waitForExistence(timeout: 10), "the quick generate form never opened")
        exercises.tap()
        typeExercise(app, "Squat", form: "quick", thenRow: 1)
        typeExercise(app, "Lunge", form: "quick", thenRow: 2)
        closeKeyboard(app)
        shoot(app, "42-quick-form-edit-steps")
        app.buttons["quick.editSteps"].tap()

        // The builder opens with the form's workout, unsaved.
        let name = app.textFields["builder.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Edit steps did not open the builder")
        XCTAssertEqual(name.value as? String, "My workout")
        let total = app.staticTexts["builder.total"]
        XCTAssertEqual(total.label, "Total 1:30 · 3 steps")
        let block = app.buttons["block.0"]
        XCTAssertTrue(block.label.contains("Squat, Lunge"), "the block row says: \(block.label)")
        XCTAssertTrue(block.label.contains("2 rounds · 0:30 work · 0:30 rest"), "the block row says: \(block.label)")

        // Change it step by step: four rounds. 4 x 30 + 3 x 30 = 210 s. The menu names the block for
        // what it is.
        app.buttons["block.menu.0"].tap()
        let editBlock = app.buttons["Edit repeat block"]
        XCTAssertTrue(editBlock.waitForExistence(timeout: 5), "a repeat block's menu does not offer Edit repeat block")
        XCTAssertFalse(app.buttons["Edit step"].exists, "a repeat block's menu calls it a step")
        editBlock.tap()
        let rounds = app.buttons["repeat.rounds"]
        XCTAssertTrue(rounds.waitForExistence(timeout: 10), "the block did not open its editor")
        XCTAssertEqual(rounds.label, "Rounds, 2 · one per exercise")
        XCTAssertEqual(input(app, "repeat.exercise.1").value as? String, "Lunge")
        setWheel(app, "repeat.rounds", [(0, "4 rounds")])
        XCTAssertTrue(wait(for: rounds, toMatch: "label == %@", "Rounds, 4"), "the Rounds row did not follow its wheel: \(rounds.label)")
        shoot(app, "43-rounds-wheel-open")
        goBack(app, from: "Repeat block")
        XCTAssertTrue(wait(for: total, toMatch: "label == %@", "Total 3:30 · 7 steps"),
                      "the total did not follow the rounds: \(total.label)")
        shoot(app, "44-builder-from-quick")

        app.buttons["builder.save"].tap()
        let mine = app.buttons["workout.My workout"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "Save did not add the workout")
        XCTAssertTrue(mine.label.contains("3:30"), "the list row says: \(mine.label)")
    }
}
