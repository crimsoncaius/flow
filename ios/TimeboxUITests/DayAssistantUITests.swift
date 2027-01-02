import XCTest

/// Bob is reserved for the UI test on the scripted Day endpoint.
/// The Swift service tests use a separate planner on the same server.
final class DayAssistantUITests: XCTestCase {
    @MainActor private func tap(_ app: XCUIApplication, _ label: String) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), label)
        button.tap()
    }

    @MainActor private func switchMode(_ app: XCUIApplication, offset: CGFloat = -88) {
        let button = app.buttons["assistant.open"]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        let center = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.75, thenDragTo: center.withOffset(CGVector(dx: 0, dy: offset)))
    }

    @MainActor private func openAmbientAssistant(text: Bool = false) throws -> XCUIApplication {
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
        let dock = app.buttons["assistant.open"]
        XCTAssertTrue(dock.waitForExistence(timeout: 8))
        XCTAssertEqual(dock.value as? String, "Voice")
        if text { switchMode(app) } else { dock.tap() }
        return app
    }

    @MainActor func testAmbientReturnKeepsMultilineDraftUntilSend() throws {
        let app = try openAmbientAssistant(text: true)
        let message = app.descendants(matching: .any)["assistant.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        message.tap()
        message.typeText("Plan lunch\nThen a walk")
        XCTAssertEqual(message.value as? String, "Plan lunch\nThen a walk")
        XCTAssertTrue(app.buttons["Send"].isEnabled)
    }

    @MainActor func testDockModeSurvivesRelaunchAndOnlyTapStartsVoice() throws {
        let app = try openAmbientAssistant(text: true)
        let message = app.descendants(matching: .any)["assistant.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        tap(app, "Collapse")
        let dock = app.buttons["assistant.open"]
        XCTAssertTrue(dock.waitForExistence(timeout: 6))
        XCTAssertEqual(dock.value as? String, "Text")
        app.terminate()
        app.launch()
        XCTAssertTrue(dock.waitForExistence(timeout: 15))
        XCTAssertEqual(dock.value as? String, "Text")
        dock.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 6))
        tap(app, "Collapse")
        switchMode(app, offset: -140)
        XCTAssertEqual(dock.value as? String, "Text")
        switchMode(app)
        XCTAssertEqual(dock.value as? String, "Voice")
        XCTAssertFalse(app.buttons["Go"].exists)
        dock.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["Quick Tracking"].waitForExistence(timeout: 4))
        tap(app, "Switch to Text")
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        tap(app, "Collapse")
        switchMode(app)
        XCTAssertEqual(dock.value as? String, "Voice")
        dock.tap()
        XCTAssertTrue(app.buttons["Cancel voice input"].waitForExistence(timeout: 5))
        tap(app, "Cancel voice input")
        XCTAssertTrue(dock.waitForExistence(timeout: 5))
    }

    @MainActor func testMoreShowsOneAssistantAndOpensTheSelectedMode() throws {
        let app = try openAmbientAssistant(text: true)
        tap(app, "Collapse")
        tap(app, "shortcut.more")
        let menu = app.scrollViews["more.destinations"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let buttons = app.buttons.matching(identifier: "assistant.open")
        XCTAssertEqual(buttons.count, 1)
        XCTAssertEqual(buttons.element.value as? String, "Text")
        buttons.element.tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        tap(app, "Collapse")
        XCTAssertTrue(app.buttons["shortcut.more"].waitForExistence(timeout: 5))
        XCTAssertEqual(buttons.count, 1)

        tap(app, "shortcut.more")
        tap(app, "more.conversation")
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        tap(app, "shortcut.more")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(buttons.count, 0)
        XCTAssertEqual(app.buttons.matching(identifier: "Dictate message").count, 1)
    }

    @MainActor func testAmbientReviewKeepsListeningThroughPause() throws {
        let app = try openAmbientAssistant()
        tap(app, "Full message")
        let full = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@",
                                                        "Move my project", "before five.")).firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Go"].isEnabled)
        tap(app, "Cancel voice input")
        XCTAssertTrue(app.buttons["assistant.open"].waitForExistence(timeout: 5))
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
        switchMode(app)
        let message = app.descendants(matching: .any)["assistant.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 8))
        message.tap()
        // Today's noon question expires when this suite runs after lunch.
        message.typeText("Plan lunch tomorrow")
        tap("Send")
        let draft = app.buttons["assistant.dayDraft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 12))
        XCTAssertTrue(draft.label.contains("Lunch"))
        // The question banner can cover the draft's time fields.
        let banner = app.buttons["Dismiss result"].firstMatch
        if banner.waitForExistence(timeout: 3) { banner.tap() }
        let start = app.buttons["assistant.start"]
        let original = try XCTUnwrap(start.value as? String)
        let duration = app.staticTexts["assistant.duration"]
        XCTAssertTrue(duration.exists)
        let length = duration.value as? String
        tap("assistant.start")
        let wheel = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(wheel.waitForExistence(timeout: 4))
        wheel.adjust(toPickerWheelValue: "05")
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
        if collapse.exists { collapse.tap() }
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        self.tap(app, "assistant.dayUndo")
        XCTAssertTrue(app.buttons["assistant.dayUndo"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Dismiss result"].waitForExistence(timeout: 8))
        tap("Dismiss result")
        XCTAssertFalse(draft.exists)
    }
}
