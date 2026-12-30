import XCTest

/// FIN-03 income screen: every row on it can be edited.
///
/// The screen shipped with the source editor reachable only by swiping a row, and with no editor
/// at all for an expectation or for a received row: tapping any row did nothing, and
/// `IncomeManagement.updateEvent` and `IncomeManagement.updateReceipt` were implemented and
/// unreachable. These tests tap the row itself and change a value through the editor, then reopen
/// the row and read the value back, which is the only way to prove the tap is attached: a unit
/// test can prove the management calls work, never that the screen calls them. Both tests fail on
/// the build before this change because the tap does nothing.
final class IncomeEditUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Launches straight into the income screen. First launch setup is skipped and the accounting
    /// day and primary currency are pinned so the period and the currency picker are known.
    @MainActor
    private func launchIncomeScreen() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            "-accountingDay", "1",
            "-primaryCurrencyCode", "ZAR",
            // #482: print which branch the receipt save takes, so the next failing run names the
            // cause instead of leaving the alert's words to be dismissed before the log sees them.
            "-uiTestTraceIncomeSave"
        ]
        app.launch()

        // #482: the alert that dismissed the receipt edit was never read, because XCTest's default
        // handler got to it first. This reads it: the title, then every static text, so a different
        // alert cannot be mistaken for this one. It prints in the test process, which is the one
        // place whose output the CI log always carries. An alert that never appears costs nothing.
        addUIInterruptionMonitor(withDescription: "Income alert") { alert in
            let texts = alert.staticTexts.allElementsBoundByIndex.map { $0.label }
            print("INCOME-ALERT title='\(alert.label)' texts=\(texts)")
            if alert.buttons["OK"].exists {
                alert.buttons["OK"].tap()
                return true
            }
            return false
        }

        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings tab not reachable. \(app.debugDescription)")
        settings.tap()

        // The Money section sits below the fold, so the row only enters the tree once rendered.
        var income = app.buttons["Income"].firstMatch
        var swipes = 0
        while !(income.exists && income.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        if !income.exists {
            income = app.staticTexts["Income"].firstMatch
        }
        XCTAssertTrue(income.waitForExistence(timeout: 15), "The Income row was not reached in Settings. \(app.debugDescription)")
        income.tap()
        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 15), "The income screen did not open. \(app.debugDescription)")
        return app
    }

    /// Opens the add menu in the income screen's toolbar. SwiftUI labels the "plus" symbol "Add".
    @MainActor
    private func openAddMenu(_ app: XCUIApplication) {
        let add = app.navigationBars["Income"].buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15), "The add menu was not found. \(app.debugDescription)")
        add.tap()
    }

    /// Replaces a field's text exactly. An empty text field reports its placeholder as its value,
    /// so the delete count is only ever a no-op on an empty field.
    @MainActor
    private func replaceText(_ field: XCUIElement, with value: String, in app: XCUIApplication) {
        let current = (field.value as? String) ?? ""
        if current.isEmpty {
            field.tapAndTypeText(value, in: app)
        } else {
            field.tapAndTypeText(
                String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 1) + value,
                in: app
            )
        }
    }

    @MainActor
    func testTappingASourceRowOpensItsEditorAndKeepsTheAmountChange() throws {
        let app = launchIncomeScreen()

        openAddMenu(app)
        app.buttons["Add income source"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New income source"].waitForExistence(timeout: 15), "The source form did not open. \(app.debugDescription)")

        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        name.tapAndTypeText("Edit Path Salary", in: app)

        let amount = app.textFields["Expected amount"].firstMatch
        amount.tapAndTypeText("4950", in: app)

        app.navigationBars["New income source"].buttons["Save"].firstMatch.tap()

        let row = app.staticTexts["Edit Path Salary"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The source was not saved. \(app.debugDescription)")

        // The path this test exists for: tapping the row, with no swipe.
        row.tap()
        XCTAssertTrue(
            app.navigationBars["Edit income source"].waitForExistence(timeout: 15),
            "Tapping the source row did not open its editor. \(app.debugDescription)"
        )

        let editAmount = app.textFields["Expected amount"].firstMatch
        XCTAssertTrue(editAmount.waitForExistence(timeout: 10), "The editor did not load the source's amount. \(app.debugDescription)")
        replaceText(editAmount, with: "5500", in: app)
        app.navigationBars["Edit income source"].buttons["Save"].firstMatch.tap()

        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 15), "Saving the source edit did not return to the income screen. \(app.debugDescription)")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The source row disappeared after the edit. \(app.debugDescription)")

        row.tap()
        XCTAssertTrue(app.navigationBars["Edit income source"].waitForExistence(timeout: 15), "The edited source did not reopen. \(app.debugDescription)")
        let reopened = app.textFields["Expected amount"].firstMatch
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        XCTAssertEqual(
            reopened.value as? String,
            "5500",
            "The source amount edit was not saved. \(app.debugDescription)"
        )
        app.navigationBars["Edit income source"].buttons["Cancel"].firstMatch.tap()
    }

    @MainActor
    func testTappingAReceivedRowOpensItsEditorAndKeepsTheAmountChange() throws {
        let app = launchIncomeScreen()

        openAddMenu(app)
        app.buttons["Record income received"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Income received"].waitForExistence(timeout: 15), "The receipt form did not open. \(app.debugDescription)")

        let amount = app.textFields["Amount received"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 15))
        amount.tapAndTypeText("20", in: app)
        app.navigationBars["Income received"].buttons["Save"].firstMatch.tap()

        // A receipt recorded on its own reads "Not expected"; that is the row to tap.
        let row = app.staticTexts["Not expected"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The receipt was not saved. \(app.debugDescription)")

        row.tap()
        XCTAssertTrue(
            app.navigationBars["Edit income received"].waitForExistence(timeout: 15),
            "Tapping the received row did not open its editor. \(app.debugDescription)"
        )

        let editAmount = app.textFields["Amount received"].firstMatch
        XCTAssertTrue(editAmount.waitForExistence(timeout: 10), "The editor did not load the receipt's amount. \(app.debugDescription)")
        replaceText(editAmount, with: "25", in: app)
        // #482: what the element itself holds going into Save. The app's own trace cannot be read
        // here - it prints in the app's process, and the walkthrough's markers reach a CI log only
        // because the workflow copies their file out of the container. This line is printed by the
        // test, so it lands in the log: if it says 25 and the record still reads 20 afterwards, the
        // keystrokes reached the element and never reached the app's state.
        print("INCOME-SAVE element-before-save='\(editAmount.value as? String ?? "nil")'")
        app.navigationBars["Edit income received"].buttons["Save"].firstMatch.tap()

        XCTAssertTrue(app.navigationBars["Income"].waitForExistence(timeout: 15), "Saving the receipt edit did not return to the income screen. \(app.debugDescription)")

        // #482: the app can refuse this save with its own error alert and keep the old amount, and
        // XCTest's interruption handling dismisses that alert as an obstacle, so the run reports only
        // that the value did not change. Name the app's own words here, before the next tap dismisses
        // them. The wait is only as long as the alert took to appear on the run that failed (about
        // three seconds after the list came back), and it costs that on a passing run.
        let saveErrorAlert = app.alerts["Income"].firstMatch
        if saveErrorAlert.waitForExistence(timeout: 5) {
            let alertWords = ([saveErrorAlert.label] + saveErrorAlert.staticTexts.allElementsBoundByIndex.map(\.label))
                .joined(separator: " | ")
            XCTFail("The app raised its own error alert while saving the edited receipt: \(alertWords)")
        }

        let reopenedRow = app.staticTexts["Not expected"].firstMatch
        XCTAssertTrue(reopenedRow.waitForExistence(timeout: 15), "The received row disappeared after the edit. \(app.debugDescription)")
        reopenedRow.tap()
        XCTAssertTrue(app.navigationBars["Edit income received"].waitForExistence(timeout: 15), "The edited receipt did not reopen. \(app.debugDescription)")
        let reopened = app.textFields["Amount received"].firstMatch
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        print("INCOME-SAVE element-after-reopen='\(reopened.value as? String ?? "nil")'")
        XCTAssertEqual(
            reopened.value as? String,
            "25",
            "The receipt amount edit was not saved. \(app.debugDescription)"
        )
        app.navigationBars["Edit income received"].buttons["Cancel"].firstMatch.tap()
    }
}
