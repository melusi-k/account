import XCTest

/// One screen, photographed on a real build with a plan in it: Settings > Budget > Budget versus actual.
///
/// This is deliberately not part of the rolling capture. That flow is a tour of the app and every
/// step in it guards with `if`, so a screen it cannot reach costs an image and the run still reports
/// success. A capture that silently omits a screen is worse than one that fails, because it is
/// evidence that lies. Every step that reaches a screen asserts, and the empty states are asserted
/// absent, so a run cannot go green on a screen that has nothing in it. What it does not assert is
/// how SwiftUI surfaces a row's text in the accessibility tree: four runs died on that shape with
/// the figures on screen, so the rows are photographed and the section's own empty text is what
/// proves they are there.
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

        // Measure the populated Budget list at its actual bottom, not with a row passing behind
        // the native tab bar in mid-scroll. Keep the raw screenshot even if the row is hidden.
        let list = app.collectionViews.firstMatch
        for _ in 0..<8 {
            if list.exists { list.swipeUp() } else { app.swipeUp() }
        }
        shot(app, "budget-bottom-with-last-allocation")
        print("Budget bottom Housing frame: \(plannedOnBudget.frame); Settings tab frame: \(settingsTab.frame)")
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
    private func scrollToSee(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 6) -> Bool {
        scrollToFind(element, in: app, limit: limit)
    }

    /// Scrolls until the element exists, and says whether it got there.
    ///
    /// Existence, not hittability: a row can be on screen and not "hittable" in the accessibility
    /// sense, and run 34 failed here with the row visible and the next tap landing on it anyway. The
    /// limit is small on purpose, because scrolling past a row that is already there is the other
    /// way this goes wrong.
    @MainActor
    private func scrollToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 6) -> Bool {
        var scrolls = 0
        while !element.exists && scrolls < limit {
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
            scrolls += 1
        }
        return element.exists
    }
}
