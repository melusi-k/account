import XCTest

/// #432: the onboarding backup offer asks for a passphrase before it turns automatic backup on.
///
/// This walk has a class of its own, with nothing else in it. It used to sit beside the declining
/// walk in `FirstLaunchJourneyUITests`, and that test finishes setup by tapping "Save and start"
/// before this one starts: this walk then launched into a completed setup and its result depended on
/// which test ran first. A test whose result depends on its neighbour is a test that lies about green.
///
/// The offer also sits below the fold on a form whose last row submits it, so the scroll here is a
/// deliberate drag inside the form that starts on the rows at the top - never `swipeUp()` on the app
/// element, which presses "Save and start" and finishes setup without the offer being answered.
final class FirstLaunchBackupPassphraseUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEnablingTheOnboardingBackupOfferAsksForAPassphraseFirst() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "NO", "-automaticBackupEnabled", "NO"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))

        // No swipe anywhere in this test: on a form that ends in a submit button a scroll gesture is
        // not a read, and `swipeUp()` on the app element has pressed "Save and start" and finished
        // setup without the offer being answered.
        let enableButton = app.buttons["OnboardingBackupEnableButton"]
        scrollToElement(enableButton, in: app)
        XCTAssertTrue(enableButton.waitForExistence(timeout: 15), "The affirmative opt-in is missing. \(app.debugDescription)")
        XCTAssertTrue(enableButton.isHittable, "The affirmative opt-in is not tappable. \(app.debugDescription)")
        enableButton.tap()

        // Accepting the offer asks for the passphrase before anything is turned on.
        let passphrase = app.secureTextFields["OnboardingBackupPassphraseField"]
        scrollToElement(passphrase, in: app)
        XCTAssertTrue(passphrase.waitForExistence(timeout: 15), "Accepting the offer did not ask for a passphrase. \(app.debugDescription)")
        let confirmField = app.secureTextFields["OnboardingBackupConfirmField"]
        XCTAssertTrue(confirmField.exists, "The confirmation field is missing. \(app.debugDescription)")
        let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'cannot be recovered'")).firstMatch
        scrollToElement(warning, in: app)
        XCTAssertTrue(
            warning.exists,
            "The lost-passphrase warning is missing next to the field. \(app.debugDescription)"
        )

        // An empty passphrase turns nothing on and says why.
        let confirmButton = app.buttons["OnboardingBackupConfirmButton"]
        scrollToElement(confirmButton, in: app)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 15), "The passphrase step has no confirmation button. \(app.debugDescription)")
        confirmButton.tap()
        let refusal = app.staticTexts["The two passphrases must match and neither can be empty."]
        XCTAssertTrue(
            refusal.waitForExistence(timeout: 15),
            "An empty passphrase did not say why. \(app.debugDescription)"
        )
        XCTAssertFalse(app.staticTexts["Automatic backup is on."].exists, "Backup claimed to be on with no passphrase. \(app.debugDescription)")

        // A matching passphrase turns it on, and only then does the status line claim it.
        let passphraseAgain = app.secureTextFields["OnboardingBackupPassphraseField"]
        scrollToElement(passphraseAgain, in: app)
        XCTAssertTrue(passphraseAgain.waitForExistence(timeout: 15), "The passphrase field has no identifier. \(app.debugDescription)")
        passphraseAgain.tap()
        passphraseAgain.typeText("correct horse battery")
        XCTAssertTrue(confirmField.waitForExistence(timeout: 15), "The confirmation field has no identifier. \(app.debugDescription)")
        confirmField.tap()
        confirmField.typeText("correct horse battery")
        // What the two fields actually hold, before anything is tapped. A secure field reports its
        // value masked, so the length is what can be checked: a field that never received the text
        // reports the placeholder or nothing, and the two faults - a typing fault and an enable
        // fault - look identical from the status line alone.
        let expectedLength = "correct horse battery".count
        for (field, name) in [(passphraseAgain, "passphrase"), (confirmField, "confirmation")] {
            let value = field.value as? String ?? ""
            XCTAssertEqual(
                value.count, expectedLength,
                "The \(name) field holds \(value.count) characters, not \(expectedLength), so what was typed did not land in it. \(app.debugDescription)"
            )
        }
        // #447: the refusal belongs to the text that was submitted, so it has to be gone once the fields
        // hold different text. It used to stay on screen while the person typed the matching passphrase,
        // telling someone who was correcting the mistake that they were still wrong.
        XCTAssertFalse(
            refusal.exists,
            "The refusal is still on screen after both fields were corrected. \(app.debugDescription)"
        )
        // The action that turns backup on sits on the keyboard itself, so the walk taps a control whose
        // position cannot move with the form. The button in the form stays for people who tap it; this
        // is a second way to do the same thing.
        XCTAssertTrue(app.staticTexts["Welcome"].exists, "The setup screen was left before the offer was answered. \(app.debugDescription)")
        let keyboardConfirm = app.buttons["OnboardingKeyboardConfirmBackup"]
        XCTAssertTrue(keyboardConfirm.waitForExistence(timeout: 15), "The keyboard has no action that turns backup on. \(app.debugDescription)")
        keyboardConfirm.tap()

        // What a person cares about outlives the screen. The status line is a label on a sheet that
        // closes as soon as the offer is answered, so the walk reads the durable facts back after a
        // relaunch instead: the completion was recorded, and automatic backup is on. Those are the
        // preference and the Keychain entry the daily run actually uses.
        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchArguments = []
        relaunched.launch()
        XCTAssertFalse(
            relaunched.buttons["Save and start"].waitForExistence(timeout: 10),
            "First launch setup came back after the offer was answered, so the completion was never recorded. \(relaunched.debugDescription)"
        )
        relaunched.tabBars.buttons["Settings"].tap()
        let backupSettings = relaunched.buttons["Backup and restore"]
        // The row is below the fold and the settings list realizes rows lazily, so it is reached the
        // same way the offer is: by dragging inside the list, never by swiping the app element.
        scrollToElement(backupSettings, in: relaunched)
        XCTAssertTrue(backupSettings.waitForExistence(timeout: 15), "Settings has no Backup and restore row. \(relaunched.debugDescription)")
        backupSettings.tap()
        let automaticBackup = relaunched.switches["Automatic backup"]
        XCTAssertTrue(automaticBackup.waitForExistence(timeout: 15), "The backup screen has no automatic backup switch. \(relaunched.debugDescription)")
        XCTAssertEqual(
            automaticBackup.value as? String, "1",
            "Automatic backup is not on after the offer was answered, so the preference was never written. \(relaunched.debugDescription)"
        )
    }

    /// The form the setup screen is drawn in.
    @MainActor
    private func formContainer(in app: XCUIApplication) -> XCUIElement {
        let collection = app.collectionViews.firstMatch
        return collection.exists ? collection : app.tables.firstMatch
    }

    /// Scroll the setup form by dragging inside it. The drag starts on the rows near the top of the
    /// form - text, pickers and footers, none of them buttons - because a swipe aimed at the app
    /// element lands on whatever row sits under its centre, and on this form that has been the
    /// submit row.
    @MainActor
    private func dragFormUp(_ app: XCUIApplication) {
        let form = formContainer(in: app)
        guard form.exists else { return }
        let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.35))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Bring `element` on screen by dragging the form, and say whether it got there.
    @MainActor
    @discardableResult
    private func scrollToElement(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 12) -> Bool {
        for _ in 0..<attempts {
            if element.exists && element.isHittable { return true }
            dragFormUp(app)
        }
        return element.exists && element.isHittable
    }
}
