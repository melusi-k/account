import XCTest

/// #158: the actual once-off payment menu and its settled detail in a fresh fixture store.
final class OnceOffQuickPayScreenCaptureTests: XCTestCase {
    @MainActor
    func testCaptureOnceOffQuickPay() {
        continueAfterFailure = false
        let name = "Phone repair"
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-primaryCurrencyCode", "USD",
            "-uiTestStoreName", "once-off-quick-pay-\(UUID().uuidString)"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90))
        tapVisible(app.buttons["Save and start"], in: app)
        XCTAssertTrue(app.staticTexts["No commitments yet"].waitForExistence(timeout: 30), "The fixture store was not empty.")

        tapVisible(app.buttons["AddCommitmentToolbar"], in: app)
        let nameField = app.textFields["Name, required"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 25))
        nameField.tapAndTypeText(name, in: app)
        tapVisible(picker("Category", in: app), in: app)
        let category = app.buttons["Household"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 20))
        category.tap()
        tapVisible(picker("Type", in: app), in: app)
        let onceOff = app.buttons["Once-off"].firstMatch
        XCTAssertTrue(onceOff.waitForExistence(timeout: 20))
        onceOff.tap()

        // The form comes up over a list. Swipe the frontmost UI rather than the first collection.
        let amount = app.textFields["Amount"]
        reveal(amount, in: app)
        amount.tapAndTypeText("240", in: app)
        XCTAssertEqual(amount.value as? String, "240")
        tapVisible(app.navigationBars["Add commitment"].buttons["Save"], in: app)

        // #285 draws the due line above the list, so the row the quick payment lives on can start
        // below the fold; scroll to it instead of asserting it is already on screen.
        let capture = app.buttons["Capture-\(name)"].firstMatch
        for _ in 0..<8 where !capture.isHittable { app.swipeUp() }
        XCTAssertTrue(capture.isHittable, "The due once-off has no quick payment on its list row. \(app.debugDescription)")
        tapVisible(capture, in: app)
        XCTAssertTrue(app.buttons["Paid"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Part paid"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Skipped"].exists, "Once-offs must not show recurring skip.")
        savePhoto(app, named: "once-off-quick-pay-menu")
        app.buttons["Part paid"].firstMatch.tap()

        let partial = app.textFields["PartPaidAmount"]
        XCTAssertTrue(partial.waitForExistence(timeout: 20))
        let original = partial.value as? String ?? ""
        XCTAssertEqual(original, "240")
        partial.tapAndTypeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: original.count) + "60", in: app)
        XCTAssertEqual(partial.value as? String, "60")
        tapVisible(app.navigationBars["Part paid"].buttons["Record"], in: app)

        let row = app.staticTexts[name].firstMatch
        let detailLink = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        if row.waitForExistence(timeout: 20) {
            tapVisible(row, in: app)
        } else {
            tapVisible(detailLink, in: app)
        }
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 25))
        let remainder = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "180 still to pay")).firstMatch
        reveal(remainder, in: app)
        XCTAssertTrue(capture.exists, "The remaining amount cannot be paid from the detail.")
        savePhoto(app, named: "once-off-quick-pay-remainder")
        tapVisible(capture, in: app)
        let paid = app.buttons["Paid"].firstMatch
        XCTAssertTrue(paid.waitForExistence(timeout: 20))
        paid.tap()
        let paidStatus = app.staticTexts["Paid"].firstMatch
        XCTAssertTrue(paidStatus.waitForExistence(timeout: 30), "The detail never showed the once-off as paid.")
        XCTAssertFalse(capture.exists, "A fully settled once-off still offers another payment.")
        reveal(paidStatus, in: app)
        savePhoto(app, named: "once-off-quick-pay-settled")
    }

    @MainActor
    private func picker(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "The expected control or result was not reachable. \(app.debugDescription)", file: file, line: line)
    }

    @MainActor
    private func tapVisible(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, in: app, file: file, line: line)
        element.tap()
    }

    @MainActor
    private func savePhoto(_ app: XCUIApplication, named name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
