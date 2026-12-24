import XCTest

extension XCUIElement {
    /// Taps the element, waits for it to take keyboard focus, and types at a human rate.
    ///
    /// `typeText` synthesises key events into whatever holds keyboard focus. A tap that has
    /// not yet taken focus, because a sheet is still settling or the simulator has not
    /// attached the keyboard, fails with "Neither element nor any descendant has keyboard
    /// focus" instead of typing anything. That is a race in the test rather than in the app,
    /// so it is waited out here on the state the tap was supposed to produce: the keyboard
    /// existing. There is no retry of the tap and no fixed sleep.
    @MainActor
    func tapAndTypeText(
        _ text: String,
        in app: XCUIApplication,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        tap()
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForExistence(timeout: timeout),
            "The keyboard never appeared after tapping \(self), so the field never took keyboard focus. \(app.debugDescription)",
            file: file,
            line: line
        )
        typeAtHumanRate(text)
    }

    /// Types one character per call, which is how fast a person types and how fast the app can
    /// take it.
    ///
    /// A whole string in one `typeText` is synthesised as a single burst, and a burst can outrun
    /// what the simulator's text input commits: on run 51521063894 the four characters of "5000"
    /// went in as one event of about 0.15s and two of them never reached the field, while every
    /// character typed in its own call landed. One character per call is paced by the app's own
    /// idle state - measured at 0.21 to 0.33 seconds per character across six runs - so it needs
    /// no sleep, no retry and no weakening of any assertion. Only the rate of the input changes.
    @MainActor
    func typeAtHumanRate(_ text: String) {
        for character in text {
            typeText(String(character))
        }
    }
}
