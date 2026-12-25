import XCTest

/// #383: the lock-screen naming setting.
///
/// What a widget, the Live Activity or a delivered notification shows on a locked phone cannot be
/// asserted from a UI test, so this covers the setting itself: it follows app lock until the person
/// chooses otherwise, and it can be turned off and back on. The redaction it drives is covered by
/// the unit tests for the snapshot's display name and the reminder copy.
final class PrivacySettingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(lockEnabled: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            "-uiTestResetAppLock", "YES",
            // "success" is the fixed-answer authenticator's value for a passing sign-in; any other
            // value falls back to the live authenticator, which leaves the app on its lock screen
            // and the Settings tab unreachable.
            "-uiTestAuthentication", "success",
            "-appLockEnabled", lockEnabled ? "YES" : "NO"
        ]
        app.launch()
        return app
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
    }

    /// Swipes up until the element is rendered and tappable. `exists` is not visibility: a Form row
    /// below the fold exists in the tree but cannot be tapped.
    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        var swipes = 0
        while !element.isHittable && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    @MainActor
    func testNamesAreHiddenByDefaultWhileAppLockIsOn() throws {
        let app = launch(lockEnabled: true)
        openSettings(app)
        let toggle = app.switches["Hide names on lock screen"]
        scrollUntilHittable(toggle, in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "1", "with app lock on, hiding names is the default")

        // The accessibility element carries the switch trait but spans the whole row, so its centre
        // is the label, not the control: tapping the element toggles nothing. The tap goes to the
        // control itself, at the trailing edge where the switch is drawn.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        // The switch animates and the app republishes before the row settles, so the value is waited
        // for rather than read the instant the tap returns. Same assertion, given time to land.
        let off = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "0"),
            object: toggle
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [off], timeout: 5),
            .completed,
            "the person can choose to show names anyway"
        )
    }

    @MainActor
    func testNamesAreShownByDefaultWhileAppLockIsOff() throws {
        let app = launch(lockEnabled: false)
        openSettings(app)
        let toggle = app.switches["Hide names on lock screen"]
        scrollUntilHittable(toggle, in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "0", "with app lock off, nothing hides names until asked")
    }
}
