import XCTest

/// FIN-11's screen: a goal can be created, contributed to, put away and brought back.
///
/// A unit test can prove `SavingsGoalManagement` works; it cannot prove the screen calls it. These
/// tests tap the controls the identifiers name and read the result back off the row itself, which is
/// the only evidence that the wiring exists.
///
/// Every launch passes `-uiTestStoreName` with a name that has never existed, so each test opens a
/// store of its own and no test can see another's writes. That is what makes the suite independent:
/// a shared store, however it is cleared, can only be as clean as the previous process's exit. Each
/// test also names its own goal, so a stale row from any other source cannot satisfy an assertion.
final class SavingsGoalsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchSavingsScreen() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            // A store of this test's own, so no test can see another's writes and nothing depends on
            // how quickly the previous process exited.
            "-uiTestStoreName", "savings-goals-\(UUID().uuidString)",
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

        // The store is this test's own only while the app honours `-uiTestStoreName`. If it stops,
        // every test silently shares the default store and the assertions below start passing on
        // whatever ran before. This is the check that catches that: an empty list here means the
        // named store was used.
        XCTAssertTrue(
            app.staticTexts["No savings goals yet"].waitForExistence(timeout: 10),
            "The savings store was not empty, so -uiTestStoreName was not honoured and this test is sharing the default store. \(app.debugDescription)"
        )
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
        XCTAssertTrue(
            app.staticTexts[name].waitForExistence(timeout: 15),
            "The goal is not in the list after saving, so the save did not reach the store. \(app.debugDescription)"
        )
    }

    @MainActor
    func testCreatingAGoalShowsItInTheList() throws {
        let app = launchSavingsScreen()
        createGoal(app, name: "Goal \(UUID().uuidString.prefix(8))", target: "20000")
        XCTAssertTrue(app.staticTexts["Nothing contributed yet"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testRecordingAContributionChangesTheProgress() throws {
        let app = launchSavingsScreen()
        let name = "Goal \(UUID().uuidString.prefix(8))"
        createGoal(app, name: name, target: "20000")

        app.buttons["savings-contribute-\(name)"].firstMatch.tap()

        let amount = app.textFields["savings-contribution-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 15), "The contribution form did not open. \(app.debugDescription)")
        amount.tap()
        amount.typeText("500")
        app.buttons["savings-contribution-save"].firstMatch.tap()

        // The row's own progress text, named for this goal, rather than any text that contains 500.
        let progress = app.staticTexts["savings-progress-\(name)-ZAR"]
        if !progress.waitForExistence(timeout: 15) {
            // The form refuses a contribution by staying on screen and saying why, so read that
            // rather than inferring the reason from a row that did not change. Without this the
            // failure says only that nothing appeared, which is the symptom and not the cause.
            let said = formMessages(app)
            XCTFail(
                "The contribution did not reach the register: the row still shows no contributed figure. "
                    + "The form said: \(said.isEmpty ? "nothing at all, and it is still open" : said)"
            )
            return
        }
        XCTAssertTrue(progress.label.contains("500"), "The row reads \(progress.label) rather than the contributed amount.")
    }

    /// Every line of text the contribution form is currently showing, so a refusal names itself in
    /// the failure instead of leaving the reason to be guessed from the log.
    @MainActor
    private func formMessages(_ app: XCUIApplication) -> String {
        let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
            .filter { !$0.isEmpty && $0 != "Amount" && $0 != "Currency" && $0 != "Date" }
        return labels.joined(separator: " | ")
    }

    @MainActor
    func testPuttingAGoalAwayKeepsItReachableAndRestorable() throws {
        let app = launchSavingsScreen()
        let name = "Goal \(UUID().uuidString.prefix(8))"
        createGoal(app, name: name, target: "9000")

        // The row's own button, not the first one in the list.
        app.buttons["savings-putaway-\(name)"].firstMatch.tap()

        let restore = app.buttons["savings-restore-\(name)"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 15), "A put-away goal is not reachable. \(app.debugDescription)")

        restore.tap()
        XCTAssertTrue(
            app.buttons["savings-contribute-\(name)"].waitForExistence(timeout: 15),
            "Restoring did not bring the goal back into the active list. \(app.debugDescription)"
        )
    }
}
