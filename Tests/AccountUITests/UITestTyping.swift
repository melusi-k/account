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
            if TypingFocusTrace.isEnabled {
                // #197: printed before the character, so the last line in the log is the state the
                // character was typed in. A throw here cannot be caught (XCTest records the failure
                // rather than throwing), so the evidence has to be in front of it.
                TypingFocusTrace.record(field: self, character: character)
            }
            typeText(String(character))
        }
    }
}

/// #197: a diagnostic-only trace of whether the field still holds keyboard focus as each character
/// goes in.
///
/// Off unless a diagnostic run asks for it, because it costs one extra accessibility query per
/// character typed across the whole suite. Turned on, it prints one line per character:
///
///     TYPING-FOCUS field='Amount' character='2' focused=true
///
/// The value is XCTest's own debug interface, the same one `tapAndTypeText` uses to decide whether to
/// re-tap, and `nil` means it could not answer. The line before a "Neither element nor any descendant
/// has keyboard focus" failure is the state that character was typed in, which is the thing the
/// helper cannot otherwise report: it checks focus once, before the loop.
enum TypingFocusTrace {
    /// `-uiTestTraceTypingFocus` in the test runner's arguments, or `TYPING_FOCUS_TRACE=1` in its
    /// environment. Neither is set by any workflow, so an ordinary run pays nothing.
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestTraceTypingFocus")
            || ProcessInfo.processInfo.environment["TYPING_FOCUS_TRACE"] == "1"
    }

    @MainActor
    static func record(field: XCUIElement, character: Character) {
        let name = field.identifier.isEmpty
            ? (field.placeholderValue ?? field.label)
            : field.identifier
        let focused = field.holdsKeyboardFocus.map(String.init) ?? "unknown"
        print("TYPING-FOCUS field='\(name)' character='\(character)' focused=\(focused)")
    }
}
