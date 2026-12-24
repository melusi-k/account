import XCTest

/// Diagnostics for the typing family (#197), run by hand on a branch and read in the log.
///
/// The question it answers is narrow and decides everything else: when a typed amount arrives
/// short, were the characters lost, or did the assertion read the field before the binding had
/// committed them? A lost character is an app defect that a person would feel. A late read is a
/// test defect and no reason to change the form.
///
/// So it types one character at a time and reads the value twice - immediately, and again after a
/// pause - and it also types a whole run at once and reads the same way. Nothing here asserts on
/// the typing; the assertion is only that the form can be reached. The observations are the
/// `DIAG` lines in the log.
final class TypingLossDiagnosticsTests: XCTestCase {
    @MainActor
    func testTypingArrivesInTheCommitmentForm() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "typing-diag-\(UUID().uuidString)"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90), "The first-launch screen never appeared.")
        let saveAndStart = app.buttons["Save and start"]
        XCTAssertTrue(scrollToFind(saveAndStart, in: app), "The Save and start button was never reached.")
        saveAndStart.tap()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 30))
        let addCommitment = app.buttons["AddCommitmentToolbar"]
        XCTAssertTrue(scrollToFind(addCommitment, in: app), "The Add commitment button was never reached.")
        addCommitment.tap()

        let nameField = app.textFields["Name, required"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 20), "The commitment form has no Name field.")
        tapAndFocus(nameField, app: app, label: "name")

        // 1. One character at a time, read immediately and again after a pause.
        for character in "Rent" {
            nameField.typeText(String(character))
            let immediate = value(of: nameField)
            pause(0.4)
            let settled = value(of: nameField)
            print("DIAG name slow char=\(character) immediate=\(immediate) settled=\(settled) keyboard=\(app.keyboards.firstMatch.exists)")
        }

        // 2. The whole word at once, read the same two ways.
        nameField.typeText("Rent")
        let fastImmediate = value(of: nameField)
        pause(1.0)
        print("DIAG name fast immediate=\(fastImmediate) settled=\(value(of: nameField))")

        // 3. The amount field, reached the way the journey reaches it.
        let amountField = app.textFields["Amount"].firstMatch
        XCTAssertTrue(scrollToFind(amountField, in: app), "The Amount field was never reached.")
        tapAndFocus(amountField, app: app, label: "amount")
        for character in "5000" {
            amountField.typeText(String(character))
            let immediate = value(of: amountField)
            pause(0.4)
            let settled = value(of: amountField)
            print("DIAG amount slow char=\(character) immediate=\(immediate) settled=\(settled) keyboard=\(app.keyboards.firstMatch.exists) amountSection=\(app.staticTexts["Amount (optional)"].exists)")
        }

        // 4. A whole run at once, five times over, so a loss shows a rate rather than a one-off.
        for attempt in 1...5 {
            let before = value(of: amountField)
            amountField.typeText("1234")
            let immediate = value(of: amountField)
            pause(1.0)
            let settled = value(of: amountField)
            print("DIAG amount fast attempt=\(attempt) before=\(before) immediate=\(immediate) settled=\(settled) keyboard=\(app.keyboards.firstMatch.exists)")
        }
        print("DIAG amount final=\(value(of: amountField))")
        print("DIAG fields=\(app.textFields.count) amountPlaceholder=\(amountField.placeholderValue ?? "<nil>")")
    }

    @MainActor
    private func value(of element: XCUIElement) -> String {
        (element.value as? String) ?? "<nil>"
    }

    @MainActor
    private func pause(_ seconds: TimeInterval) {
        // A diagnostic pause, not a retry: the point is to read the same field at two moments.
        Thread.sleep(forTimeInterval: seconds)
    }

    @MainActor
    private func tapAndFocus(_ element: XCUIElement, app: XCUIApplication, label: String) {
        element.tap()
        let focused = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        print("DIAG focus field=\(label) keyboard=\(focused)")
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
