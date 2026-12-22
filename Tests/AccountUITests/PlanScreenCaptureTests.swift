import XCTest

/// One screen, photographed on a real build: Account > Plan.
///
/// The same shape as MonthlyReviewScreenCaptureTests, and for the same reason: the rolling capture
/// is a tour whose every step guards with `if`, so a screen it cannot reach costs an image while the
/// run still reports success. Every step here asserts, so a missing screen is a red run.
///
/// Two images: the period before anything is in it, and the same period once a commitment gives it
/// something to show. The empty image is the one that matters most, because a screen that shows a
/// column of noughts where a period has nothing in it is the failure this page exists to avoid.
final class PlanScreenCaptureTests: XCTestCase {
    @MainActor
    func testCapturePlanScreen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "plan-screen-\(UUID().uuidString)"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90), "The first-launch screen never appeared.")
        let saveAndStart = app.buttons["Save and start"]
        XCTAssertTrue(scrollToFind(saveAndStart, in: app), "The Save and start button was never reached.")
        saveAndStart.tap()

        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["No commitments yet"].waitForExistence(timeout: 30), "The capture did not start in an empty fixture store.")

        // The empty period first, before anything is recorded.
        openPlan(app)
        let emptyMessage = app.staticTexts["Nothing is planned or recorded in this period yet."].firstMatch
        XCTAssertTrue(emptyMessage.waitForExistence(timeout: 30), "The Plan screen did not state that the period is empty. \(app.debugDescription)")
        let emptyShot = XCTAttachment(screenshot: app.screenshot())
        emptyShot.name = "plan-empty"
        emptyShot.lifetime = .keepAlways
        add(emptyShot)

        // Back to the commitments list to give the period something in it.
        app.navigationBars["Plan"].buttons.firstMatch.tap()
        let commitmentsTab = app.tabBars.buttons["Commitments"]
        XCTAssertTrue(commitmentsTab.waitForExistence(timeout: 30), "The Commitments tab never appeared.")
        commitmentsTab.tap()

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

        let amountField = app.textFields["Amount"]
        for _ in 0..<8 where !amountField.isHittable { app.swipeUp() }
        XCTAssertTrue(amountField.isHittable, "The commitment form has no reachable Amount field. \(app.debugDescription)")
        amountField.tapAndTypeText("5000", in: app)

        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(scrollToFind(save, in: app), "The commitment form Save button was not reachable.")
        save.tap()
        // #285 draws the due line above the list, so the row this save adds can start below the
        // fold; scroll to it instead of asserting it is already on screen.
        let savedRent = app.staticTexts["Rent"].firstMatch
        XCTAssertTrue(scrollToFind(savedRent, in: app), "The commitment was not saved: no Rent row appeared. \(app.debugDescription)")

        // The same period, now with a plan figure and a commitment in it.
        openPlan(app)
        // A row, not a section header: headers are rendered upper-cased in this list style, so a
        // header's accessibility label is not the string written in the view.
        let expectedIncome = app.staticTexts["Expected income"].firstMatch
        XCTAssertTrue(expectedIncome.waitForExistence(timeout: 30), "The Plan screen does not show the expected income row. \(app.debugDescription)")
        XCTAssertFalse(
            app.staticTexts["Nothing is planned or recorded in this period yet."].firstMatch.exists,
            "The period still calls itself empty while a commitment is scheduled in it."
        )
        let populatedShot = XCTAttachment(screenshot: app.screenshot())
        populatedShot.name = "plan-populated"
        populatedShot.lifetime = .keepAlways
        add(populatedShot)

        // The upcoming rows are one accessibility element each ("Next due, name, date"), so the
        // commitment's name is part of a longer label rather than a static text of its own.
        let rent = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Rent")).firstMatch
        XCTAssertTrue(scrollToFind(rent, in: app), "The seeded commitment is not visible on the Plan screen. \(app.debugDescription)")
        let lowerShot = XCTAttachment(screenshot: app.screenshot())
        lowerShot.name = "plan-populated-coming-up"
        lowerShot.lifetime = .keepAlways
        add(lowerShot)

        // The very bottom: the last gap row and the three links. A row that ends up under the tab
        // bar is the clipping this capture exists to catch, so the image is taken where the list
        // stops rather than where it happens to look tidy.
        let lastLink = app.buttons["Monthly account"].firstMatch
        XCTAssertTrue(scrollToFind(lastLink, in: app), "The Monthly account link was never reached at the bottom of the Plan screen. \(app.debugDescription)")
        XCTAssertTrue(lastLink.isHittable, "The last link is on screen but not tappable, which means something is over it.")
        let bottomShot = XCTAttachment(screenshot: app.screenshot())
        bottomShot.name = "plan-populated-bottom"
        bottomShot.lifetime = .keepAlways
        add(bottomShot)
    }

    /// Account tab, then the Plan row, then the screen's own title.
    @MainActor
    private func openPlan(_ app: XCUIApplication) {
        let accountTab = app.tabBars.buttons["Account"]
        XCTAssertTrue(accountTab.waitForExistence(timeout: 60), "The Account tab never appeared.")
        accountTab.tap()
        let planRow = app.buttons["Plan"].firstMatch
        XCTAssertTrue(scrollToFind(planRow, in: app), "The Plan row was never reached on the Account screen. \(app.debugDescription)")
        planRow.tap()
        XCTAssertTrue(app.navigationBars["Plan"].waitForExistence(timeout: 30), "The Plan screen never opened.")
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
