import UIKit
import XCTest

/// The one way a UI test takes a screenshot.
///
/// A screenshot of the app taken while the phone is on its side comes out wrong: the screen's own
/// upright-portrait picture, unturned, in the left part of a landscape canvas, the rest black and the
/// bottom of the picture cut off. So the picture is taken of the whole screen and, in landscape, turned
/// upright here. Two checks then go red on a picture like the wrong one: its shape must match how the
/// app is turned, and its far edge must not be a black band.
extension XCTestCase {
    @MainActor
    func shoot(_ app: XCUIApplication, _ name: String) {
        let window = app.windows.firstMatch.frame
        let landscape = window.width > window.height
        let picture = ScreenPicture.upright(XCUIScreen.main.screenshot().image, landscape: landscape,
                                            device: XCUIDevice.shared.orientation)
        let shot = XCTAttachment(image: picture, quality: .original)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        let size = ScreenPicture.pixelSize(picture)
        XCTAssertEqual(size.width > size.height, landscape,
                       "screenshot \(name) is \(Int(size.width)) x \(Int(size.height)), which is not the shape of the screen as it is turned")
        XCTAssertFalse(ScreenPicture.farEdgeIsBlack(picture), "screenshot \(name) has a black band at its far edge: the screen was not drawn whole")
    }
}

enum ScreenPicture {
    static func pixelSize(_ image: UIImage) -> CGSize {
        guard let pixels = image.cgImage else { return image.size }
        return CGSize(width: pixels.width, height: pixels.height)
    }

    /// The picture as a person holding the phone sees it. The screen is always pictured as it is built,
    /// upright in portrait; with the app in landscape that picture is turned a quarter here.
    static func upright(_ image: UIImage, landscape: Bool, device: UIDeviceOrientation) -> UIImage {
        guard landscape, let pixels = image.cgImage, pixels.width < pixels.height else { return image }
        let width = CGFloat(pixels.width)
        let height = CGFloat(pixels.height)
        let turned = CGSize(width: height, height: width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: turned, format: format).image { context in
            let canvas = context.cgContext
            canvas.translateBy(x: turned.width / 2, y: turned.height / 2)
            // With the phone turned to the left, what is upright to the eye lies turned clockwise in
            // the screen's own picture: turn it back. Turned to the right, the other way.
            canvas.rotate(by: device == .landscapeRight ? .pi / 2 : -.pi / 2)
            UIImage(cgImage: pixels).draw(in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        }
    }

    /// How light the picture is over all, from 0 (black) to 1 (white).
    static func lightness(_ image: UIImage) -> Double? {
        let side = 16
        guard let pixels = image.cgImage,
              let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        canvas.draw(pixels, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = canvas.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var sum = 0
        for index in stride(from: 0, to: side * side * 4, by: 4) {
            sum += Int(bytes[index]) + Int(bytes[index + 1]) + Int(bytes[index + 2])
        }
        return Double(sum) / Double(side * side * 3 * 255)
    }

    /// True when the last tenth of the picture's width is black from top to bottom.
    static func farEdgeIsBlack(_ image: UIImage) -> Bool {
        guard let pixels = image.cgImage else { return false }
        let band = max(pixels.width / 10, 1)
        guard let edge = pixels.cropping(to: CGRect(x: pixels.width - band, y: 0, width: band, height: pixels.height)) else { return false }
        let side = 16
        guard let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        canvas.draw(edge, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = canvas.data else { return false }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        for index in stride(from: 0, to: side * side * 4, by: 4) where bytes[index] > 12 || bytes[index + 1] > 12 || bytes[index + 2] > 12 {
            return false
        }
        return true
    }
}

extension XCTestCase {
    /// Scrolls the workout list down until a row is on it, and says whether it came. The list builds its
    /// rows as they come near the screen: one far below does not exist yet.
    @MainActor
    func scrollList(_ app: XCUIApplication, to row: XCUIElement) -> Bool {
        for _ in 0..<5 where !row.exists {
            app.swipeUp()
        }
        return row.waitForExistence(timeout: 5)
    }
}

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

    /// A text input by its identifier. An exercise row is a field that grows; the Simulator still
    /// reports it as a text field.
    @MainActor
    func input(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.textFields[id]
    }

    /// True once the input with this identifier holds the keyboard.
    @MainActor
    func hasKeyboard(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 5) -> Bool {
        let held = NSPredicate(format: "identifier == %@ AND hasKeyboardFocus == true", id)
        return app.textFields.matching(held).firstMatch.waitForExistence(timeout: timeout)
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
        for id in ["editor.summary", "quick.summary", "builder.undoLine", "builder.total"] {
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
        for _ in 0..<8 {
            // A form builds its rows as they come near the screen: a row far below does not exist yet.
            if row.exists {
                guard let top = pinnedBarTop(app), row.frame.maxY > top - 8 else { break }
            }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.55))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35)))
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the form has no such row: \(row)")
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

    /// "New workout" on the list, then one entry of its menu ("Step by step" or "Quick generate").
    @MainActor
    func addWorkout(_ app: XCUIApplication, entry: String) {
        let add = app.buttons["list.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the list has no New workout button")
        add.tap()
        let item = app.buttons[entry]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the New workout menu has no \(entry)")
        item.tap()
    }

    /// Launches with no workouts and opens the builder ("empty.new") or the quick generate form
    /// ("empty.quick") from the empty list's own buttons. Tests that do not need the starter workouts
    /// start here: that menu keeps the app from reporting idle, and each use of it costs a test two
    /// minutes of waiting.
    @MainActor
    func launchEmpty(opening button: String) -> XCUIApplication {
        let app = launch(store: "-RoundsmithEmptyStore")
        let entry = app.buttons[button]
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "the empty list has no \(button)")
        entry.tap()
        return app
    }

    /// Starts the workout on the player's start screen, pauses it and goes back to the full time of its
    /// first step, so what the player says about that step can be read at leisure. Paused, a second Back goes
    /// one step further back and Back on the first step starts it again, so three presses end there even
    /// when a slow Mac let a short first step run out.
    @MainActor
    func startAndPauseAtTheFirstStep(_ app: XCUIApplication) {
        app.buttons["player.start"].tap()
        let pause = app.buttons["player.pauseResume"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5), "Start did not start the workout")
        pause.tap()
        XCTAssertTrue(app.staticTexts["player.paused"].waitForExistence(timeout: 5), "Paused is not shown")
        for _ in 0..<3 {
            app.buttons["player.back"].tap()
        }
    }

    /// Leaves a workout that has started: closing it asks first.
    @MainActor
    func endWorkout(_ app: XCUIApplication) {
        app.buttons["player.close"].tap()
        let confirm = app.buttons["End workout"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "closing did not ask first")
        confirm.tap()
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
