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
        let app = launchIntoLobby()
        try openLink("aura://join?code=7K2Q9FX3")
        XCTAssertTrue(app.buttons["Join"].waitForExistence(timeout: 10), "the link did not open the join screen")
        app.buttons["Cancel"].tap()
        assertLobbyIsIntact(app)
    }

    /// A link to the ride the rider is already in goes back to its lobby.
    @MainActor
    func testJoiningTheSameRideReturnsToItsLobby() throws {
        let app = launchIntoLobby()
        try openLink("aura://join?code=ABCDEFGH")   // the demo backend's code
        let join = app.buttons["Join"]
        XCTAssertTrue(join.waitForExistence(timeout: 10), "the link did not open the join screen")
        join.tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "asked to leave the same ride")
        assertLobbyIsIntact(app)
    }

    /// Joining another ride asks first. Stay keeps the lobby; Leave gives it up.
    @MainActor
    func testJoiningAnotherRideAsksToLeaveFirst() throws {
        let app = launchIntoLobby()
        try openLink("aura://join?code=7K2Q9FX3")
        let join = app.buttons["Join"]
        XCTAssertTrue(join.waitForExistence(timeout: 10), "the link did not open the join screen")

        join.tap()
        let alert = app.alerts["Leave your current crew ride?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no question before leaving")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
        alert.buttons["Stay"].tap()
        app.buttons["Cancel"].tap()
        assertLobbyIsIntact(app)

        try openLink("aura://join?code=7K2Q9FX3")
        XCTAssertTrue(join.waitForExistence(timeout: 10))
        join.tap()
        alert.buttons["Leave"].tap()
        // The demo backend knows no such ride, so the new one fails, and nothing is beneath it.
        XCTAssertTrue(app.staticTexts["Couldn't join that ride."].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Start riding"].exists)
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(HomeScreen(app: app).whereTo.waitForExistence(timeout: 10), "the old lobby was still there")
    }

    /// Starting a new open ride from a lobby gives a new lobby, not the old one's ended screen.
    @MainActor
    func testStartingAnotherRideOpensAFreshLobby() throws {
        let app = launchIntoLobby()
        try openLink("aura://join?code=7K2Q9FX3")
        let start = app.buttons["crew.startOpenRide"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the link did not open the join screen")
        start.tap()
        let alert = app.alerts["Leave your current crew ride?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no question before leaving")
        alert.buttons["Leave"].tap()
        XCTAssertTrue(app.buttons["Start riding"].waitForExistence(timeout: 10), "no new lobby")
        XCTAssertFalse(app.staticTexts["This ride has ended."].exists)
        Thread.sleep(forTimeInterval: 6)
        XCTAssertFalse(lastRider(app).exists, "the old crew is in the new lobby")
    }

    /// The widgets' links do not take the rider out of an open lobby.
    @MainActor
    func testWidgetLinkKeepsTheOpenLobby() throws {
        let app = launchIntoLobby()
        try openLink("aura://history")
        assertLobbyIsIntact(app)
    }

    /// The ride beneath the join screen starts: the rider is taken back to it, because it records
    /// and shares from that moment.
    @MainActor
    func testRideStartingBehindTheJoinScreenComesForward() throws {
        let app = launchDemo(["-sidetrackDemoRemoteStart"])
        openOwnLobby(app)
        XCTAssertTrue(app.buttons["Start riding"].waitForExistence(timeout: 10), "lobby missing")
        try openLink("aura://join?code=7K2Q9FX3")
        let join = app.buttons["Join"]
        XCTAssertTrue(join.waitForExistence(timeout: 10), "the link did not open the join screen")
        join.tap()
        let alert = app.alerts["Leave your current crew ride?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        // Alone in this ride, so leaving it ends it.
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "so it ends")).firstMatch.exists)

        let ride = RideScreen(app: app)
        XCTAssertTrue(ride.pauseControl.waitForExistence(timeout: 30), "the started ride is not on screen")
        for button in ["Allow While Using App", "Allow"] where springboard.buttons[button].waitForExistence(timeout: 4) {
            springboard.buttons[button].tap()
        }
        XCTAssertTrue(ride.pauseControl.isHittable, "something covers the started ride")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the question outlived the join screen")
        XCTAssertFalse(join.exists)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(ride.pauseControl.isHittable, "the ride screen did not stay")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A lobby has no silent way out: no Back, and a host with others in the ride is asked.
    @MainActor
    func testHostIsAskedBeforeLeavingALobbyWithOthers() throws {
        let app = launchIntoLobby()
        XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
        app.navigationBars.buttons["Leave"].tap()
        let alert = app.alerts["Leave this crew ride?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "no question before leaving")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
        alert.buttons["Stay"].tap()
        assertLobbyIsIntact(app)
        app.navigationBars.buttons["Leave"].tap()
        alert.buttons["Leave"].tap()
        XCTAssertTrue(HomeScreen(app: app).whereTo.waitForExistence(timeout: 10), "leaving did not go Home")
    }

    // MARK: - Helpers

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    /// Starts a demo crew ride and waits for all three demo riders.
    @MainActor
    private func launchIntoLobby() -> XCUIApplication {
        let app = launchDemo(["-sidetrackDemoCrew"])
        openOwnLobby(app)
        XCTAssertTrue(lastRider(app).waitForExistence(timeout: 30), "the demo crew did not arrive")
        return app
    }

    @MainActor
    private func launchDemo(_ options: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-auraDidCompleteOnboarding", "YES",
            XCUIApplication.ephemeralStoreFlag,
            "-crewDisplayName", "Jamie",
            "-sidetrackDemoGroupRides"] + options
        app.launch()
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        return app
    }

    @MainActor
    private func openOwnLobby(_ app: XCUIApplication) {
        let crew = HomeScreen(app: app).joinRideButton
        XCTAssertTrue(crew.waitForExistence(timeout: 10), "Crew button missing on Home")
        if !crew.isHittable { app.swipeUp() }
        crew.tap()
        app.buttons["crew.startOpenRide"].tap()
    }

    @MainActor
    private func lastRider(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Devon")).firstMatch
    }

    /// Through the system, not `app.open`, which would relaunch the app.
    @MainActor
    private func openLink(_ link: String) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
    }

    @MainActor
    private func assertLobbyIsIntact(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Start riding"].waitForExistence(timeout: 5), "lobby missing")
        // A restarted lobby empties within a roster poll, so look after one has passed.
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(lastRider(app).exists, "the crew is gone from the lobby")
    }
}
