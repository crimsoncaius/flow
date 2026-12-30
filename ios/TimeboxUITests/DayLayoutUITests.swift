import XCTest

final class DayLayoutUITests: XCTestCase {
    @MainActor func testTimelineTimeEditorRoundTripsInBothLanes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMEBOX_ACCOUNT_FIXTURE"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = ProcessInfo.processInfo.environment["TIMEBOX_DEV_PORT"] ?? "18290"
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launchArguments = ["-account-ui-tests"]
        app.launch()

        let signIn = app.buttons["signin.new"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 8))
        if !signIn.isHittable { app.swipeUp() }
        signIn.tap()
        let timeline = app.scrollViews["day.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 10))
        let left = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        let right = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3))
        left.press(forDuration: 0.05, thenDragTo: right)

        for (x, prefix, nameID) in [(0.35, "day", "day.name"), (0.75, "tracking", "tracking.name")] {
            timeline.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.4)).tap()
            let range = app.buttons["day.exactTimes"]
            XCTAssertTrue(range.waitForExistence(timeout: 5))
            let original = range.label
            range.tap()
            XCTAssertTrue(app.buttons[prefix + ".start"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons[prefix + ".end"].exists)
            range.tap()

            let name = app.textFields[nameID]
            XCTAssertTrue(name.isHittable)
            name.tap()
            name.typeText("Timeline draft\n")
            app.buttons["day.blockDetails"].tap()
            let editTime = app.buttons["day.editTimeOnTimeline"]
            XCTAssertTrue(editTime.waitForExistence(timeout: 5))
            let timeInputs = app.buttons.matching(NSPredicate(format: "label != %@", "Start tracking"))
            XCTAssertFalse(timeInputs[prefix + ".start"].exists)
            XCTAssertFalse(app.buttons[prefix + ".end"].exists)
            editTime.tap()
            XCTAssertTrue(range.waitForExistence(timeout: 5))
            XCTAssertEqual(range.label, original)
            XCTAssertEqual(app.textFields[nameID].value as? String, "Timeline draft")
            app.buttons["Cancel"].tap()
            let discard = app.buttons["Discard changes"]
            XCTAssertTrue(discard.waitForExistence(timeout: 5))
            discard.tap()
            XCTAssertTrue(range.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor func testPlacementEndUsesTimeboxTimePicker() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMEBOX_ACCOUNT_FIXTURE"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = ProcessInfo.processInfo.environment["TIMEBOX_DEV_PORT"] ?? "18290"
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launchArguments = ["-account-ui-tests"]
        app.launch()
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), name)
            for _ in 0..<4 where !button.isHittable { app.swipeUp() }
            button.tap()
        }

        tap("signin.alice")
        XCTAssertTrue(app.scrollViews["day.timeline"].waitForExistence(timeout: 10))
        tap("day.plan")
        tap("Review project notes")
        tap("Set time")
        let end = app.buttons["day.end"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.tap()
        let confirm = app.buttons["timePicker.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["PLANNED · END"].waitForExistence(timeout: 5))
        func checkWheels() {
            let hour = app.descendants(matching: .any)["timePicker.hour"]
            let minute = app.descendants(matching: .any)["timePicker.minute"]
            let display = app.staticTexts["timePicker.value"].label
            XCTAssertEqual(hour.value as? String, String(display.prefix(2)))
            XCTAssertEqual(minute.value as? String, String(display.suffix(2)))
            XCTAssertEqual(confirm.label, "Set " + display)
        }
        checkWheels()
        app.buttons["45m"].tap()
        checkWheels()
        app.buttons["15 minute step"].tap()
        checkWheels()
        app.buttons["30m"].tap()
        checkWheels()
        let chosen = app.staticTexts["timePicker.value"].label
        XCTAssertEqual(confirm.label, "Set \(chosen)")
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue((end.value as? String)?.hasSuffix(chosen) == true, "Set must update the End field")

        // Cancel leaves the field as it was.
        end.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        app.buttons["1h"].tap()
        app.buttons["timePicker.cancel"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue((end.value as? String)?.hasSuffix(chosen) == true, "Cancel must keep the End field")
        tap("Cancel")
    }

    @MainActor func testMovingAndDiscardingAnIntervalLeavesTheOriginalPlan() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMEBOX_ACCOUNT_FIXTURE"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = ProcessInfo.processInfo.environment["TIMEBOX_DEV_PORT"] ?? "18290"
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launchArguments = ["-account-ui-tests"]
        app.launch()

        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), name)
            for _ in 0..<4 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable, name)
            button.tap()
        }

        tap("signin.alice")
        XCTAssertTrue(app.scrollViews["day.timeline"].waitForExistence(timeout: 10))
        for id in ["day.pickDate", "day.today", "day.plan", "day.display"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable, id)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, id)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, id)
        }
        let timeline = app.scrollViews["day.timeline"]
        let start = app.buttons["tracking.start"]
        let dock = app.buttons["shortcut.more"]
        XCTAssertTrue(start.isHittable)
        XCTAssertLessThanOrEqual(start.frame.maxY, timeline.frame.minY)
        XCTAssertTrue(dock.isHittable)
        XCTAssertGreaterThan(dock.frame.minY, timeline.frame.midY)

        // Alice's 9–10 plan may cover now. In either case, previewing must leave tracking stopped.
        start.tap()
        let confirm = app.buttons["tracking.save"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        if app.buttons["tracking.linkedTask"].exists {
            XCTAssertFalse(app.textFields["tracking.name"].exists)
        } else {
            XCTAssertTrue(app.textFields["tracking.name"].exists)
        }
        if app.staticTexts["tracking.plannedRange"].exists {
            let type = app.descendants(matching: .any).matching(identifier: "tracking.plannedType").firstMatch
            XCTAssertTrue(type.exists)
            XCTAssertNotEqual(type.elementType, .button)
            XCTAssertEqual(type.label, "Task type")
            XCTAssertFalse(app.buttons["Choose a Task"].exists)
            XCTAssertFalse(app.buttons["Recording time"].exists)
            XCTAssertFalse(app.staticTexts["Counts toward the selected Planned Block."].exists)
            XCTAssertFalse(app.staticTexts["The timer will run until you stop or switch."].exists)
            XCTAssertEqual(confirm.label, "Start tracking now")
            XCTAssertTrue(app.buttons["Choose a time"].isHittable)
        }
        tap("Cancel")
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(start.isHittable)
        tap("day.plan")
        let rail = app.scrollViews["day.taskRail"]
        XCTAssertTrue(rail.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(timeline.frame.maxX, rail.frame.minX)
        XCTAssertTrue(app.textFields["day.taskSearch"].isHittable)
        XCTAssertFalse(dock.exists)
        tap("Review project notes")
        tap("Set time")
        tap("day.saveBlock")
        XCTAssertTrue(app.buttons["day.savePlan"].waitForExistence(timeout: 5))
        let draft = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Review project notes,")
        ).firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        let originalY = draft.frame.minY
        timeline.swipeUp(velocity: .slow)
        XCTAssertLessThan(draft.frame.minY, originalY - 24, "Scrolling must move the block inside the timeline")
        XCTAssertTrue(app.buttons["day.savePlan"].exists, "Scrolling must not discard the placement")
        tap("day.plan")
        tap("Discard placements")
        XCTAssertTrue(dock.waitForExistence(timeout: 5))
        XCTAssertFalse(rail.exists)

        // In the evening the planning scroll can cross midnight. The fixture's
        // morning block belongs to Today, regardless of where the scroll settled.
        tap("day.today")
        tap("day.display")
        let reset = app.buttons["day.resetZoom"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["Untracked time"].exists)
        XCTAssertFalse(reset.isEnabled)
        XCTAssertTrue(app.buttons["Done"].isHittable)
        XCTAssertFalse(app.switches["day.showList"].exists)
        tap("day.moreOptions")
        let list = app.switches["day.showList"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        tap("Done")
        XCTAssertTrue(app.scrollViews["day.blockList"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Log untracked time")).firstMatch.exists)
        let plan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Draft weekly plan,")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        let before = plan.label
        plan.tap()
        let summary = app.descendants(matching: .any)["day.intervalSummary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let range = summary.label
        XCTAssertEqual(app.buttons["day.saveBlock"].label, "Save")
        XCTAssertTrue(app.buttons["Delete block"].isHittable)
        XCTAssertFalse(app.buttons["Cancel"].exists)
        XCTAssertFalse(app.buttons["day.saveBlock"].isEnabled)
        XCTAssertFalse(app.buttons["day.adjustments"].exists)
        // The Day tracking control can remain in the hierarchy behind the sheet.
        let editor = app.scrollViews.containing(.any, identifier: "day.intervalSummary").firstMatch
        XCTAssertTrue(editor.buttons["day.start"].exists)
        XCTAssertTrue(editor.buttons["Record Actual as planned"].exists ||
                      editor.buttons["Record Actual until now"].exists)
        XCTAssertFalse(editor.buttons["Start tracking"].exists)
        XCTAssertFalse(editor.buttons["Switch to this block"].exists)
        tap("day.start")
        let minute = app.descendants(matching: .any)["timePicker.minute"]
        XCTAssertTrue(minute.waitForExistence(timeout: 5))
        minute.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
        tap("timePicker.confirm")
        XCTAssertTrue(app.buttons["timePicker.confirm"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["day.saveBlock"].isEnabled)
        func swipeToDismiss() {
            let handle = app.buttons["Sheet Grabber"].firstMatch
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            start.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
        }
        swipeToDismiss()
        tap("Keep editing")
        XCTAssertNotEqual(summary.label, range)
        swipeToDismiss()
        tap("Discard changes")
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        XCTAssertEqual(plan.label, before)
        tap("shortcut.more")
        XCTAssertTrue(app.staticTexts["more.account"].waitForExistence(timeout: 8))
        let menu = app.scrollViews["more.destinations"]
        XCTAssertTrue(menu.exists)
        XCTAssertLessThan(menu.frame.width, app.frame.width)
        XCTAssertTrue(app.buttons["more.settings"].isHittable)
        tap("more.settings")
        tap("settings.account")
        tap("account.signout")
        XCTAssertTrue(app.buttons["signin.alice"].waitForExistence(timeout: 8))
    }
}
