import XCTest

/// Stage 2 verification work package: the first critical UI journey. A fresh
/// install shows the first-launch setup, finishing it reaches the main tabs, and
/// the setup does not return on the next launch.
final class FirstLaunchJourneyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Scrolls the current form until the element is rendered and tappable, or gives up after a
    /// bounded number of swipes. Elements below the fold only enter the accessibility tree once
    /// rendered, and a rendered row can still sit under a dismissing sheet, so readiness is
    /// `isHittable` rather than `exists`.
    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 10) {
        var swipes = 0
        while !element.isHittable && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    @MainActor
    func testDecliningTheOnboardingBackupOfferKeepsTheAppUsableAndTheGuidanceInspectable() throws {
        // AC-004: the backup offer appears during onboarding with the deletion guidance,
        // declining it creates no backup and leaves the app fully usable, and the
        // backup/deletion guidance stays inspectable under Settings > Backup and restore.
        let app = XCUIApplication()
        // Force both flags off for this launch only: UI test classes share one installed
        // app (and its defaults), so an earlier journey could have finished setup or
        // enabled automatic backup.
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "NO", "-automaticBackupEnabled", "NO"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))

        // The offer explains what a backup holds and what deleting the app without one
        // means before any choice is offered (Decision 33).
        let laterButton = app.buttons["Set up later in Settings"]
        scrollUntilHittable(laterButton, in: app)
        XCTAssertTrue(
            laterButton.waitForExistence(timeout: 15),
            "The onboarding backup offer was not reached. On-screen buttons: \(app.buttons.allElementsBoundByIndex.map(\.label)). \(app.debugDescription)"
        )
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'automatic backup of your commitments'")).firstMatch.exists,
            "The offer's explanation is missing. \(app.debugDescription)"
        )
        XCTAssertTrue(app.buttons["Turn on automatic backup"].exists, "The affirmative opt-in is missing. \(app.debugDescription)")

        // Decline. No backup is created and the offer collapses to its status line.
        laterButton.tap()
        XCTAssertTrue(
            app.staticTexts["Backup stays off. You can turn it on any time in Settings."].waitForExistence(timeout: 15),
            "Declining did not settle the offer. \(app.debugDescription)"
        )

        // Finishing setup works and the core app is usable after the decline.
        let saveButton = app.buttons["Save and start"]
        scrollUntilHittable(saveButton, in: app)
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15), "Save and start not reachable. \(app.debugDescription)")
        saveButton.tap()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Account"].exists)
        XCTAssertTrue(app.tabBars.buttons["Settings"].exists)

        // The backup/deletion guidance stays inspectable afterwards.
        app.tabBars.buttons["Settings"].tap()
        let backupRow = app.buttons["Backup and restore"]
        scrollUntilHittable(backupRow, in: app)
        XCTAssertTrue(backupRow.waitForExistence(timeout: 15), "Backup and restore row not found in Settings. \(app.debugDescription)")
        backupRow.tap()
        // The guidance is its own row in the Automatic backup section. Scroll until it is
        // realized (cells only enter the accessibility tree once rendered), then assert.
        let guidance = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Deleting the app removes its data'")
        ).firstMatch
        scrollUntilHittable(guidance, in: app)
        XCTAssertTrue(
            guidance.waitForExistence(timeout: 15),
            "The deletion guidance is not on the Backup and restore screen. On-screen labels: \(app.staticTexts.allElementsBoundByIndex.map(\.label)). \(app.debugDescription)"
        )
    }

    @MainActor
    func testFirstLaunchSetupCompletesAndDoesNotReturnOnRelaunch() throws {
        let app = XCUIApplication()
        // UI test classes share one installed app and run alphabetically, so an
        // earlier journey may already have finished setup. Force the completion
        // flag off for this launch only to get a deterministic fresh-install state.
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "NO"]
        app.launch()

        // Fresh install: the setup sheet is up and offers the save action. The
        // form grew with the Stage 3 reminder section and the AC-004 backup offer,
        // so the save action can start below the fold; scroll until it is on screen
        // (its cell only exists in the accessibility tree while rendered).
        let saveButton = app.buttons["Save and start"]
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))
        scrollUntilHittable(saveButton, in: app)
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15))

        saveButton.tap()

        // Setup completes into the main tabs.
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Account"].exists)
        XCTAssertTrue(app.tabBars.buttons["Settings"].exists)

        // Relaunch: the setup does not come back.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Save and start"].waitForExistence(timeout: 3))
    }

    /// #432: the offer used to turn automatic backup on without a passphrase, so the runner refused
    /// every run with "no passphrase" and no backup was ever written while the screen said one was on.
    /// Accepting the offer now asks for a passphrase and a confirmation, says why when they do not
    /// match, and only then does the status line claim backup is on.
    @MainActor
    func testEnablingTheOnboardingBackupOfferAsksForAPassphraseFirst() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "NO", "-automaticBackupEnabled", "NO"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))

        // No swipe anywhere in this test. On a form that ends in a submit button a scroll gesture is
        // not a read: `swipeUp()` here has activated "Save and start" and finished setup without the
        // offer being answered, in every run before this one.
        let enableButton = app.buttons["OnboardingBackupEnableButton"]
        XCTAssertTrue(enableButton.waitForExistence(timeout: 15), "The affirmative opt-in is missing. \(app.debugDescription)")
        XCTAssertTrue(enableButton.isHittable, "The affirmative opt-in is not tappable where the form opens. \(app.debugDescription)")
        enableButton.tap()

        // Accepting the offer asks for the passphrase before anything is turned on.
        let passphrase = app.secureTextFields["OnboardingBackupPassphraseField"]
        XCTAssertTrue(passphrase.waitForExistence(timeout: 15), "Accepting the offer did not ask for a passphrase. \(app.debugDescription)")
        XCTAssertTrue(app.secureTextFields["OnboardingBackupConfirmField"].exists, "The confirmation field is missing. \(app.debugDescription)")
        let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'cannot be recovered'")).firstMatch
        XCTAssertTrue(
            warning.exists,
            "The lost-passphrase warning is missing next to the field. \(app.debugDescription)"
        )

        // An empty passphrase turns nothing on and says why.
        let confirmButton = app.buttons["OnboardingBackupConfirmButton"]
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
        XCTAssertTrue(passphraseAgain.waitForExistence(timeout: 15), "The passphrase field has no identifier. \(app.debugDescription)")
        passphraseAgain.tap()
        passphraseAgain.typeText("correct horse battery")
        let confirmField = app.secureTextFields["OnboardingBackupConfirmField"]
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
        XCTAssertFalse(
            app.staticTexts["The two passphrases must match and neither can be empty."].exists,
            "The passphrase step reports a mismatch before the step was answered. \(app.debugDescription)"
        )
        let keyboardDone = app.buttons["OnboardingKeyboardDone"]
        XCTAssertTrue(keyboardDone.waitForExistence(timeout: 15), "The keyboard has no Done button, so the confirmation button underneath cannot be reached. \(app.debugDescription)")
        keyboardDone.tap()
        XCTAssertTrue(app.staticTexts["Welcome"].exists, "The setup screen was left before the offer was answered. \(app.debugDescription)")
        let confirmPassphraseButton = app.buttons["OnboardingBackupConfirmButton"]
        XCTAssertTrue(confirmPassphraseButton.waitForExistence(timeout: 15), "The passphrase step's confirmation button is missing. \(app.debugDescription)")
        confirmPassphraseButton.tap()
        XCTAssertTrue(
            app.staticTexts["Welcome"].exists,
            "Answering the offer left the setup screen, so the tap did not reach the offer's button. \(app.debugDescription)"
        )
        // The status line is waited for, never scrolled to: existence with a timeout is the read, and
        // a swipe here would be a gesture on a form whose last row submits it.
        let statusLine = app.staticTexts["Automatic backup is on."]
        XCTAssertTrue(
            statusLine.waitForExistence(timeout: 15),
            "A matching passphrase did not turn backup on. \(app.debugDescription)"
        )
    }
}
