import XCTest

final class WorkoutUITests: XCTestCase {
    /// Isolated Dev fixture with a three-set bench workout in the New User profile.
    @MainActor func testSwipeDeletesOnlyOneDraftAndOneRecordedSet() throws {
        guard let port = ProcessInfo.processInfo.environment["TIMEBOX_WORKOUT_FIXTURE_PORT"] else {
            throw XCTSkip("Requires a separate workout fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = port
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launchArguments = ["-account-ui-tests"]
        app.launch()

        func tap(_ identifier: String) {
            let button = app.buttons[identifier].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), identifier)
            button.tap()
        }
        func swipe(_ row: XCUIElement) {
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
            let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end)
        }

        tap("signin.new")
        let resume = app.buttons["workouts.resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertTrue(resume.label.contains("Swipe test"))
        resume.tap()
        let logged = app.cells.containing(.any, identifier: "workouts.set.recorded")
        let drafts = app.cells.containing(.button, identifier: "workouts.set.confirm")
        let weights = app.otherElements.matching(NSPredicate(format: "label == 'Weight (kg)'"))
        XCTAssertTrue(logged.element(boundBy: 2).waitForExistence(timeout: 5))
        XCTAssertEqual(weights.element(boundBy: 1).value as? String, "72.5")
        XCTAssertFalse(app.otherElements["Volume"].exists)
        XCTAssertEqual(app.otherElements["Sets"].value as? String, "3")
        XCTAssertFalse(app.buttons["Set 2 options"].exists)
        let middle = app.buttons.matching(identifier: "workouts.set.recorded").element(boundBy: 1)
        XCTAssertEqual(middle.label, "Uncheck set 2")
        let middleY = middle.frame.midY
        middle.tap()
        let unchecked = app.buttons["workouts.set.confirm"].firstMatch
        XCTAssertTrue(unchecked.waitForExistence(timeout: 5))
        XCTAssertEqual(unchecked.label, "Confirm set 2")
        XCTAssertEqual(unchecked.frame.midY, middleY, accuracy: 1)
        XCTAssertEqual(app.textFields["workouts.set.weight"].value as? String, "72.5")
        XCTAssertEqual(app.textFields["workouts.set.reps"].value as? String, "8")
        XCTAssertEqual(app.otherElements["Sets"].value as? String, "2")
        unchecked.tap()
        XCTAssertTrue(unchecked.waitForNonExistence(timeout: 5))
        XCTAssertEqual(logged.count, 3)
        XCTAssertEqual(middle.frame.midY, middleY, accuracy: 1)
        XCTAssertFalse(app.buttons["Undo last set"].exists)
        XCTAssertEqual(middle.label, "Uncheck set 2")
        XCTAssertEqual(app.otherElements["Sets"].value as? String, "3")
        tap("workouts.set.add")
        tap("workouts.set.add")
        XCTAssertTrue(drafts.element(boundBy: 1).waitForExistence(timeout: 5))
        swipe(drafts.element(boundBy: 0))
        XCTAssertTrue(drafts.element(boundBy: 1).waitForNonExistence(timeout: 5))
        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(logged.count, 3)
        swipe(logged.element(boundBy: 1))
        XCTAssertTrue(logged.element(boundBy: 2).waitForNonExistence(timeout: 5))
        XCTAssertEqual(logged.count, 2)
        XCTAssertEqual(app.otherElements["Sets"].value as? String, "2")
        XCTAssertEqual(app.buttons["workouts.set.confirm"].firstMatch.label, "Confirm set 3")
        XCTAssertEqual(weights.element(boundBy: 0).value as? String, "70")
        XCTAssertEqual(weights.element(boundBy: 1).value as? String, "75")
        XCTAssertFalse(app.staticTexts["2 working sets · 16 reps"].exists)
        XCTAssertFalse(app.staticTexts["2 sets · 16 reps"].exists)
    }
}
