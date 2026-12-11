import XCTest

/// FIN-11's screen: a goal can be created, contributed to, put away and brought back.
///
/// A unit test can prove `SavingsGoalManagement` works; it cannot prove the screen calls it. These
/// tests tap the controls the identifiers name and read the result back off the screen, which is
/// the only evidence that the wiring exists. They are labelled owner-accepted, never
/// device-verified.
final class SavingsGoalsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchSavingsScreen() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            "-accountingDay", "1",
            "-primaryCurrencyCode", "ZAR"
        ]
        app.launch()

        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings tab not reachable. \(app.debugDescription)")
        settings.tap()

        // The Money section sits below the fold.
        let savings = app.buttons["Savings goals"].firstMatch
        var swipes = 0
        while !(savings.exists && savings.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(savings.waitForExistence(timeout: 15), "Savings goals link not reachable. \(app.debugDescription)")
        savings.tap()
        return app
    }

    @MainActor
    private func createGoal(_ app: XCUIApplication, name: String, target: String?) {
        let add = app.buttons["savings-add-goal"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15), "Add goal not reachable. \(app.debugDescription)")
        add.tap()

        let nameField = app.textFields["savings-goal-name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 15))
        nameField.tap()
        nameField.typeText(name)

        if let target {
            let targetField = app.textFields["savings-goal-target"]
            targetField.tap()
            targetField.typeText(target)
        }

        app.buttons["savings-goal-save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 15), "The goal is not in the list after saving. \(app.debugDescription)")
    }

    @MainActor
    func testCreatingAGoalShowsItInTheList() throws {
        let app = launchSavingsScreen()
        createGoal(app, name: "Emergency fund", target: "20000")
        XCTAssertTrue(app.staticTexts["Nothing contributed yet"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testRecordingAContributionChangesTheProgress() throws {
        let app = launchSavingsScreen()
        createGoal(app, name: "Emergency fund", target: "20000")

        app.buttons["savings-contribute-Emergency fund"].firstMatch.tap()

        let amount = app.textFields["savings-contribution-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 15), "The contribution form did not open. \(app.debugDescription)")
        amount.tap()
        amount.typeText("500")
        app.buttons["savings-contribution-save"].firstMatch.tap()

        // The row reads the new figure, which only happens if the contribution reached the register.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "500")).firstMatch.waitForExistence(timeout: 15),
            "Progress did not change after the contribution. \(app.debugDescription)"
        )
    }

    @MainActor
    func testPuttingAGoalAwayKeepsItReachableAndRestorable() throws {
        let app = launchSavingsScreen()
        createGoal(app, name: "Holiday", target: "9000")

        app.buttons["Put away"].firstMatch.tap()

        // The goal leaves the active list but stays reachable in the Put away section.
        let restore = app.buttons["savings-restore-Holiday"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 15), "A put-away goal is not reachable. \(app.debugDescription)")

        restore.tap()
        XCTAssertTrue(app.staticTexts["Holiday"].waitForExistence(timeout: 15), "Restoring did not bring the goal back.")
    }
}
