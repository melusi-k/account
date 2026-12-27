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
        // A tap on a field that is sliding into place, or that still sits under the keyboard, leaves nothing
        // focused and typing throws "Neither element nor any descendant has keyboard focus" instead of
        // telling us anything about the screen (run 52143453015). Bring it into view, tap, and only type
        // once the keyboard is up.
        scrollToElement(confirmField, in: app)
        confirmField.tap()
        if !app.keyboards.element.waitForExistence(timeout: 3) {
            confirmField.tap()
            XCTAssertTrue(
                app.keyboards.element.waitForExistence(timeout: 3),
                "The confirmation field never took focus. \(app.debugDescription)"
            )
        }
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

        // #449 is about the screen: turning backup on must leave the person in setup, where the status
        // line lives. If the sheet closes here, the line was never reachable and no assertion about its
        // text can pass.
        XCTAssertTrue(
            app.staticTexts["Welcome"].waitForExistence(timeout: 10),
            "The setup screen closed when automatic backup was turned on. \(app.debugDescription)"
        )

        // The line itself cannot be read on this launch: this test starts the app with
        // -automaticBackupEnabled NO, and a launch argument sits in the argument domain, which wins over
        // the value the app writes. So the same screen would say "Backup stays off" with a passphrase
        // saved behind it. Relaunching without the argument reads what a person would actually see.
        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchArguments = []
        relaunched.launch()
        XCTAssertTrue(
            relaunched.staticTexts["Welcome"].waitForExistence(timeout: 15),
            "The relaunch did not come back to the setup screen, so the status line could not be read. \(relaunched.debugDescription)"
        )
        XCTAssertTrue(
            relaunched.staticTexts["Automatic backup is on."].waitForExistence(timeout: 10),
            "The status line does not say automatic backup is on, with the preference written and the passphrase saved. \(relaunched.debugDescription)"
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
