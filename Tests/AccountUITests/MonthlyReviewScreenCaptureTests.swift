import XCTest

/// One screen, photographed on a real build with something in it: Account > Monthly review.
///
/// The same shape as ComparisonScreenCaptureTests, and for the same reason: the rolling capture is a
/// tour whose every step guards with `if`, so a screen it cannot reach costs an image while the run
/// still reports success. Every step here asserts, so a missing screen is a red run.
///
/// A commitment due today is saved in an isolated fixture store. The review reads its planned
/// line directly from reconciliation, so there is no need to finish the accounting walkthrough.
final class MonthlyReviewScreenCaptureTests: XCTestCase {
    @MainActor
    func testCaptureMonthlyReview() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "monthly-review-\(UUID().uuidString)"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90), "The first-launch screen never appeared.")
        let saveAndStart = app.buttons["Save and start"]
        XCTAssertTrue(scrollToFind(saveAndStart, in: app), "The Save and start button was never reached.")
        saveAndStart.tap()

        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["No commitments yet"].waitForExistence(timeout: 30), "The capture did not start in an empty fixture store.")

        // One commitment, with an amount, so the review has a populated line.
        let addCommitment = app.buttons["AddCommitmentToolbar"]
        XCTAssertTrue(scrollToFind(addCommitment, in: app), "The Add commitment button was never reached.")
        addCommitment.tap()

        let nameField = app.textFields["Name, required"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 20), "The commitment form has no Name field.")
        nameField.tapAndTypeText("Rent", in: app)

        let categoryPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 20), "The commitment form has no category picker.")
        categoryPicker.tap()
        let household = app.buttons["Household"].firstMatch
        XCTAssertTrue(household.waitForExistence(timeout: 20), "The category menu offered no Household option.")
        household.tap()

        let typePicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Type")).firstMatch
        XCTAssertTrue(scrollToFind(typePicker, in: app), "The commitment form has no reachable Type picker.")
        typePicker.tap()
        let onceOff = app.buttons["Once-off"].firstMatch
        XCTAssertTrue(onceOff.waitForExistence(timeout: 20), "The Type menu offered no Once-off option.")
        onceOff.tap()

        // The form is presented over the commitments list. The first collection can be the list
        // behind it, so swipe the frontmost surface as the commitment journey does.
        let amountField = app.textFields["Amount"]
        for _ in 0..<8 where !amountField.isHittable { app.swipeUp() }
        XCTAssertTrue(amountField.isHittable, "The commitment form has no reachable Amount field. \(app.debugDescription)")
        amountField.tapAndTypeText("5000", in: app)
        XCTAssertEqual(amountField.value as? String, "5000", "The seeded amount must reach the form before saving.")

        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(scrollToFind(save, in: app), "The commitment form Save button was not reachable.")
        save.tap()
        // #285 draws the due line above the list, so the row this save adds can start below the
        // fold; scroll to it instead of asserting it is already on screen.
        let savedRent = app.staticTexts["Rent"].firstMatch
        XCTAssertTrue(scrollToFind(savedRent, in: app), "The commitment was not saved: no Rent row appeared. \(app.debugDescription)")

        let accountTab = app.tabBars.buttons["Account"]
        XCTAssertTrue(accountTab.waitForExistence(timeout: 60), "The Account tab never appeared.")
        accountTab.tap()

        let reviewRow = app.buttons["Monthly review"].firstMatch
        XCTAssertTrue(scrollToFind(reviewRow, in: app), "The Monthly review row was never reached on the Account screen.")
        reviewRow.tap()
        XCTAssertTrue(app.navigationBars["Monthly review"].waitForExistence(timeout: 30), "The monthly review screen never opened.")
        // The title and section header are not evidence of a populated review.
        XCTAssertTrue(app.staticTexts["Accounting period"].firstMatch.waitForExistence(timeout: 30), "The monthly review opened without its accounting period.")
        let rent = app.staticTexts["Rent"].firstMatch
        XCTAssertTrue(scrollToFind(rent, in: app), "The seeded Rent line is not visible in the monthly review. \(app.debugDescription)")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "monthly-review"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Scrolls until the element exists and can be tapped, and fails loudly if it never does.
    @MainActor
    private func scrollToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 15) -> Bool {
        var scrolls = 0
        while !(element.exists && element.isHittable) && scrolls < limit {
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
            scrolls += 1
        }
        return element.exists && element.isHittable
    }
}
