import XCTest

/// Stage 3 evidence strengthening (AC-001-003, AC-043-045). The permission states iOS
/// controls are driven by the Debug-only `-uiTestNotificationPermission` launch
/// argument (a fixed-answer scheduler), so no real system prompt is involved. Passing
/// assertions here are owner-accepted automated evidence (3 December 2026), never
/// device-verified: the real iOS prompt, VoiceOver itself, Increase Contrast and
/// Reduce Motion are not exercised.
final class ReminderAndAccessibilityUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Launches fresh (setup forced to show), with a fixed notification permission.
    @MainActor
    private func launchFresh(
        permission: String,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-uiTestNotificationPermission", permission
        ] + extraArguments
        app.launch()
        return app
    }

    /// Swipes up until the element is rendered (Form cells only exist while visible).
    @MainActor
    private func scrollUntilExists(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        var swipes = 0
        while !element.exists && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    @MainActor
    private func finishSetup(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))
        let save = app.buttons["Save and start"]
        scrollUntilExists(save, in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        save.tap()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        // A tab tap can be swallowed while the setup sheet is still dismissing on a slow
        // runner, so tap again once if the Settings screen has not appeared.
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        if !app.navigationBars["Settings"].waitForExistence(timeout: 8) {
            tab.tap()
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func addCommitment(named name: String, in app: XCUIApplication) {
        let add = app.buttons["Add commitment"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        let nameField = app.textFields["Name, required"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 15))
        nameField.tap()
        nameField.typeText(name)

        let category = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        scrollUntilExists(category, in: app)
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        category.tap()
        let household = app.buttons["Household"].firstMatch
        XCTAssertTrue(household.waitForExistence(timeout: 10))
        household.tap()

        let type = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Type")).firstMatch
        scrollUntilExists(type, in: app)
        XCTAssertTrue(type.waitForExistence(timeout: 10))
        type.tap()
        let onceOff = app.buttons["Once-off"].firstMatch
        XCTAssertTrue(onceOff.waitForExistence(timeout: 10))
        onceOff.tap()

        app.buttons["Save"].firstMatch.tap()
    }

    // MARK: AC-001 / AC-002 / AC-003

    /// AC-001: finish onboarding without confirming the reminder explanation. Setup
    /// completes with no permission request, and Settings still offers the explicit
    /// turn-on action rather than a granted state.
    @MainActor
    func testOnboardingWithoutConfirmingRemindersLeavesTheExplicitActionOffered() throws {
        let app = launchFresh(permission: "notDetermined")
        finishSetup(app)
        openSettings(app)

        let turnOn = app.buttons["Turn on reminders"]
        scrollUntilExists(turnOn, in: app)
        XCTAssertTrue(turnOn.exists)
        XCTAssertFalse(app.staticTexts["Reminders are on."].exists)
    }

    /// AC-001: choose a reminder time during onboarding and see it saved. The picker
    /// starts at the 18:00 starting position; the test drives it to 19:30, finishes
    /// setup, and Settings shows the chosen time, proving the choice was stored
    /// rather than imposed.
    @MainActor
    func testChoosingAReminderTimeDuringOnboardingIsSavedAndShown() throws {
        let app = launchFresh(permission: "notDetermined")
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))

        // The reminder row carries the current time in its label; it may be one cell
        // ("Month-end reminder time, 6:00 PM") or a separate time button.
        var timeControl = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Month-end reminder time"))
            .firstMatch
        if !timeControl.exists {
            timeControl = app.buttons
                .matching(NSPredicate(format: "label MATCHES %@", ".*\\d{1,2}:\\d{2}.*"))
                .firstMatch
        }
        scrollUntilExists(timeControl, in: app)
        XCTAssertTrue(timeControl.waitForExistence(timeout: 10))
        timeControl.tap()

        let hourWheel = app.pickerWheels.element(boundBy: 0)
        XCTAssertTrue(hourWheel.waitForExistence(timeout: 10))
        hourWheel.adjust(toPickerWheelValue: "7 o'clock")
        let minuteWheel = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(minuteWheel.waitForExistence(timeout: 5))
        minuteWheel.adjust(toPickerWheelValue: "30 minutes")
        if app.pickerWheels.count > 2 {
            // 12-hour locale: pin the period so the choice is 19:30, shown as 7:30 PM.
            app.pickerWheels.element(boundBy: 2).adjust(toPickerWheelValue: "PM")
        }

        finishSetup(app)
        openSettings(app)

        // 12-hour locales show "7:30 PM"; 24-hour locales show "19:30" or "07:30",
        // all of which contain "7:30". The 18:00 starting position never would.
        let savedTime = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "7:30"))
            .firstMatch
        scrollUntilExists(savedTime, in: app)
        XCTAssertTrue(savedTime.exists, "Settings shows the 19:30 reminder time chosen during setup")
    }

    /// AC-002: affirmatively confirm the reminder explanation during onboarding.
    @MainActor
    func testConfirmingTheReminderExplanationDuringOnboardingTurnsRemindersOn() throws {
        let app = launchFresh(permission: "grantOnRequest")
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))
        let turnOn = app.buttons["Turn on reminders"]
        scrollUntilExists(turnOn, in: app)
        XCTAssertTrue(turnOn.waitForExistence(timeout: 10))
        turnOn.tap()
        XCTAssertTrue(app.staticTexts["Reminders are on."].waitForExistence(timeout: 10))
        finishSetup(app)
    }

    /// AC-003: with notifications denied, Settings explains it, offers the way to
    /// fix it, and the rest of the app stays usable.
    @MainActor
    func testDeniedNotificationPermissionShowsTheSettingsExplanationAndKeepsTheAppUsable() throws {
        let app = launchFresh(permission: "denied")
        finishSetup(app)
        openSettings(app)

        let openSettingsButton = app.buttons["Open iOS Settings"]
        scrollUntilExists(openSettingsButton, in: app)
        XCTAssertTrue(openSettingsButton.exists)
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "Reminders are unavailable")
            ).firstMatch.exists
        )

        // Not blocked: the other tabs still work.
        app.tabBars.buttons["Commitments"].tap()
        XCTAssertTrue(app.buttons["Add commitment"].firstMatch.waitForExistence(timeout: 10))
    }

    // MARK: AC-043 (journeys beyond add)

    /// AC-043: edit journey with labelled controls: open a commitment, edit its name,
    /// save, and see the new name.
    @MainActor
    func testEditCommitmentJourneyRenamesTheCommitment() throws {
        let app = launchFresh(permission: "notDetermined")
        finishSetup(app)
        addCommitment(named: "Water", in: app)

        let row = app.staticTexts["Water"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()

        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()

        let nameField = app.textFields["Name, required"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        nameField.tap()
        nameField.typeText(" bill")
        // On a slow runner the field value can lag the typed text, so wait for it.
        let typed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Water bill"),
            object: nameField
        )
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 10), .completed, "Name field shows \(String(describing: nameField.value))")
        app.buttons["Save"].firstMatch.tap()

        // The edit sheet closes on a successful save. If an alert (duplicate, blocked
        // period or save error) is up instead, report which one it is.
        let alert = app.alerts.firstMatch
        XCTAssertFalse(alert.waitForExistence(timeout: 3), "Unexpected alert after saving the edit: \(alert.debugDescription)")
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 20), "The edit sheet did not close after Save")

        let renamed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Water bill"))
            .firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 20), "The renamed commitment is not shown")
    }

    // MARK: AC-044

    /// AC-044: at the largest accessibility text size, with a long name, the add
    /// journey still completes: every control stays reachable by scrolling and the
    /// long name is listed.
    @MainActor
    func testAddJourneyCompletesAtTheLargestAccessibilityTextSizeWithALongName() throws {
        let app = launchFresh(
            permission: "notDetermined",
            extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        finishSetup(app)
        addCommitment(named: "Quarterly municipal rates and refuse collection instalment", in: app)

        let listed = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Quarterly municipal")
        ).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 20))
    }

    // MARK: AC-045

    /// AC-045 (dark appearance only): the setup, tabs and Settings reminder controls
    /// render and work in dark appearance. Increase Contrast and Reduce Motion are not
    /// exercised here.
    @MainActor
    func testSettingsReminderControlsWorkInDarkAppearance() throws {
        XCUIDevice.shared.appearance = .dark
        addTeardownBlock { XCUIDevice.shared.appearance = .light }

        let app = launchFresh(permission: "notDetermined")
        finishSetup(app)
        openSettings(app)

        let monthEnd = app.switches["Month-end reminder"]
        scrollUntilExists(monthEnd, in: app)
        XCTAssertTrue(monthEnd.exists)
        XCTAssertEqual(monthEnd.value as? String, "1")
    }
}
