#if targetEnvironment(simulator)
import XCTest

@MainActor
final class AppActivityUITests: XCTestCase {
    private func launch(_ surface: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-tests", "-TIMEBOX_TEST_ACTIVITY", surface]
        app.launch()
        return app
    }

    func testTimelineOpensAtLatestAndKeepsSelectionAfterZoom() {
        let app = launch("timeline")
        let timeline = app.scrollViews["appActivity.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let latest = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Maps'")).firstMatch
        let earlier = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Clock'")).firstMatch
        XCTAssertTrue(latest.isHittable)
        XCTAssertLessThan(earlier.frame.minY, latest.frame.minY)
        timeline.pinch(withScale: 1.5, velocity: 1)
        XCTAssertNotEqual(app.buttons["appActivity.timeline.zoom"].value as? String, "1×")
        for _ in 0..<5 where !earlier.isHittable { timeline.swipeDown() }
        earlier.tap()
        XCTAssertTrue(app.staticTexts["20m of app usage"].waitForExistence(timeout: 3))
    }

    func testComparisonPinchScalesHourGridAndKeepsScrolling() {
        let app = launch("comparison")
        let timeline = app.scrollViews["appActivity.comparison"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let eleven = app.staticTexts["11:00"].firstMatch
        let noon = app.staticTexts["12:00"].firstMatch
        let original = noon.frame.minY - eleven.frame.minY
        XCTAssertGreaterThan(original, 0)
        let walk = timeline.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Walk,'")).firstMatch
        XCTAssertTrue(walk.exists)
        let originalFrame = walk.frame
        // The Apps lane still owns half of the area after the clock gutter when its report is empty.
        XCTAssertLessThanOrEqual(originalFrame.maxX, timeline.frame.midX + 26)
        timeline.pinch(withScale: 1.6, velocity: 1)
        XCTAssertGreaterThan(noon.frame.minY - eleven.frame.minY, original * 1.2)
        XCTAssertEqual(walk.frame.maxX, originalFrame.maxX, accuracy: 1)
        XCTAssertGreaterThan(walk.frame.height, originalFrame.height * 1.2)
        let before = noon.frame.minY
        timeline.swipeUp()
        XCTAssertLessThan(noon.frame.minY, before)
    }
}
#endif
