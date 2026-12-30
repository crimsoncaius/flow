import XCTest

/// Bob is reserved for the UI test on the scripted Day endpoint.
/// The Swift service tests use a separate planner on the same server.
final class DayAssistantUITests: XCTestCase {
    @MainActor private func tap(_ app: XCUIApplication, _ label: String) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), label)
        button.tap()
    }

    @MainActor private func openAmbientAssistant() throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        let port = env["TIMEBOX_DEV_PORT"] ?? (env["TIMEBOX_DAY_ASSISTANT_FIXTURE"] == "1" ? "18419" : nil)
        try XCTSkipUnless(port != nil)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = port
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launchArguments = ["-account-ui-tests", "-ambient-voice-fixture"]
        app.launch()
        tap(app, "signin.bob")
        XCTAssertTrue(app.scrollViews["day.timeline"].waitForExistence(timeout: 45))
        tap(app, "assistant.open")
        return app
    }

    @MainActor func testAmbientReturnKeepsMultilineDraftUntilSend() throws {
        let app = try openAmbientAssistant()
        let message = app.descendants(matching: .any)["assistant.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        message.tap()
        message.typeText("Plan lunch\nThen a walk")
        XCTAssertEqual(message.value as? String, "Plan lunch\nThen a walk")
        XCTAssertTrue(app.buttons["Send"].isEnabled)
    }

    @MainActor func testAmbientReviewKeepsListeningThroughPause() throws {
        let app = try openAmbientAssistant()
        tap(app, "Dictate message")
        tap(app, "Full message")
        let full = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@",
                                                        "Move my project", "before five.")).firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Go"].isEnabled)
        tap(app, "Cancel voice input")
        XCTAssertTrue(app.buttons["Dictate message"].waitForExistence(timeout: 5))
        XCTAssertFalse(full.exists)
    }

    @MainActor func testEditDraftSwitchScreensScheduleAndUndo() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMEBOX_DAY_ASSISTANT_FIXTURE"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = "18419"
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launchArguments = ["-account-ui-tests"]
        app.launch()
        func tap(_ identifier: String) {
            let button = app.buttons[identifier].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), identifier)
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 6), identifier)
            button.tap()
        }
        tap("signin.bob")
        XCTAssertTrue(app.scrollViews["day.timeline"].waitForExistence(timeout: 10))
        tap("assistant.open")
        let message = app.descendants(matching: .any)["assistant.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        message.tap()
        message.typeText("Plan lunch")
        tap("Send")
        let draft = app.buttons["assistant.dayDraft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 12))
        XCTAssertTrue(draft.label.contains("Lunch"))
        let start = app.buttons["assistant.start"]
        let original = try XCTUnwrap(start.value as? String)
        let duration = app.staticTexts["assistant.duration"]
        XCTAssertTrue(duration.exists)
        let length = duration.value as? String
        tap("assistant.start")
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "05")
        tap("assistant.start")
        let edited = try XCTUnwrap(start.value as? String)
        XCTAssertNotEqual(original, edited)
        XCTAssertTrue(edited.hasPrefix("12:05"), edited)
        XCTAssertEqual(duration.value as? String, length)
        tap("shortcut.battlePlan")
        XCTAssertFalse(draft.exists)
        tap("shortcut.day")
        XCTAssertTrue(draft.waitForExistence(timeout: 6))
        XCTAssertEqual(start.value as? String, edited)
        tap("assistant.schedule")
        let collapse = app.buttons["Collapse"]
        if collapse.waitForExistence(timeout: 3) { collapse.tap() }
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        tap("assistant.dayUndo")
        XCTAssertTrue(app.buttons["assistant.dayUndo"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Dismiss result"].waitForExistence(timeout: 8))
        tap("Dismiss result")
        XCTAssertFalse(draft.exists)
    }
}
