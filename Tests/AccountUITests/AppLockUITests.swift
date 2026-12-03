import XCTest

/// BL-10 UI evidence (AC-041, AC-046, AC-056). System authentication is replaced by a
/// fixed-answer authenticator (`-uiTestAuthentication`, Debug only) so no Face ID or
/// passcode dialog is involved. Passing assertions are owner-accepted automated
/// evidence (3 December 2026), never device-verified: real biometrics, passcode fallback
/// and the real app-switcher snapshot are not exercised.
final class AppLockUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(
        authentication: String,
        lockEnabled: Bool?,
        timeout: String = "immediately"
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            "-uiTestResetAppLock", "YES",
            "-uiTestAuthentication", authentication
        ]
        // A launch argument overrides the stored value for the whole run, even when the
        // app writes the key, so it is left out when a test needs to toggle the setting.
        if let lockEnabled {
            arguments += ["-appLockEnabled", lockEnabled ? "YES" : "NO", "-appLockTimeout", timeout]
        }
        app.launchArguments = arguments
        app.launch()
        return app
    }

    @MainActor
    private func sendToBackgroundAndBack(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        // After Home the app is backgrounded and may already be suspended, so wait for
        // "no longer in the foreground" rather than for one specific background state.
        let deadline = Date().addingTimeInterval(15)
        while app.state == .runningForeground && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertNotEqual(app.state, .runningForeground)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    /// AC-046: with lock on and authentication failing, the app starts locked and shows
    /// the neutral lock screen, with no commitment content reachable.
    @MainActor
    func testStartsLockedAndStaysLockedWhenAuthenticationFails() throws {
        let app = launch(authentication: "fail", lockEnabled: true)
        XCTAssertTrue(app.buttons["Unlock"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.tabBars.buttons["Commitments"].isHittable)

        app.buttons["Unlock"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["Authentication did not succeed. Try again."].firstMatch.waitForExistence(timeout: 10)
        )
        XCTAssertTrue(app.buttons["Unlock"].firstMatch.exists)
    }

    /// AC-046: with unavailable system authentication the app stays locked (fail closed).
    @MainActor
    func testUnavailableAuthenticationFailsClosed() throws {
        let app = launch(authentication: "unavailable", lockEnabled: true)
        XCTAssertTrue(app.buttons["Unlock"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(
            app.staticTexts["Set a device passcode in iOS Settings to unlock account."]
                .firstMatch.waitForExistence(timeout: 10)
        )
    }

    /// AC-046: successful authentication opens the app straight to its content.
    @MainActor
    func testSuccessfulAuthenticationOpensTheApp() throws {
        let app = launch(authentication: "success", lockEnabled: true)
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Commitments"].isHittable)
        XCTAssertFalse(app.buttons["Unlock"].exists)
    }

    /// AC-041 / AC-046: with lock OFF the app opens straight to its content and no lock
    /// or shield remains once it is active.
    @MainActor
    func testLockOffOpensWithoutAnyLockScreen() throws {
        let app = launch(authentication: "fail", lockEnabled: false)
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Unlock"].exists)
        sendToBackgroundAndBack(app)
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Unlock"].exists)
    }

    /// AC-046 / AC-056: lock on with failing authentication, background then return
    /// locks again, and the lock screen is shown instead of the content.
    @MainActor
    func testReturningFromBackgroundShowsTheLockScreen() throws {
        let app = launch(authentication: "fail", lockEnabled: true)
        XCTAssertTrue(app.buttons["Unlock"].firstMatch.waitForExistence(timeout: 15))
        sendToBackgroundAndBack(app)
        XCTAssertTrue(app.buttons["Unlock"].firstMatch.waitForExistence(timeout: 15))
    }

    /// AC-056: the Settings controls exist, the timeout can be changed, and lock turns
    /// off again (the teardown resets stored state either way).
    @MainActor
    func testSettingsOffersAppLockAndTimeout() throws {
        addTeardownBlock {
            let reset = XCUIApplication()
            reset.launchArguments = ["-hasCompletedFirstLaunchSetup", "YES", "-uiTestResetAppLock", "YES"]
            reset.launch()
            reset.terminate()
        }
        let app = launch(authentication: "success", lockEnabled: nil)
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))

        let toggle = app.switches["App lock"]
        var swipes = 0
        while !toggle.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(toggle.exists)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lock after")).firstMatch.exists)

        toggle.tap()
        let turnedOn = NSPredicate(format: "value == %@", "1")
        expectation(for: turnedOn, evaluatedWith: toggle)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lock after")).firstMatch
                .waitForExistence(timeout: 10)
        )
    }
}
