import XCTest

/// The Settings path to automatic backup, which had no coverage at all: the switch asks for a
/// passphrase, the passphrase goes to the Keychain, and the preference is written only if that save
/// succeeded. It is also the only way to find out whether this simulator can hold a passphrase, which
/// is the question behind the onboarding offer's durable failure (#432).
final class BackupSettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTurningAutomaticBackupOnInSettingsKeepsItOnAcrossALaunch() throws {
        let app = XCUIApplication()
        // No backup preference in the launch arguments on purpose: the argument domain wins over the
        // value the app writes, so a switch that reads off would prove nothing about the save.
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "YES"]
        app.launch()

        let automaticBackup = try openBackupSettings(in: app)
        if automaticBackup.value as? String == "1" {
            // Start from off, so it is the passphrase sheet that turns it on.
            tapSwitch(automaticBackup)
            XCTAssertEqual(
                automaticBackup.value as? String, "0",
                "Turning automatic backup off in Settings did not take. \(app.debugDescription)"
            )
        }

        tapSwitch(automaticBackup)
        let passphrase = app.secureTextFields["Passphrase"]
        XCTAssertTrue(
            passphrase.waitForExistence(timeout: 15),
            "Turning the switch on did not ask for a passphrase. \(app.debugDescription)"
        )
        passphrase.tap()
        passphrase.typeText("correct horse battery")
        let confirmField = app.secureTextFields["Repeat passphrase"]
        confirmField.tap()
        confirmField.typeText("correct horse battery")
        // What the two fields actually hold. A secure field reports its value masked, so the length is
        // what can be checked. It matters here because the sheet answers every failure with the same
        // "the two passphrases must match" line (ArchiveSettingsViews.swift:119 catches whatever the
        // enable call throws), so without this a field that never took the text and a Keychain that
        // refused the save look identical.
        let expectedLength = "correct horse battery".count
        for (field, name) in [(passphrase, "passphrase"), (confirmField, "confirmation")] {
            let value = field.value as? String ?? ""
            XCTAssertEqual(
                value.count, expectedLength,
                "The \(name) field holds \(value.count) characters, not \(expectedLength), so what was typed did not land in it. \(app.debugDescription)"
            )
        }

        let turnOn = app.buttons["Turn on automatic backup"]
        scrollToElement(turnOn, in: app)
        XCTAssertTrue(
            turnOn.waitForExistence(timeout: 15),
            "The passphrase sheet has no button that turns automatic backup on. \(app.debugDescription)"
        )
        turnOn.tap()

        XCTAssertFalse(
            app.staticTexts["The two passphrases must match and neither can be empty."].exists,
            "Both fields held the same \(expectedLength) characters and the sheet still refused, so the save itself failed. \(app.debugDescription)"
        )
        XCTAssertEqual(
            automaticBackup.value as? String, "1",
            "Automatic backup did not stay on after the passphrase was accepted. \(app.debugDescription)"
        )

        // The daily run depends on this surviving a launch, so read it back after one.
        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchArguments = ["-hasCompletedFirstLaunchSetup", "YES"]
        relaunched.launch()
        let automaticBackupAgain = try openBackupSettings(in: relaunched)
        XCTAssertEqual(
            automaticBackupAgain.value as? String, "1",
            "Automatic backup was not on after a relaunch, so the preference or the Keychain entry did not persist. \(relaunched.debugDescription)"
        )
    }

    /// Toggle a Form switch by tapping the control itself. The element the label matches is the whole
    /// row, and a tap at its centre lands on the label, which does not move the switch.
    @MainActor
    private func tapSwitch(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    /// Open Settings > Backup and restore and hand back the automatic backup switch.
    @MainActor
    private func openBackupSettings(in app: XCUIApplication) throws -> XCUIElement {
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(
            settingsTab.waitForExistence(timeout: 30),
            "The app opened without a Settings tab. \(app.debugDescription)"
        )
        settingsTab.tap()
        let row = app.buttons["Backup and restore"]
        scrollToElement(row, in: app)
        XCTAssertTrue(
            row.waitForExistence(timeout: 15),
            "Settings has no Backup and restore row. \(app.debugDescription)"
        )
        row.tap()
        let automaticBackup = app.switches["Automatic backup"]
        XCTAssertTrue(
            automaticBackup.waitForExistence(timeout: 15),
            "The backup screen has no automatic backup switch. \(app.debugDescription)"
        )
        return automaticBackup
    }

    /// The scrolling surface in front of the test: the sheet when one is up, otherwise the screen's list.
    @MainActor
    private func formContainer(in app: XCUIApplication) -> XCUIElement {
        let sheet = app.sheets.firstMatch
        if sheet.exists { return sheet }
        let collection = app.collectionViews.firstMatch
        return collection.exists ? collection : app.tables.firstMatch
    }

    /// Scroll by dragging inside the surface. A swipe on the app element lands on whatever row sits
    /// under its centre, which is how earlier walks kept pressing controls they never aimed at.
    @MainActor
    private func dragFormUp(_ app: XCUIApplication) {
        let form = formContainer(in: app)
        guard form.exists else { return }
        let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.35))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Bring `element` on screen by dragging, and say whether it got there.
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
