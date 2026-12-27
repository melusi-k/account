import XCTest

/// #449: turning automatic backup on from the offer's passphrase step has to leave the person on the setup
/// screen, looking at the line that says backup is on.
///
/// Nothing checks that today. The walk that proves the offer works reads the durable facts back after a
/// relaunch, which is the right thing for the preference and the Keychain, but it says nothing about what
/// the screen did: on 25 December it recorded the setup sheet closing and the Commitments screen appearing
/// instead, with the status line never shown. The source has no path that closes the sheet when backup is
/// turned on, so this asserts the screen the source says should be there.
///
/// It has a class of its own for the same reason the durable walk does: on this form the last row submits
/// setup, so a test that runs after one which finished setup would launch into a completed setup and
/// depend on its neighbour.
final class OnboardingBackupStatusLineUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTurningBackupOnFromThePassphraseStepShowsTheStatusLine() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "NO", "-automaticBackupEnabled", "NO"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))

        let enableButton = app.buttons["OnboardingBackupEnableButton"]
        scrollToElement(enableButton, in: app)
        XCTAssertTrue(
            enableButton.waitForExistence(timeout: 15),
            "The affirmative opt-in is missing. \(app.debugDescription)"
        )
        enableButton.tap()

        let passphrase = app.secureTextFields["OnboardingBackupPassphraseField"]
        scrollToElement(passphrase, in: app)
        XCTAssertTrue(
            passphrase.waitForExistence(timeout: 15),
            "Accepting the offer did not ask for a passphrase. \(app.debugDescription)"
        )
        passphrase.tap()
        passphrase.typeText("correct horse battery")
        let confirmField = app.secureTextFields["OnboardingBackupConfirmField"]
        XCTAssertTrue(
            confirmField.waitForExistence(timeout: 10),
            "The confirmation field is missing. \(app.debugDescription)"
        )
        confirmField.tap()
        confirmField.typeText("correct horse battery")

        // The button in the form, not the one on the keyboard: #449 recorded the sheet closing from this
        // one too, and this is the path a person takes when the button is not under the keyboard.
        let confirmButton = app.buttons["OnboardingBackupConfirmButton"]
        scrollToElement(confirmButton, in: app)
        XCTAssertTrue(
            confirmButton.waitForExistence(timeout: 15),
            "The passphrase step has no confirmation button. \(app.debugDescription)"
        )
        confirmButton.tap()

        // What a person sees, in the order they see it: still in setup, and told the outcome.
        XCTAssertTrue(
            app.staticTexts["Welcome"].waitForExistence(timeout: 10),
            "The setup screen closed when automatic backup was turned on. \(app.debugDescription)"
        )
        XCTAssertTrue(
            app.staticTexts["Automatic backup is on."].waitForExistence(timeout: 10),
            "The status line never appeared after automatic backup was turned on. \(app.debugDescription)"
        )
    }

    /// The form the setup screen is drawn in.
    @MainActor
    private func formContainer(in app: XCUIApplication) -> XCUIElement {
        let collection = app.collectionViews.firstMatch
        return collection.exists ? collection : app.tables.firstMatch
    }

    /// Scroll the setup form by dragging inside it, starting on the rows near the top. A swipe aimed at the
    /// app element lands on whatever row sits under its centre, and on this form that has been the submit
    /// row, which finishes setup.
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
