import XCTest

/// Stage 3 (BL-07): the remaining critical UI journeys with accessibility assertions:
/// recording a commitment end to end (AC-043 partial: add journey, validation errors,
/// modal dismissal), the validation error summary and focus contract, and the
/// Settings reminder controls from BL-06. Per the owner's 3 December rule, a green
/// automated assertion here counts as scenario evidence, labelled owner-accepted,
/// never device-verified.
final class CommitmentJourneyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Completes the first-launch setup when it is up; a no-op once any earlier
    /// journey has finished it. Mirrors the scroll handling in
    /// FirstLaunchJourneyUITests: the save action starts below the fold and its
    /// cell only exists while rendered. The bound carries headroom for the taller
    /// post-AC-004 form (the backup offer section added a long explanation and two
    /// buttons): the loop exits as soon as the button exists, so it costs nothing.
    @MainActor
    private func completeFirstLaunchSetupIfPresent(_ app: XCUIApplication) {
        guard app.staticTexts["Welcome"].waitForExistence(timeout: 5) else { return }
        let saveButton = app.buttons["Save and start"]
        var scrolls = 0
        while !saveButton.exists && scrolls < 12 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15), "Save and start not reached after scrolling. \(app.debugDescription)")
        saveButton.tap()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
    }

    /// Opens the add-commitment sheet from wherever the journey is. The empty-state
    /// overlay and the toolbar button share the "Add commitment" label, so the
    /// first match wins.
    @MainActor
    private func openAddCommitmentSheet(_ app: XCUIApplication) {
        let addButton = app.buttons["Add commitment"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 15))
        addButton.tap()
        XCTAssertTrue(app.textFields["Name, required"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testAddCommitmentJourneyShowsItInTheList() throws {
        let app = XCUIApplication()
        app.launch()
        completeFirstLaunchSetupIfPresent(app)

        openAddCommitmentSheet(app)

        let nameField = app.textFields["Name, required"]
        nameField.tap()
        nameField.typeText("Rent")

        // SwiftUI exposes a labelled Picker as "<title>, <label>" (for example
        // "Category, Category, required"), so match on the prefix rather than the
        // exact string. Menu choices appear as buttons.
        let categoryPicker = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Category")
        ).firstMatch
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 10))
        categoryPicker.tap()
        let household = app.buttons["Household"].firstMatch
        XCTAssertTrue(household.waitForExistence(timeout: 10))
        household.tap()

        let typePicker = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Type")
        ).firstMatch
        XCTAssertTrue(typePicker.waitForExistence(timeout: 10))
        typePicker.tap()
        let onceOff = app.buttons["Once-off"].firstMatch
        XCTAssertTrue(onceOff.waitForExistence(timeout: 10))
        onceOff.tap()

        app.buttons["Save"].firstMatch.tap()

        // The sheet dismisses and the new commitment is listed.
        XCTAssertTrue(app.staticTexts["Rent"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["No commitments yet"].exists)
    }

    @MainActor
    func testSavingAnEmptyFormShowsTheValidationSummaryAndCancels() throws {
        let app = XCUIApplication()
        app.launch()
        completeFirstLaunchSetupIfPresent(app)

        openAddCommitmentSheet(app)
        app.buttons["Save"].firstMatch.tap()

        // The error summary is a VoiceOver-focusable header listing every issue.
        XCTAssertTrue(app.staticTexts["Check these fields"].waitForExistence(timeout: 10))

        // Cancelling an untouched form needs no confirmation and returns to the list.
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add commitment"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testSettingsShowsReminderControlsWithTheExpectedDefaults() throws {
        let app = XCUIApplication()
        app.launch()
        completeFirstLaunchSetupIfPresent(app)

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))

        let monthEndToggle = app.switches["Month-end reminder"]
        var scrolls = 0
        while !monthEndToggle.exists && scrolls < 6 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(monthEndToggle.waitForExistence(timeout: 10))
        // Decision 25: the month-end reminder defaults on.
        XCTAssertEqual(monthEndToggle.value as? String, "1")

        let nudgeToggle = app.switches["Mid-month nudge"]
        XCTAssertTrue(nudgeToggle.exists)
        // Nudge defaults off (Settings-only, no system prompt from it).
        XCTAssertEqual(nudgeToggle.value as? String, "0")

        // Permission has not been requested in any journey, so the explicit
        // affirmative action is offered rather than a system prompt (Decisions 25, 90).
        scrolls = 0
        while !app.buttons["Turn on reminders"].exists && scrolls < 4 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(app.buttons["Turn on reminders"].exists)
    }
}
