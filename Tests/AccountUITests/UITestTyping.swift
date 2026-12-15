import XCTest

extension XCUIElement {
    /// Taps the element and waits for it to take keyboard focus before typing.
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
        typeText(text)
    }
}
