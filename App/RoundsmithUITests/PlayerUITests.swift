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
            XCTAssertTrue(element.exists, "\(moment): \(id) is not on screen")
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

    /// Turns the phone and waits until the app has turned with it.
    @MainActor
    private func turn(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let window = app.windows.firstMatch
        let turnBy = Date().addingTimeInterval(15)
        while (window.frame.width > window.frame.height) != orientation.isLandscape, Date() < turnBy {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(window.frame.width > window.frame.height, orientation.isLandscape, "the app did not turn")
    }

    /// These buttons can be tapped and no edge of them is off the screen.
    @MainActor
    private func assertWhole(_ app: XCUIApplication, _ buttons: [String], _ moment: String) {
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        for id in buttons {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable, "\(moment): \(id) cannot be tapped")
            XCTAssertTrue(window.contains(button.frame), "\(moment): \(id) is cut off by the screen: \(button.frame) in \(window)")
        }
    }

    @MainActor
    private func wait(for element: XCUIElement, toMatch format: String, _ argument: String = "", timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: format, argument)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The word for the kind of step on screen. A step that is called by its kind ("Rest") shows it once,
    /// as its name.
    @MainActor
    private func shownKind(_ app: XCUIApplication) -> String {
        let kind = app.staticTexts["player.kind"]
        return kind.exists ? kind.label : app.staticTexts["player.stepName"].label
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
        shoot(app, "01-templates")
        XCTAssertTrue(scrollList(app, to: app.buttons["workout.Easy day"]), "Easy day is missing from the list")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(wait(for: week1, toMatch: "isHittable == true"), "the list did not scroll back up")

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
        let stepName = app.staticTexts["player.stepName"]
        let countdown = app.staticTexts["player.countdown"]
        XCTAssertEqual(app.staticTexts["player.title"].label, "Week 1")
        XCTAssertEqual(app.staticTexts["player.total"].label, "21:30 in all")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "30 s work, 90 s rest")).firstMatch.exists,
                      "the start screen does not say what the rounds are")
        XCTAssertFalse(countdown.exists, "a countdown shows before Start")
        shoot(app, "02-ready")

        // The rounds open to show each exercise and rest, and close again. Week 1 has five warm-up steps,
        // so its rounds are steps 5 to 15.
        let rounds = app.buttons["player.part.5"]
        let firstRound = app.descendants(matching: .any)["player.step.5"]
        XCTAssertFalse(firstRound.exists, "the rounds are open before a tap")
        XCTAssertEqual(rounds.value as? String, "collapsed")
        rounds.tap()
        XCTAssertTrue(firstRound.waitForExistence(timeout: 5), "a tap did not open the rounds")
        XCTAssertEqual(firstRound.label, "Round 1, Fast march, 30 sec")
        XCTAssertEqual(app.descendants(matching: .any)["player.step.6"].label, "Rest, 1 min 30 sec")
        XCTAssertEqual(app.descendants(matching: .any)["player.step.7"].label, "Round 2, Chair squat, 30 sec")
        XCTAssertGreaterThanOrEqual(firstRound.frame.minY, rounds.frame.maxY - 1, "the rounds do not open below their line")
        XCTAssertTrue(start.isHittable, "Start is gone with the rounds open")
        XCTAssertEqual(rounds.value as? String, "expanded")
        shoot(app, "55-ready-rounds-open")
        rounds.tap()
        XCTAssertTrue(firstRound.waitForNonExistence(timeout: 5), "a second tap did not close the rounds")

        // The warm-up opens to its steps, which have no round.
        let warmUp = app.buttons["player.part.0"]
        let firstStep = app.descendants(matching: .any)["player.step.0"]
        warmUp.tap()
        XCTAssertTrue(firstStep.waitForExistence(timeout: 5), "a tap did not open the warm-up")
        XCTAssertEqual(firstStep.label, "March in place, 1 min")
        warmUp.tap()
        XCTAssertTrue(firstStep.waitForNonExistence(timeout: 5), "a second tap did not close the warm-up")

        // Running: the countdown moves.
        start.tap()
        let pauseResume = app.buttons["player.pauseResume"]
        XCTAssertTrue(pauseResume.waitForExistence(timeout: 5), "the controls never appeared")
        XCTAssertTrue(wait(for: countdown, toMatch: "label != %@", left(60)), "the countdown never moved")
        XCTAssertEqual(shownKind(app), "Warm-up")
        XCTAssertEqual(stepName.label, "March in place")
        XCTAssertEqual(app.staticTexts["player.next"].label, "Next: Arm circles")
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
        XCTAssertEqual(shownKind(app), "Work")
        XCTAssertEqual(stepName.label, "Fast march")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 1 of 6")
        XCTAssertEqual(countdown.label, left(30))
        shoot(app, "04-work")

        skip.tap()
        XCTAssertEqual(shownKind(app), "Rest")
        XCTAssertEqual(countdown.label, left(90))
        shoot(app, "05-rest")

        // On to the cool-down.
        var presses = 0
        while shownKind(app) != "Cool-down", presses < 12 {
            skip.tap()
            presses += 1
        }
        XCTAssertEqual(shownKind(app), "Cool-down")
        XCTAssertEqual(stepName.label, "Slow walk")
        shoot(app, "06-cool-down")

        // Back at the very start of a step goes to the step before it: the last work step.
        app.buttons["player.back"].tap()
        XCTAssertEqual(shownKind(app), "Work")
        XCTAssertEqual(app.staticTexts["player.round"].label, "Round 6 of 6")
        XCTAssertEqual(countdown.label, left(30))

        // Resume: the countdown moves again.
        pauseResume.tap()
        XCTAssertTrue(wait(for: countdown, toMatch: "label != %@", left(30)), "the countdown did not move after Resume")
        shoot(app, "51-work-running")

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
        XCTAssertTrue(start.isHittable, "Start cannot be tapped at a large text size")
        XCTAssertTrue(app.buttons["player.close"].isHittable, "the start screen cannot be closed at a large text size")
        shoot(app, "52-ready-large-text")
        // At this size the rounds are at the foot of the screen: up first, so there is room under them.
        // The steps are built only as they come on screen.
        let rounds = app.buttons["player.part.5"]
        rounds.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        rounds.tap()
        XCTAssertTrue(app.descendants(matching: .any)["player.step.5"].waitForExistence(timeout: 5), "the rounds do not open at a large text size")
        assertWhole(app, ["player.start", "player.close"], "large text, rounds open")
        shoot(app, "56-ready-rounds-open-large-text")
        start.tap()
        let pauseResume = app.buttons["player.pauseResume"]
        XCTAssertTrue(pauseResume.waitForExistence(timeout: 5), "the controls never appeared")
        assertLaidOut(app, control: "player.pauseResume", "large text, portrait")
        shoot(app, "47-player-large-text")

        // On its side.
        turn(app, to: .landscapeLeft)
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
        confirm.tap()
        XCTAssertTrue(workout.waitForExistence(timeout: 10), "ending did not return to the list")

        // On its side, the start screen and the finish screen keep their buttons on screen too. Upright to
        // open the workout: at this text size the list has no room for a whole row on its side.
        turn(app, to: .portrait)
        XCTAssertTrue(wait(for: workout, toMatch: "isHittable == true"), "the list cannot be used again")
        workout.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the player did not open a second time")
        rounds.tap()
        XCTAssertTrue(wait(for: rounds, toMatch: "value == %@", "expanded"), "the rounds do not open the second time")
        turn(app, to: .landscapeLeft)
        XCTAssertTrue(wait(for: start, toMatch: "isHittable == true"), "Start is gone in landscape")
        XCTAssertEqual(rounds.value as? String, "expanded", "turning the phone closed the rounds")
        assertWhole(app, ["player.start", "player.close"], "large text, landscape, start screen")
        shoot(app, "53-ready-landscape-large-text")
        start.tap()
        let skip = app.buttons["player.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "the controls never appeared")
        let done = app.buttons["player.done"]
        var presses = 0
        while !done.exists, presses < 25 {
            skip.tap()
            presses += 1
        }
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the workout never finished")
        assertWhole(app, ["player.done"], "large text, landscape, finish screen")
        shoot(app, "54-finished-landscape-large-text")
        // `tearDown` turns the phone upright again.
        done.tap()
        XCTAssertTrue(workout.waitForExistence(timeout: 10), "Back to workouts did not return to the list")
    }
}
