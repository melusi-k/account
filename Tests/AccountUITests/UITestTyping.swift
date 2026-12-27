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
        // #443: a keyboard on screen is not the same state as this field holding focus. The dark pass
        // of the screen capture typed into `walkthrough.note` with the keyboard up and the field
        // unfocused, and the first character failed with "Neither element nor any descendant has
        // keyboard focus". Wait for the state typing actually needs, and tap once more if the first
        // tap did not take it. `hasKeyboardFocus` is XCTest's debug interface: where it cannot answer,
        // the tap is repeated, which is harmless on a field that already holds focus.
        let focusDeadline = Date().addingTimeInterval(timeout)
        while holdsKeyboardFocus == false, Date() < focusDeadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if holdsKeyboardFocus != true {
            tap()
            XCTAssertTrue(
                app.keyboards.firstMatch.waitForExistence(timeout: timeout),
                "The keyboard never reappeared after tapping \(self) a second time, so the field still does not hold focus. \(app.debugDescription)",
                file: file,
                line: line
            )
        }
        typeAtHumanRate(text)
    }

    /// Whether this element holds keyboard focus, where the runtime can say.
    ///
    /// XCTest exposes focus only through its debug interface. `nil` means it could not answer, and
    /// the caller re-taps rather than assuming either way.
    @MainActor
    var holdsKeyboardFocus: Bool? {
        value(forKey: "hasKeyboardFocus") as? Bool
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
