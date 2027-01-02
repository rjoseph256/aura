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

    /// Cancel on a link's join screen returns to the lobby that was open, crew and all.
    @MainActor
    func testCancelKeepsTheOpenLobby() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-auraDidCompleteOnboarding", "YES",
            XCUIApplication.ephemeralStoreFlag,
            "-crewDisplayName", "Jamie",
            "-auraDemoGroupRides", "-auraDemoCrew"]
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        let crew = HomeScreen(app: app).joinRideButton
        XCTAssertTrue(crew.waitForExistence(timeout: 10), "Crew button missing on Home")
        if !crew.isHittable { app.swipeUp() }
        crew.tap()
        app.buttons["crew.startOpenRide"].tap()

        let rider = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Devon")).firstMatch
        XCTAssertTrue(rider.waitForExistence(timeout: 30), "the demo crew did not arrive")

        // Through the system, not `app.open`, which would relaunch the app.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "aura://join?code=7K2Q9FX3")))
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
        let join = app.buttons["Join"]
        XCTAssertTrue(join.waitForExistence(timeout: 10), "the link did not open the join screen")
        app.buttons["Cancel"].tap()

        XCTAssertTrue(app.buttons["Start riding"].waitForExistence(timeout: 5), "lobby missing")
        // A restarted lobby empties within a roster poll, so look after one has passed.
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(rider.exists, "Cancel restarted the lobby and dropped the crew")
    }
}
