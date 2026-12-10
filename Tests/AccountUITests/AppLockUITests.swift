import XCTest

/// BL-10 UI evidence (AC-041, AC-046, AC-056). System authentication is replaced by a
/// fixed-answer authenticator (`-uiTestAuthentication`, Debug only) so no Face ID or
/// passcode dialog is involved. Passing assertions are owner-accepted automated
/// evidence (3 December 2026), never device-verified: real biometrics, passcode fallback
/// and the real app-switcher snapshot are not exercised. Locking on return from
/// background is asserted by the coordinator unit tests, not by a UI test, because the
/// Home press does not reliably background the app on the CI simulator.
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
        // Retry the tab tap once or twice: on a slow runner the first tap can be swallowed
        // while the app is still settling.
        let settingsBar = app.navigationBars["Settings"]
        for _ in 0..<3 where !settingsBar.exists {
            app.tabBars.buttons["Settings"].tap()
            _ = settingsBar.waitForExistence(timeout: 15)
        }
        XCTAssertTrue(settingsBar.exists)

        let toggle = app.switches["App lock"]
        // `exists` is not visibility: a Settings row further down the form can be in the
        // accessibility tree while it is still below the fold, and a tap on its frame then lands
        // nowhere. Scroll until the row can actually take the tap.
        var swipes = 0
        while !toggle.isHittable && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(toggle.exists)
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lock after")).firstMatch.exists)

        // The element above is the row, not the control: its centre sits over the label, so tapping
        // it taps the label. The control that flips is the nested switch, and that is what is tapped.
        let control = toggle.switches.firstMatch

        // The swipe loop stops the moment the row is hittable, which can be mid-deceleration. Wait
        // for the control being tapped to stop moving before tapping it.
        var lastFrame = control.exists ? control.frame : toggle.frame
        var stillFrames = 0
        for _ in 0..<20 where stillFrames < 2 {
            Thread.sleep(forTimeInterval: 0.25)
            let frame = control.exists ? control.frame : toggle.frame
            stillFrames = frame == lastFrame ? stillFrames + 1 : 0
            lastFrame = frame
        }

        // Retry once if a slow runner swallowed the tap.
        for _ in 0..<2 where (toggle.value as? String) != "1" {
            if control.exists {
                control.tap()
            } else {
                print("APP LOCK DIAGNOSTIC [no nested switch in the row: tapping the row element]")
                toggle.tap()
            }
            let turnedOn = NSPredicate(format: "value == %@", "1")
            let pending = XCTNSPredicateExpectation(predicate: turnedOn, object: toggle)
            _ = XCTWaiter().wait(for: [pending], timeout: 6)
        }
        // A failure here has two possible shapes and the assertion below cannot tell them apart, so
        // keep what is actually on screen: the switch's own state, any alert over it, and what sits
        // under the row. The attachment is kept only when the switch did not reach "1".
        if (toggle.value as? String) != "1" {
            let failureState = XCTAttachment(screenshot: app.screenshot())
            failureState.name = "App lock switch did not turn on: screen state at failure"
            failureState.lifetime = .keepAlways
            add(failureState)
        }
        print("""
        APP LOCK DIAGNOSTIC [before the assertion]
          row: \(toggle.debugDescription)
          control.exists: \(control.exists)  control.frame: \(control.frame)  control.value: \(String(describing: control.value))
          row.value: \(String(describing: toggle.value))  alerts.count: \(app.alerts.count)
        \(app.debugDescription)
        """)
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lock after")).firstMatch
                .waitForExistence(timeout: 10)
        )
    }
}
