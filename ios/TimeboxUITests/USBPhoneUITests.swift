#if os(iOS) && !targetEnvironment(simulator) && !TIMEBOX_REVIEW && !TIMEBOX_BETA
import XCTest

/// One explicit, leased Flowbox Dev journey. Never address SpringBoard or another app.
final class USBPhoneUITests: XCTestCase {
    @MainActor func testJourney() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["TIMEBOX_USB_STEPS"] != nil)
        let encoded = try XCTUnwrap(env["TIMEBOX_USB_STEPS"])
        let steps = try JSONDecoder().decode([String].self, from: Data(encoded.utf8))
        XCTAssertTrue((1...20).contains(steps.count))
        addUIInterruptionMonitor(withDescription: "Stop on system prompts") { _ in
            XCTFail("System prompt interrupted Flowbox Dev. Review it on the phone.")
            return true
        }
        let host = try XCTUnwrap(env["TIMEBOX_USB_HOST"])
        let port = try XCTUnwrap(env["TIMEBOX_USB_PORT"])
        let app = XCUIApplication(bundleIdentifier: "com.timebox.ios.dev")
        app.launchArguments = ["-account-ui-tests", "-TimeboxUSBHost", host, "-TimeboxUSBStartAlice"]
        app.launchEnvironment["TIMEBOX_DEV_PORT"] = port
        app.launchEnvironment["TIMEBOX_TEST_RUN"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.scrollViews["day.timeline"].waitForExistence(timeout: 20), "Alice's Day did not load")
        for (index, step) in steps.enumerated() {
            XCTAssertEqual(app.state, .runningForeground)
            let parts = step.split(separator: ":", maxSplits: 1)
            let target = parts.count == 2 ? String(parts[1]) : ""
            let action = try XCTUnwrap(parts.first)
            switch action {
            case "snapshot":
                try describe(app.snapshot())
            case "screenshot":
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "Flowbox-\(index + 1)"
                attachment.lifetime = .keepAlways
                add(attachment)
            case "swipe":
                switch target {
                case "up": app.swipeUp()
                case "down": app.swipeDown()
                case "left": app.swipeLeft()
                case "right": app.swipeRight()
                default: XCTFail("Unknown swipe direction")
                }
            case "type":
                XCTAssertFalse(app.secureTextFields.firstMatch.exists, "Never type into a credential screen")
                app.typeText(target)
            case "wait", "tap":
                let elements = app.descendants(matching: .any)
                let identified = elements.matching(identifier: target)
                let element = identified.firstMatch
                XCTAssertTrue(element.waitForExistence(timeout: 8), "Missing \(target)")
                if action == "tap" {
                    XCTAssertEqual(identified.count, 1, "Choose a unique accessibility identifier")
                    XCTAssertTrue(element.isHittable, "Cannot tap \(target)")
                    element.tap()
                }
            default: XCTFail("Unsupported step")
            }
            print("FLOW_USB step \(index + 1) \(action) passed")
        }
        print("FLOW_USB journey complete")
    }

    private func describe(_ node: XCUIElementSnapshot) throws {
        guard node.elementType != .secureTextField else { return }
        if !node.identifier.isEmpty || !node.label.isEmpty {
            let fields = [node.identifier, node.label, node.isEnabled ? "enabled" : "disabled"]
            print("FLOW_USB element " + String(decoding: try JSONEncoder().encode(fields), as: UTF8.self))
        }
        for child in node.children { try describe(child) }
    }
}
#endif
