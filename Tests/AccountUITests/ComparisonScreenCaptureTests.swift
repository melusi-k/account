import XCTest

/// One screen, photographed on a real build with a plan in it: Settings > Budget > Budget versus actual.
///
/// This is deliberately not part of the rolling capture. That flow is a tour of the app and every
/// step in it guards with `if`, so a screen it cannot reach costs an image and the run still reports
/// success. A capture that silently omits a screen is worse than one that fails, because it is
/// evidence that lies. Every step here asserts, so a missing screen is a red run.
///
/// The plan is recorded first on purpose: with nothing planned the screen states that, which is a
/// true render but not the comparison the screen exists for. The category comes from the plan form's
/// own menu, where the categories are the ones a budget can plan, not the ones a commitment carries.
final class ComparisonScreenCaptureTests: XCTestCase {
    @MainActor
    func testCaptureBudgetVersusActual() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "comparison-\(UUID().uuidString)"
        ]
        app.launch()

        // First launch, as it opens: the accounting day is set here, and the period the comparison
        // screen reports comes from it.
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90), "The first-launch screen never appeared.")
        let saveAndStart = app.buttons["Save and start"]
        XCTAssertTrue(scrollToFind(saveAndStart, in: app), "The Save and start button was never reached.")
        saveAndStart.tap()

        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 60), "The Settings tab never appeared.")
        settingsTab.tap()

        let budgetRow = app.buttons["Budget"].firstMatch
        XCTAssertTrue(scrollToFind(budgetRow, in: app), "The Budget row was never reached in Settings.")
        budgetRow.tap()
        XCTAssertTrue(app.navigationBars["Budget"].waitForExistence(timeout: 30), "The Budget screen never opened.")

        // A plan, so the comparison has something planned to compare a record against.
        let startPlan = app.buttons["Start this period's plan"].firstMatch
        XCTAssertTrue(scrollToFind(startPlan, in: app), "The Start this period's plan button was never reached.")
        startPlan.tap()

        let addPlannedCategory = app.navigationBars.buttons["Add"]
        XCTAssertTrue(addPlannedCategory.waitForExistence(timeout: 20), "The plan's add button never appeared after opening the period's plan.")
        addPlannedCategory.tap()
        XCTAssertTrue(app.navigationBars["Plan a category"].waitForExistence(timeout: 20), "The plan form never opened.")

        let categoryPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 20), "The plan form has no category picker.")
        categoryPicker.tap()
        // The categories a budget can plan. "Household" is a commitment category and is not here,
        // which is what left run 19 with an empty plan and an empty comparison.
        let housing = app.buttons["Housing"].firstMatch
        XCTAssertTrue(housing.waitForExistence(timeout: 20), "The category menu offered no Housing option.")
        housing.tap()

        let amountField = app.textFields["Planned amount"].firstMatch
        XCTAssertTrue(amountField.waitForExistence(timeout: 20), "The plan form has no Planned amount field.")
        amountField.tapAndTypeText("1200.00", in: app)
        app.buttons["Save"].firstMatch.tap()

        XCTAssertTrue(app.navigationBars["Budget"].waitForExistence(timeout: 30), "Saving the plan did not return to the Budget screen.")
        shot(app, "budget-after-saving-the-plan")
        // The planned-by-category rows sit at the bottom of the Budget list, so they are scrolled to
        // rather than waited for: a row below the fold is not in the accessibility tree at all, and
        // waiting for it made run 24 report a plan it had just saved as missing.
        let plannedOnBudget = app.staticTexts["Housing"].firstMatch
        XCTAssertTrue(scrollToSee(plannedOnBudget, in: app), "The plan was not recorded: no Housing line on the Budget screen.")

        // The screen this capture exists for.
        let comparisonRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Budget versus actual")).firstMatch
        XCTAssertTrue(scrollToFind(comparisonRow, in: app), "The Budget versus actual row was never reached on the Budget screen.")
        comparisonRow.tap()
        XCTAssertTrue(app.navigationBars["Budget versus actual"].waitForExistence(timeout: 30), "The comparison screen never opened.")
        // Its title is not the screen: wait for the figures it exists to show, so a blank or empty
        // screen cannot be photographed and passed off as the comparison.
        XCTAssertTrue(app.staticTexts["Accounting period"].firstMatch.waitForExistence(timeout: 30), "The comparison screen opened without the period's figures.")
        XCTAssertTrue(app.staticTexts["Period"].firstMatch.waitForExistence(timeout: 20), "The comparison screen opened without the period it compares.")

        shot(app, "budget-versus-actual-with-a-plan")

        // The by-category figures are what the screen exists for, and they sit below the fold: a
        // SwiftUI List keeps the rows under it out of the accessibility tree, so they have to be
        // scrolled to the way a person scrolls. The image is taken where they are.
        // A static text under the navigation bar is visible but not "hittable", so it is scrolled to
        // by existence: asking for hittability made run 22 scroll past the row it had already found
        // and fail with the figures on screen.
        let byCategory = app.staticTexts["By category"].firstMatch
        XCTAssertTrue(scrollToSee(byCategory, in: app), "The by-category figures were never reached on the comparison screen.")
        let plannedLine = app.staticTexts["Housing"].firstMatch
        XCTAssertTrue(scrollToSee(plannedLine, in: app), "The planned category never appeared in the by-category figures.")
        // The screen's own words for this row, rather than the shape of the label it draws: runs 22,
        // 25 and 28 each failed on how a LabeledContent surfaces in the accessibility tree, never on
        // what the screen said. This line is the screen saying the category is planned and nothing
        // has been recorded against it, which is the state this capture is evidence of.
        XCTAssertTrue(app.staticTexts["Planned, with nothing recorded."].firstMatch.exists, "The planned category is not stated as planned with nothing recorded.")

        shot(app, "budget-versus-actual-by-category-with-a-plan")
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Scrolls until the element exists, for text that only has to be seen rather than tapped.
    @MainActor
    private func scrollToSee(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 15) -> Bool {
        var scrolls = 0
        while !element.exists && scrolls < limit {
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
            scrolls += 1
        }
        return element.exists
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
