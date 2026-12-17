import XCTest

/// Drives the workout list and the player. The app runs on a seeded store in memory and with silent test audio (the CI Mac has no audio
/// device), so this proves layout, colours by step kind and the controls, and nothing about sound.
final class PlayerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// One test turns the phone on its side. Whatever happens in it, the next test starts upright.
    override func tearDown() async throws {
        await MainActor.run {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    /// The text size for the large-text run: the fourth of the five accessibility sizes.
    private static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

    @MainActor
    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-RoundsmithSilentAudio", "-RoundsmithMemoryStore"] + extra
        app.launch()
        return app
    }

    /// Flips a switch and waits until it says so. Where the switch itself sits in its row depends on the
    /// text size, so the places it can be are tried in turn.
    @MainActor
    private func flip(_ toggle: XCUIElement, to wanted: String) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "no such switch: \(toggle)")
        if toggle.value as? String == wanted { return }
        let inner = toggle.switches.firstMatch
        if inner.exists {
            inner.tap()
            if wait(for: toggle, toMatch: "value == %@", wanted, timeout: 3) { return }
        }
        for spot in [CGVector(dx: 0.9, dy: 0.5), CGVector(dx: 0.5, dy: 0.5), CGVector(dx: 0.1, dy: 0.85)] {
            toggle.coordinate(withNormalizedOffset: spot).tap()
            if wait(for: toggle, toMatch: "value == %@", wanted, timeout: 3) { return }
        }
        XCTFail("the switch did not change to \(wanted): \(toggle.debugDescription)")
    }

    /// Everything the player must show is on screen, whole, and nothing lies on top of anything else.
    @MainActor
    private func assertLaidOut(_ app: XCUIApplication, control: String, _ moment: String) {
        let window = app.windows.firstMatch.frame
        var parts: [(String, CGRect)] = []
        for id in ["player.kind", "player.stepName", "player.countdown", "player.next", "player.workoutLeft"] {
            let element = app.staticTexts[id]
            XCTAssertTrue(element.waitForExistence(timeout: 5), "\(moment): \(id) is not on screen")
            parts.append((id, element.frame))
        }
        for id in ["player.round", "player.tip", "player.sound"] where app.staticTexts[id].exists {
            parts.append((id, app.staticTexts[id].frame))
        }
        for id in [control, "player.close"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.exists, "\(moment): \(id) is not on screen")
            XCTAssertTrue(button.isHittable, "\(moment): \(id) cannot be tapped")
            parts.append((id, button.frame))
        }
        for (id, frame) in parts {
            XCTAssertTrue(frame.width > 1 && frame.height > 1, "\(moment): \(id) has no size: \(frame)")
            XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(frame), "\(moment): \(id) is cut off by the screen: \(frame) in \(window)")
        }
        for (index, first) in parts.enumerated() {
            for second in parts[(index + 1)...] where first.1.insetBy(dx: 1, dy: 1).intersects(second.1.insetBy(dx: 1, dy: 1)) {
                XCTFail("\(moment): \(first.0) \(first.1) and \(second.0) \(second.1) overlap")
            }
        }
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

        // Settings, from the list: everything is on, and the voice is the automatic one.
        app.buttons["list.settings"].tap()
        let voiceSwitch = app.switches["settings.voice"]
        XCTAssertTrue(voiceSwitch.waitForExistence(timeout: 10), "the gear did not open Settings")
        XCTAssertEqual(voiceSwitch.value as? String, "1")
        XCTAssertEqual(app.switches["settings.beeps"].value as? String, "1")
        XCTAssertEqual(app.switches["settings.haptics"].value as? String, "1")
        XCTAssertTrue(app.buttons["settings.voice.automatic"].exists, "Settings offers no automatic voice")
        XCTAssertTrue(app.buttons["settings.playSample"].exists, "Settings offers no sample of the voice")
        let applies = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Changes apply to the next workout you start.")).firstMatch
        XCTAssertTrue(applies.exists, "Settings does not say when a change applies")
        shoot(app, "45-settings")
        app.buttons["settings.done"].tap()
        XCTAssertTrue(wait(for: voiceSwitch, toMatch: "exists == false"), "Done did not close Settings")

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

    /// Run at a large text size, with voice and beeps switched off, in portrait and on its side: the
    /// player shows everything whole, says that sound is off, and closing a running workout asks first.
    @MainActor
    func testClosingARunningWorkoutAsksFirst() throws {
        let app = launch(extra: Self.largeText)

        // The first row: at this text size the rows further down are not on screen.
        let workout = app.buttons["workout.Week 1"]
        XCTAssertTrue(workout.waitForExistence(timeout: 30), "the starter list never appeared")

        // Voice and beeps off: Settings says what that means.
        app.buttons["list.settings"].tap()
        flip(app.switches["settings.voice"], to: "0")
        flip(app.switches["settings.beeps"], to: "0")
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "nothing can cue you while the screen is locked")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "Settings does not say what a silent workout means")
        shoot(app, "46-settings-silent-large-text")
        app.buttons["settings.done"].tap()
        XCTAssertTrue(wait(for: workout, toMatch: "isHittable == true"), "Done did not return to the list")

        // The player: ready at once (there is no voice to wait for), and it says why it will be quiet.
        workout.tap()
        let start = app.buttons["player.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the player never opened")
        XCTAssertTrue(wait(for: start, toMatch: "isEnabled == true"), "Start never became ready")
        let sound = app.staticTexts["player.sound"]
        XCTAssertTrue(sound.waitForExistence(timeout: 5), "the player does not say that sound is off")
        XCTAssertEqual(sound.label, "Sound is off in Settings")
        assertLaidOut(app, control: "player.start", "large text, ready")
        shoot(app, "47-player-large-text")
        start.tap()
        let pauseResume = app.buttons["player.pauseResume"]
        XCTAssertTrue(pauseResume.waitForExistence(timeout: 5), "the controls never appeared")
        assertLaidOut(app, control: "player.pauseResume", "large text, running")

        // On its side.
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        let turnBy = Date().addingTimeInterval(15)
        while window.frame.width <= window.frame.height, Date() < turnBy {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertGreaterThan(window.frame.width, window.frame.height, "the player did not turn to landscape")
        XCTAssertTrue(wait(for: pauseResume, toMatch: "isHittable == true"), "the controls are gone in landscape")
        assertLaidOut(app, control: "player.pauseResume", "large text, landscape")
        XCTAssertEqual(sound.label, "Sound is off in Settings")
        shoot(app, "48-player-landscape-large-text")

        // Closing asks, and both answers are there.
        app.buttons["player.close"].tap()
        let confirm = app.buttons["End workout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "closing did not ask first")
        let keepGoing = app.buttons["Keep going"]
        XCTAssertTrue(keepGoing.exists, "the question shows no way to keep going")
        shoot(app, "08-end-workout")
        keepGoing.tap()
        XCTAssertTrue(wait(for: confirm, toMatch: "exists == false"), "the question did not close")
        XCTAssertTrue(pauseResume.exists, "Keep going ended the workout")

        XCUIDevice.shared.orientation = .portrait
        let backBy = Date().addingTimeInterval(15)
        while window.frame.width >= window.frame.height, Date() < backBy {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertGreaterThan(window.frame.height, window.frame.width, "the player did not turn back to portrait")
        XCTAssertTrue(wait(for: pauseResume, toMatch: "isHittable == true"), "the controls are gone after turning back")
        app.buttons["player.close"].tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "closing did not ask the second time")
        confirm.tap()
        XCTAssertTrue(workout.waitForExistence(timeout: 10), "ending did not return to the list")
    }
}
