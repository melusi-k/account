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
    private var started = Date()

    @MainActor
    func testTypingArrivesInTheCommitmentForm() throws {
        continueAfterFailure = true
        started = Date()
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "typing-diag-\(UUID().uuidString)",
            "-diagTypingTrace", "1"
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
            let typed = type(String(character), into: nameField)
            let first = timedValue(of: nameField)
            pause(0.4)
            let second = timedValue(of: nameField)
            print("DIAG t=\(stamp()) name slow char=\(character) typeTook=\(typed) immediate=\(first.value) readTook=\(first.took) settled=\(second.value) settledReadTook=\(second.took) keyboard=\(app.keyboards.firstMatch.exists)")
        }

        // 2. The whole word at once, read the same two ways.
        let nameFastTook = type("Rent", into: nameField)
        let nameFastFirst = timedValue(of: nameField)
        pause(1.0)
        print("DIAG t=\(stamp()) name fast typeTook=\(nameFastTook) immediate=\(nameFastFirst.value) settled=\(value(of: nameField))")

        // 3. The amount field, reached the way the journey reaches it.
        let amountField = app.textFields["Amount"].firstMatch
        XCTAssertTrue(scrollToFind(amountField, in: app), "The Amount field was never reached.")
        tapAndFocus(amountField, app: app, label: "amount")
        print("DIAG t=\(stamp()) before amount typing \(counters(app))")
        for character in "5000" {
            let typed = type(String(character), into: amountField)
            let first = timedValue(of: amountField)
            pause(0.4)
            let second = timedValue(of: amountField)
            print("DIAG t=\(stamp()) amount slow char=\(character) typeTook=\(typed) immediate=\(first.value) readTook=\(first.took) settled=\(second.value) settledReadTook=\(second.took) keyboard=\(app.keyboards.firstMatch.exists) amountSection=\(app.staticTexts["Amount (optional)"].exists)")
        }

        // 4. A whole run at once, five times over, so a loss shows a rate rather than a one-off.
        for attempt in 1...5 {
            let before = value(of: amountField)
            let typed = type("1234", into: amountField)
            let first = timedValue(of: amountField)
            pause(1.0)
            let second = timedValue(of: amountField)
            print("DIAG t=\(stamp()) amount fast attempt=\(attempt) before=\(before) typeTook=\(typed) immediate=\(first.value) settled=\(second.value) keyboard=\(app.keyboards.firstMatch.exists)")
        }
        print("DIAG t=\(stamp()) amount final=\(value(of: amountField)) after typing \(counters(app))")

        // 5. The same two characters, once the instant the keyboard is there and once after it has
        //    settled. If the loss belongs to a keyboard that is still appearing, the first burst of
        //    each round loses characters and the second does not. The change counter says whether
        //    the app saw the characters at all or saw them and then lost them.
        for round in 1...4 {
            let before = value(of: amountField)
            amountField.tap()
            let keyboardReady = app.keyboards.firstMatch.waitForExistence(timeout: 10)
            let typed = type("55", into: amountField)
            let immediate = timedValue(of: amountField)
            print("DIAG t=\(stamp()) round=\(round) immediate-burst keyboardReady=\(keyboardReady) before=\(before) typeTook=\(typed) value=\(immediate.value) counters=\(counters(app))")
            pause(1.5)
            let settledBefore = value(of: amountField)
            let typedSettled = type("66", into: amountField)
            print("DIAG t=\(stamp()) round=\(round) settled-burst before=\(settledBefore) typeTook=\(typedSettled) value=\(value(of: amountField)) counters=\(counters(app))")
        }
        print("DIAG fields=\(app.textFields.count) amountPlaceholder=\(amountField.placeholderValue ?? "<nil>")")
    }

    /// Types and reports how long the delivery took. A blocked main thread shows up here as
    /// seconds spent handing over a handful of characters, which is what #197 measured.
    @MainActor
    private func type(_ text: String, into element: XCUIElement) -> String {
        let began = Date()
        element.typeText(text)
        return String(format: "%.2f", Date().timeIntervalSince(began))
    }

    /// Reads the field's value and reports how long the read took, which is also a measure of how
    /// willing the app was to answer at that moment.
    @MainActor
    private func timedValue(of element: XCUIElement) -> (value: String, took: String) {
        let began = Date()
        let text = (element.value as? String) ?? "<nil>"
        return (text, String(format: "%.2f", Date().timeIntervalSince(began)))
    }

    @MainActor
    private func stamp() -> String {
        String(format: "%.2f", Date().timeIntervalSince(started))
    }

    /// Reads the two counters the form draws under -diagTypingTrace: how many times the form's
    /// content was rebuilt, and how many times the Amount field was created.
    @MainActor
    private func counters(_ app: XCUIApplication) -> String {
        let bodies = app.staticTexts["DIAGBodies"].firstMatch
        let appearances = app.staticTexts["DIAGAmountAppearances"].firstMatch
        let changes = app.staticTexts["DIAGAmountChanges"].firstMatch
        let bodiesLabel = bodies.exists ? bodies.label : "<none>"
        let appearancesLabel = appearances.exists ? appearances.label : "<none>"
        let changesLabel = changes.exists ? changes.label : "<none>"
        return "[\(bodiesLabel) / \(appearancesLabel) / \(changesLabel)]"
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
