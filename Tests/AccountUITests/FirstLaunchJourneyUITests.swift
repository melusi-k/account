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

        let enableButton = app.buttons["Turn on automatic backup"]
        scrollUntilHittable(enableButton, in: app)
        XCTAssertTrue(enableButton.waitForExistence(timeout: 15), "The affirmative opt-in is missing. \(app.debugDescription)")
        enableButton.tap()

        // Accepting the offer asks for the passphrase before anything is turned on.
        let passphrase = app.secureTextFields["Passphrase"]
        scrollUntilHittable(passphrase, in: app)
        XCTAssertTrue(passphrase.waitForExistence(timeout: 15), "Accepting the offer did not ask for a passphrase. \(app.debugDescription)")
        XCTAssertTrue(app.secureTextFields["Repeat passphrase"].exists, "The confirmation field is missing. \(app.debugDescription)")
        let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'cannot be recovered'")).firstMatch
        scrollUntilHittable(warning, in: app)
        XCTAssertTrue(
            warning.exists,
            "The lost-passphrase warning is missing next to the field. \(app.debugDescription)"
        )

        // An empty passphrase turns nothing on and says why.
        let confirmButton = app.buttons["Turn on backup"]
        scrollUntilHittable(confirmButton, in: app)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 15), "The passphrase step has no confirmation button. \(app.debugDescription)")
        confirmButton.tap()
        let refusal = app.staticTexts["The two passphrases must match and neither can be empty."]
        scrollUntilHittable(refusal, in: app)
        XCTAssertTrue(
            refusal.waitForExistence(timeout: 15),
            "An empty passphrase did not say why. \(app.debugDescription)"
        )
        XCTAssertFalse(app.staticTexts["Automatic backup is on."].exists, "Backup claimed to be on with no passphrase. \(app.debugDescription)")

        // A matching passphrase turns it on, and only then does the status line claim it.
        let passphraseAgain = app.secureTextFields["Passphrase"]
        scrollUntilHittable(passphraseAgain, in: app)
        passphraseAgain.tap()
        passphraseAgain.typeText("correct horse battery")
        let confirmField = app.secureTextFields["Repeat passphrase"]
        confirmField.tap()
        confirmField.typeText("correct horse battery")
        // Dismiss the keyboard, then wait until the offer's button is really tappable before touching it:
        // with the keyboard up the form scrolls under the finger, and a tap aimed at an off-screen button
        // lands on whatever is at those coordinates - "Save and start", which leaves the setup screen.
        if app.keyboards.buttons["return"].exists {
            app.keyboards.buttons["return"].tap()
        }
        // Let the form finish moving after the keyboard goes away. A tap issued mid-animation lands on
        // whatever row has slid under the finger, which is "Save and start" - the reason this test
        // failed three times before it was allowed to settle.
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.staticTexts["Welcome"].exists, "The setup screen was left before the offer was answered. \(app.debugDescription)")
        // Scroll to the end of the form and let it stop moving. Tapping a button that is still sliding,
        // or that sits beside another button, hits the neighbour - Cancel here, or "Save and start".
        for _ in 0..<6 {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.3)
        }
        let finalButton = app.buttons["Turn on backup"]
        XCTAssertTrue(finalButton.waitForExistence(timeout: 10), "The offer's confirmation button is gone. \(app.debugDescription)")
        XCTAssertTrue(finalButton.isHittable, "The offer's confirmation button is not tappable at the end of the form. \(app.debugDescription)")
        finalButton.tap()
        XCTAssertTrue(
            app.staticTexts["Welcome"].exists,
            "Answering the offer left the setup screen, so the tap did not reach the offer's button. \(app.debugDescription)"
        )
        let statusLine = app.staticTexts["Automatic backup is on."]
        scrollUntilHittable(statusLine, in: app)
        XCTAssertTrue(
            statusLine.waitForExistence(timeout: 15),
            "A matching passphrase did not turn backup on. \(app.debugDescription)"
        )
    }
}
