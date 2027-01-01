import XCTest

/// A crew link opens the join screen with its code filled in and waits for the rider's tap.
/// Local/on-demand, like the other suites outside `RideE2EUITests`.
final class JoinLinkUITests: XCTestCase {
    @MainActor
    func testJoinLinkWaitsOnTheJoinScreen() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-auraDidCompleteOnboarding", "YES",
            XCUIApplication.ephemeralStoreFlag,
            "-openURL", "aura://join?code=7K2Q9FX3"]
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        let join = app.buttons["Join"]
        XCTAssertTrue(join.waitForExistence(timeout: 10), "join screen missing")
        XCTAssertTrue(join.isEnabled, "the link's code should be complete")
        let code = app.descendants(matching: .any)["Join code"].firstMatch
        XCTAssertEqual(code.value as? String, "7 K 2 Q 9 F X 3")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(join.waitForNonExistence(timeout: 5), "Cancel should leave the join screen")
    }
}
