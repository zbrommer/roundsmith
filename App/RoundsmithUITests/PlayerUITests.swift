import XCTest

/// Drives the workout list and the player. The app runs on a seeded store in memory and with silent test audio (the CI Mac has no audio
/// device), so this proves layout, colours by step kind and the controls, and nothing about sound.
final class PlayerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-RoundsmithSilentAudio", "-RoundsmithMemoryStore"]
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

    /// What VoiceOver, and so this test, reads for the countdown.
    private func left(_ seconds: Int) -> String {
        "\(seconds) seconds left in this step"
    }

    @MainActor
    func testAWorkoutRunsFromTheListThroughEveryKindOfStepToTheEnd() throws {
        let app = launch()

        // The list of starter workouts.
        let week1 = app.buttons["workout.Week 1"]
        XCTAssertTrue(week1.waitForExistence(timeout: 30), "the starter list never appeared")
        XCTAssertTrue(app.buttons["workout.Easy day"].exists, "Easy day is missing from the list")
        shoot(app, "01-templates")

        // The player, ready to start.
        week1.tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the player never opened")
        XCTAssertTrue(wait(for: start, toMatch: "isEnabled == true"), "Start never became ready")
        let kind = app.staticTexts["player.kind"]
        let stepName = app.staticTexts["player.stepName"]
        let countdown = app.staticTexts["player.countdown"]
        XCTAssertEqual(kind.label, "WARM-UP")
        XCTAssertEqual(stepName.label, "March in place")
        XCTAssertEqual(countdown.label, left(60))
        XCTAssertEqual(app.staticTexts["player.next"].label, "Next: Arm circles")
        shoot(app, "02-ready")

        // Running: the countdown moves.
        start.tap()
        let pauseResume = app.buttons["player.pauseResume"]
        XCTAssertTrue(pauseResume.waitForExistence(timeout: 5), "the controls never appeared")
        XCTAssertTrue(wait(for: countdown, toMatch: "label != %@", left(60)), "the countdown never moved")
        shoot(app, "03-warm-up")

        // Paused: the countdown stands still.
        pauseResume.tap()
        XCTAssertTrue(app.staticTexts["player.paused"].waitForExistence(timeout: 5), "Paused is not shown")
        let frozen = countdown.label
        XCTAssertFalse(wait(for: countdown, toMatch: "label != %@", frozen, timeout: 2), "the countdown moved while paused")

        // Skip through the five warm-up steps to the first work step.
        let skip = app.buttons["player.skip"]
        for _ in 0..<5 {
            skip.tap()
        }
        XCTAssertEqual(kind.label, "WORK")
        XCTAssertEqual(stepName.label, "Fast march")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 1 of 6")
        XCTAssertEqual(countdown.label, left(30))
        shoot(app, "04-work")

        skip.tap()
        XCTAssertEqual(kind.label, "REST")
        XCTAssertEqual(countdown.label, left(90))
        shoot(app, "05-rest")

        // On to the cool-down.
        var presses = 0
        while kind.label != "COOL-DOWN", presses < 12 {
            skip.tap()
            presses += 1
        }
        XCTAssertEqual(kind.label, "COOL-DOWN")
        XCTAssertEqual(stepName.label, "Slow walk")
        shoot(app, "06-cool-down")

        // Back at the very start of a step goes to the step before it: the last work step.
        app.buttons["player.back"].tap()
        XCTAssertEqual(kind.label, "WORK")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 6 of 6")
        XCTAssertEqual(countdown.label, left(30))

        // Resume: the countdown moves again.
        pauseResume.tap()
        XCTAssertTrue(wait(for: countdown, toMatch: "label != %@", left(30)), "the countdown did not move after Resume")

        // Skip to the end: the last work step and five cool-down steps.
        let done = app.buttons["player.done"]
        presses = 0
        while !done.waitForExistence(timeout: 0.5), presses < 8 {
            skip.tap()
            presses += 1
        }
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the workout never finished")
        XCTAssertEqual(stepName.label, "Workout complete")
        shoot(app, "07-finished")

        done.tap()
        XCTAssertTrue(week1.waitForExistence(timeout: 10), "Done did not return to the list")
    }

    @MainActor
    func testClosingARunningWorkoutAsksFirst() throws {
        let app = launch()

        let easyDay = app.buttons["workout.Easy day"]
        XCTAssertTrue(easyDay.waitForExistence(timeout: 30), "the starter list never appeared")
        easyDay.tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the player never opened")
        XCTAssertTrue(wait(for: start, toMatch: "isEnabled == true"), "Start never became ready")
        start.tap()

        app.buttons["player.close"].tap()
        let confirm = app.buttons["End workout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "closing did not ask first")
        shoot(app, "08-end-workout")
        confirm.tap()
        XCTAssertTrue(easyDay.waitForExistence(timeout: 10), "ending did not return to the list")
    }
}
