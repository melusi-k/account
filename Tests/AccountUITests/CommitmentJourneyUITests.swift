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
        nameField.tapAndTypeText("Rent", in: app)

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

        // The sheet dismisses and the new commitment is listed. #285 draws the due line above the
        // list, so the row this save adds can start below the fold; scroll to it instead of
        // asserting it is already on screen.
        let rentRow = app.staticTexts["Rent"].firstMatch
        for _ in 0..<8 where !(rentRow.exists && rentRow.isHittable) { app.swipeUp() }
        XCTAssertTrue(rentRow.waitForExistence(timeout: 15))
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

    /// Each field keeps the text that was typed into it.
    ///
    /// The three fields on this form shared one Bool focus value, and a Bool shared by three
    /// fields makes them all claim the same focus: SwiftUI resolves it to the first of them in
    /// the hierarchy, so tapping Amount or Note can send the keyboard, and the text, back to
    /// Name. This types into all three in turn and asserts each one holds its own text, which is
    /// the assertion that fails on that behaviour.
    @MainActor
    func testEachFieldKeepsItsOwnText() throws {
        let app = XCUIApplication()
        app.launch()
        completeFirstLaunchSetupIfPresent(app)

        openAddCommitmentSheet(app)

        let nameField = app.textFields["Name, required"]
        nameField.tapAndTypeText("Rent", in: app)

        let amountField = app.textFields["Amount"]
        scrollTo(amountField, in: app)
        amountField.tapAndTypeText("250.00", in: app)

        let noteField = app.textFields["One-line note"]
        scrollTo(noteField, in: app)
        noteField.tapAndTypeText("Paid from the joint account", in: app)

        XCTAssertEqual(
            nameField.value as? String,
            "Rent",
            "The name field does not hold its own text. \(app.debugDescription)"
        )
        XCTAssertEqual(
            amountField.value as? String,
            "250.00",
            "The amount field does not hold its own text. \(app.debugDescription)"
        )
        XCTAssertEqual(
            noteField.value as? String,
            "Paid from the joint account",
            "The note field does not hold its own text. \(app.debugDescription)"
        )
    }

    /// Scrolls the form until the element can be tapped, so a field below the fold is reachable.
    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        var scrolls = 0
        while !element.isHittable && scrolls < 8 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(
            element.isHittable,
            "Could not bring \(element) on screen to tap it. \(app.debugDescription)"
        )
    }
}
