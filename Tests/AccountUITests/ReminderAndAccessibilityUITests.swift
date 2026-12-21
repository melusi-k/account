import XCTest

/// Stage 3 evidence strengthening (AC-001-003, AC-043-045). The permission states iOS
/// controls are driven by the Debug-only `-uiTestNotificationPermission` launch
/// argument (a fixed-answer scheduler), so no real system prompt is involved. Passing
/// assertions here are owner-accepted automated evidence (3 December 2026), never
/// device-verified: the real iOS prompt, VoiceOver itself, Increase Contrast and
/// Reduce Motion are not exercised.
final class ReminderAndAccessibilityUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Launches fresh (setup forced to show), with a fixed notification permission.
    @MainActor
    private func launchFresh(
        permission: String,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-uiTestNotificationPermission", permission
        ] + extraArguments
        app.launch()
        return app
    }

    /// Swipes up until the element is rendered and tappable. `exists` is not visibility: a Form
    /// cell below the fold, or one behind a dismissing sheet, exists in the tree but cannot be
    /// tapped, so readiness is `isHittable`.
    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        var swipes = 0
        while !element.isHittable && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    /// Waits for a presented sheet to finish dismissing. A tap issued while a sheet is still
    /// dismissing is swallowed: the sheet eats it and nothing happens, which reads afterwards as an
    /// element that never appeared. The sheet count is used rather than a label, so a rename cannot
    /// hide the transition.
    @MainActor
    private func waitForTransitionsToSettle(_ app: XCUIApplication, timeout: TimeInterval = 10) {
        let deadline = Date().addingTimeInterval(timeout)
        while app.sheets.count > 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    /// The walkthrough timings the app recorded, read from the screen that hands them out.
    ///
    /// #225: this runs only on the note failure path, after the reading that already failed. It
    /// retries nothing and types nothing. It opens Settings, reads the lines the app wrote while the
    /// answer was taken, and hands them back for the failure message, because a failure that names
    /// only the symptom is how this one was read wrong the first time: the field is not rebuilt, the
    /// characters that arrive during a stall on the main thread are what goes missing.
    @MainActor
    private func recordedWalkthroughTimings(in app: XCUIApplication) -> String {
        // The walkthrough hides the tab bar, so Settings cannot be reached from it: leave the
        // walkthrough first, then open the screen that holds the lines.
        let settingsTab = app.tabBars.buttons["Settings"]
        var backs = 0
        while !settingsTab.isHittable && backs < 4 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.exists else { break }
            back.tap()
            backs += 1
        }
        guard settingsTab.waitForExistence(timeout: 5) else {
            return "  The Settings tab was not reachable, so no timings could be read."
        }
        settingsTab.tap()
        let row = app.buttons["Walkthrough timings"].firstMatch
        var swipes = 0
        while !row.isHittable && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        guard row.isHittable else {
            return "  The Walkthrough timings row was not reachable in Settings."
        }
        row.tap()
        guard app.navigationBars["Walkthrough timings"].waitForExistence(timeout: 10) else {
            return "  The Walkthrough timings screen did not open."
        }
        let lines = app.staticTexts.allElementsBoundByIndex
            .map(\.label)
            .filter { $0.contains("ms") || $0.contains("logging-enabled") || $0.contains("logging-disabled") || $0.contains("restore") }
        guard !lines.isEmpty else {
            return "  Nothing was recorded. The flag is passed at launch, so a run that reaches here with no lines did not have it on."
        }
        return lines.suffix(30).map { "  \($0)" }.joined(separator: "\n")
    }

    /// Names the control in a failure message. The app hierarchy alone says what is on screen but
    /// not which control was being asserted on, so a failure read only as "the control exists but
    /// cannot be tapped" and cost three runs (48605945156).
    @MainActor
    private func describe(_ element: XCUIElement) -> String {
        let name = element.identifier.isEmpty ? element.label : element.identifier
        return "\(element.elementType) '\(name)' at \(element.frame)"
    }

    /// Readiness for a tap that follows a transition: scroll the control into view, then require it
    /// to be tappable before tapping it. `exists` is not readiness, and neither is one `isHittable`
    /// read taken while the list is still moving.
    @MainActor
    private func tapWhenReady(
        _ element: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int = 8,
        timeout: TimeInterval = 10
    ) {
        scrollUntilHittable(element, in: app, maxSwipes: maxSwipes)
        XCTAssertTrue(
            element.waitForExistence(timeout: timeout),
            "The control \(describe(element)) is not in the tree. \(app.debugDescription)"
        )
        XCTAssertTrue(
            element.isHittable,
            "The control \(describe(element)) exists but cannot be tapped. \(app.debugDescription)"
        )
        element.tap()
    }

    /// Opens a labelled picker row and taps the menu option it should offer. A tap on a picker row
    /// can be swallowed while the keyboard is dismissing on a slow runner, which is the same class
    /// of failure the Settings tab tap above compensates for: if the menu did not open, the row is
    /// still hittable because nothing covers it, so it is tapped once more. The assertion that the
    /// option exists, and the tap that selects it, are unchanged.
    @MainActor
    private func chooseMenuOption(
        _ option: String,
        afterOpening picker: XCUIElement,
        in app: XCUIApplication
    ) {
        tapWhenReady(picker, in: app)
        let choice = app.buttons[option].firstMatch
        if !choice.waitForExistence(timeout: 10), picker.isHittable {
            picker.tap()
        }
        XCTAssertTrue(
            choice.waitForExistence(timeout: 20),
            "The menu did not offer \(option). \(app.debugDescription)"
        )
        choice.tap()
    }

    @MainActor
    private func finishSetup(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))
        let save = app.buttons["Save and start"]
        // The AC-004 backup offer section made the setup form much taller. At the
        // largest accessibility text size (AC-044) the content is several thousand
        // points high and a swipe's effective distance varies with layout speed on a
        // slow runner, so a bound calibrated to the old form can stall short of the
        // save row and the cell never enters the accessibility tree (run 48254429321
        // evidence). The loop exits as soon as the button is hittable, so the larger bound
        // costs nothing at default text sizes.
        scrollUntilHittable(save, in: app, maxSwipes: 24)
        XCTAssertTrue(save.waitForExistence(timeout: 15), "Save and start not reached after scrolling. \(app.debugDescription)")
        tapWhenReady(save, in: app, maxSwipes: 24, timeout: 15)
        // The tab bar appears behind the dismissing setup screen, so waiting for it is not waiting for
        // the transition to be over. Neither is the sheet count: at the largest accessibility text
        // size the setup screen stayed presented after this tap while the Commitments tab bar existed
        // behind it and no Sheet was reported, so both checks passed and the add journey then failed
        // on a toolbar button that could not be tapped (run 48605945156 evidence). What has to go away
        // is the setup screen itself.
        waitForTransitionsToSettle(app)
        let setupScreen = app.navigationBars["Welcome"]
        let setupDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: setupScreen
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [setupDismissed], timeout: 15),
            .completed,
            "The setup screen \(describe(setupScreen)) is still presented after Save and start, so nothing behind it can be tapped. \(app.debugDescription)"
        )
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        // A tab tap can be swallowed while the setup sheet is still dismissing on a slow
        // runner, so tap again once if the Settings screen has not appeared.
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        waitForTransitionsToSettle(app)
        tapWhenReady(tab, in: app)
        if !app.navigationBars["Settings"].waitForExistence(timeout: 8) {
            tab.tap()
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func addCommitment(named name: String, in app: XCUIApplication) {
        // The toolbar button and the empty-state button share the "Add commitment" label, so the
        // query names the toolbar one by its identifier rather than taking whichever matched first.
        let add = app.buttons["AddCommitmentToolbar"]
        waitForTransitionsToSettle(app)
        tapWhenReady(add, in: app, timeout: 15)
        let nameField = app.textFields["Name, required"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 15))
        nameField.tapAndTypeText(name, in: app)

        let category = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        chooseMenuOption("Household", afterOpening: category, in: app)

        let type = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Type")).firstMatch
        chooseMenuOption("Once-off", afterOpening: type, in: app)

        // The only tap in this file with no readiness check. A Save issued while the Type menu is
        // still dismissing is swallowed, the same class the tab tap and the setup save already
        // guard against, so it takes the same shape: scroll it into view, require it to be
        // tappable, then tap it.
        tapWhenReady(app.buttons["Save"].firstMatch, in: app, timeout: 15)
    }

    // MARK: AC-001 / AC-002 / AC-003

    /// AC-001: finish onboarding without confirming the reminder explanation. Setup
    /// completes with no permission request, and Settings still offers the explicit
    /// turn-on action rather than a granted state.
    @MainActor
    func testOnboardingWithoutConfirmingRemindersLeavesTheExplicitActionOffered() throws {
        let app = launchFresh(permission: "notDetermined")
        finishSetup(app)
        openSettings(app)

        let turnOn = app.buttons["Turn on reminders"]
        scrollUntilHittable(turnOn, in: app)
        XCTAssertTrue(turnOn.exists)
        XCTAssertFalse(app.staticTexts["Reminders are on."].exists)
    }

    /// AC-001: choose a reminder time during onboarding and see it saved. The picker
    /// starts at the 18:00 starting position; the test drives it to 19:30, finishes
    /// setup, and Settings shows the chosen time, proving the choice was stored
    /// rather than imposed.
    @MainActor
    func testChoosingAReminderTimeDuringOnboardingIsSavedAndShown() throws {
        let app = launchFresh(permission: "notDetermined")
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))

        // The interactive control is the value chip ("6:00 PM") or the DatePicker
        // element itself, not the row's label text: tapping the label does not
        // expand the picker (run 48021721407 evidence). The chip's element type
        // varies by iOS version, so match the time pattern, not a type or the
        // picker label. On this screen only the reminder row renders an H:MM value.
        let timePattern = "^\\d{1,2}:\\d{2}( [AP]M)?$"
        func reminderTimeControl() -> XCUIElement {
            let chipButton = app.buttons
                .matching(NSPredicate(format: "label MATCHES %@", timePattern))
                .firstMatch
            if chipButton.exists { return chipButton }
            if app.datePickers.firstMatch.exists { return app.datePickers.firstMatch }
            return app.descendants(matching: .any)
                .matching(NSPredicate(format: "label MATCHES %@", timePattern))
                .firstMatch
        }

        // The wheels may already be expanded; only tap when they are not. Tap once:
        // a blind re-tap can collapse a picker that expanded slowly.
        let hourWheel = app.pickerWheels.element(boundBy: 0)
        var tappedControl = "already expanded"
        if !hourWheel.waitForExistence(timeout: 2) {
            var control = reminderTimeControl()
            var swipes = 0
            while !control.exists && swipes < 8 {
                app.swipeUp()
                swipes += 1
                control = reminderTimeControl()
            }
            XCTAssertTrue(control.exists, "The reminder-time value chip or date picker was not found in onboarding.\n\(app.debugDescription)")
            tappedControl = control.label
            control.tap()
        }
        XCTAssertTrue(
            hourWheel.waitForExistence(timeout: 10),
            "The reminder-time wheels did not open after tapping \(tappedControl).\n\(app.debugDescription)"
        )

        // Drive one hour and thirty minutes forward from the 18:00 starting
        // position. adjust(toPickerWheelValue:) takes one of the wheel's SELECTABLE
        // values (bare numbers: "7", "30"), while wheel.value reads the DISPLAY
        // string ("7 o’clock", "0 minutes") — run 48027611206 evidence. Derive both
        // from the live display: the display target keeps the width and suffix, and
        // the adjust target is that target's bare leading number.
        func advancedDisplay(_ current: String, by step: Int) -> String? {
            let digits = current.prefix(while: { $0.isNumber })
            guard let value = Int(digits) else { return nil }
            return String(format: "%0\(digits.count)d", value + step) + current.dropFirst(digits.count)
        }
        func bareNumber(_ display: String) -> String? {
            let digits = display.prefix(while: { $0.isNumber })
            guard let value = Int(digits) else { return nil }
            return String(value)
        }

        let hourStart = hourWheel.value as? String ?? ""
        guard let hourDisplay = advancedDisplay(hourStart, by: 1),
              let hourTarget = bareNumber(hourDisplay) else {
            XCTFail("Unrecognised hour wheel value: \(hourStart)\n\(app.debugDescription)")
            return
        }
        hourWheel.adjust(toPickerWheelValue: hourTarget)

        let minuteWheel = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(minuteWheel.waitForExistence(timeout: 5))
        let minuteStart = minuteWheel.value as? String ?? ""
        guard let minuteDisplay = advancedDisplay(minuteStart, by: 30),
              let minuteTarget = bareNumber(minuteDisplay) else {
            XCTFail("Unrecognised minute wheel value: \(minuteStart)\n\(app.debugDescription)")
            return
        }
        minuteWheel.adjust(toPickerWheelValue: minuteTarget)

        // The wheels must actually have moved to the expected displays. A silent
        // no-op adjust fails here, loudly, instead of surfacing later as a wrong time.
        XCTAssertEqual(hourWheel.value as? String, hourDisplay, "The hour wheel did not move to \(hourDisplay) (value: \(String(describing: hourWheel.value)))")
        XCTAssertEqual(minuteWheel.value as? String, minuteDisplay, "The minute wheel did not move to \(minuteDisplay) (value: \(String(describing: minuteWheel.value)))")

        // A 12-hour locale exposes a third AM/PM wheel. The 18:00 start is PM and
        // one hour forward stays PM; pin it so "7:30 AM" can never pass as 19:30.
        // The period wheel is never adjusted, only read.
        if app.pickerWheels.count > 2 {
            let period = app.pickerWheels.element(boundBy: 2).value as? String ?? ""
            XCTAssertTrue(period.contains("PM"), "The period wheel should stay PM, got \(period)")
        }

        // Close the picker before saving: while it is expanded it covers Save and
        // start, which then exists but is not hittable (run 48032391586 evidence): readiness is
        // isHittable, never exists.
        // Close with the same chip that opened it, the commit-and-toggle gesture;
        // only if the wheels survive that, fall back to an outside tap on the
        // navigation bar. Verify the close, then record the chip's label so a later
        // failure can say what time onboarding actually ended with.
        reminderTimeControl().tap()
        if hourWheel.waitForExistence(timeout: 2) {
            app.navigationBars["Welcome"].tap()
        }
        XCTAssertTrue(
            hourWheel.waitForNonExistence(timeout: 10),
            "The reminder-time picker did not close before saving.\n\(app.debugDescription)"
        )
        let onboardingChipTime = reminderTimeControl().label

        finishSetup(app)
        openSettings(app)

        // The chosen time is 19:30: rendered "19:30" in 24-hour locales and
        // "7:30 PM" in 12-hour ones (the word boundary keeps "17:30" from matching).
        // Read the Settings DatePicker row itself first: the time may be exposed in
        // its label OR its value, and a label-only query can miss it.
        let reminderPicker = app.datePickers.firstMatch
        scrollUntilHittable(reminderPicker, in: app)
        let rowLabel = reminderPicker.exists ? reminderPicker.label : "(no datePicker row)"
        let rowValue = reminderPicker.exists ? String(describing: reminderPicker.value ?? "") : ""
        let rowText = "\(rowLabel) \(rowValue)"

        func showsChosenTime(_ text: String) -> Bool {
            text.contains("19:30")
                || text.range(of: #"\b7:30"#, options: .regularExpression) != nil
        }

        let savedTime = app.descendants(matching: .any)
            .matching(NSPredicate(
                format: "label CONTAINS %@ OR label MATCHES %@ OR value CONTAINS %@ OR value MATCHES %@",
                "19:30", ".*\\b7:30.*", "19:30", ".*\\b7:30.*"
            ))
            .firstMatch
        XCTAssertTrue(
            showsChosenTime(rowText) || savedTime.exists,
            "Settings does not show the 19:30 reminder time chosen during setup. Onboarding chip after close: \(onboardingChipTime). Settings reminder row: \(rowText).\n\(app.debugDescription)"
        )
    }

    /// AC-002: affirmatively confirm the reminder explanation during onboarding.
    @MainActor
    func testConfirmingTheReminderExplanationDuringOnboardingTurnsRemindersOn() throws {
        let app = launchFresh(permission: "grantOnRequest")
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))
        let turnOn = app.buttons["Turn on reminders"]
        scrollUntilHittable(turnOn, in: app)
        XCTAssertTrue(turnOn.waitForExistence(timeout: 10))
        turnOn.tap()
        XCTAssertTrue(app.staticTexts["Reminders are on."].waitForExistence(timeout: 10))
        finishSetup(app)
    }

    /// AC-003: with notifications denied, Settings explains it, offers the way to
    /// fix it, and the rest of the app stays usable.
    @MainActor
    func testDeniedNotificationPermissionShowsTheSettingsExplanationAndKeepsTheAppUsable() throws {
        let app = launchFresh(permission: "denied")
        finishSetup(app)
        openSettings(app)

        let openSettingsButton = app.buttons["Open iOS Settings"]
        scrollUntilHittable(openSettingsButton, in: app)
        XCTAssertTrue(openSettingsButton.exists)
        XCTAssertTrue(
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "Reminders are unavailable")
            ).firstMatch.exists
        )

        // Not blocked: the other tabs still work.
        app.tabBars.buttons["Commitments"].tap()
        XCTAssertTrue(app.buttons["Add commitment"].firstMatch.waitForExistence(timeout: 10))
    }

    // MARK: AC-043 (journeys beyond add)

    /// AC-043: edit journey with labelled controls: open a commitment, edit its name,
    /// save, and see the new name.
    @MainActor
    func testEditCommitmentJourneyRenamesTheCommitment() throws {
        let app = launchFresh(permission: "notDetermined")
        finishSetup(app)
        addCommitment(named: "Water", in: app)

        // #284: a first-week install also shows the setup checklist above the list, so the row can
        // start below the fold. Scroll to it the same way the other journeys do.
        let row = app.staticTexts["Water"]
        scrollUntilHittable(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()

        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()

        let nameField = app.textFields["Name, required"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        nameField.tapAndTypeText(" bill", in: app)
        // On a slow runner the field value can lag the typed text, so wait for it.
        let typed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Water bill"),
            object: nameField
        )
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 10), .completed, "Name field shows \(String(describing: nameField.value))")
        app.buttons["Save"].firstMatch.tap()

        // The edit sheet closes on a successful save. If an alert (duplicate, blocked
        // period or save error) is up instead, report which one it is.
        let alert = app.alerts.firstMatch
        XCTAssertFalse(alert.waitForExistence(timeout: 3), "Unexpected alert after saving the edit: \(alert.debugDescription)")
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 20), "The edit sheet did not close after Save")

        let renamed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Water bill"))
            .firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 20), "The renamed commitment is not shown")
    }

    /// AC-043: the monthly account and history journeys are drivable end to end
    /// using labelled controls only. Every step is located by its accessibility
    /// label, the same path VoiceOver traverses, and each control used is asserted
    /// hittable. Real VoiceOver audio, announcements and focus return are not
    /// exercised; those stay deferred to the device pass.
    ///
    /// The simulator's store persists across UI tests, so commitments added by
    /// earlier tests in the suite are eligible for this period too. The walkthrough
    /// is driven for however many entries exist (run 48049444024 evidence: the
    /// header reads "Commitment 1 of N", never "Commitment 1 of 1").
    @MainActor
    func testTheMonthlyAccountAndHistoryJourneyUsesLabelledControlsOnly() throws {
        // #225: the walkthrough's own signposts are on for this journey, so a note failure can say
        // which step cost the seconds the field lost instead of leaving it to be guessed at. The
        // flag is a UserDefaults value read by the app, so nothing in the app changes for it.
        let app = launchFresh(
            permission: "notDetermined",
            extraArguments: ["-walkthroughSignpostsEnabled", "YES"]
        )
        finishSetup(app)
        addCommitment(named: "Labelled journey commitment", in: app)

        // Account tab: the current period offers accounting, reached by its label.
        app.tabBars.buttons["Account"].tap()
        let begin = app.buttons["Begin accounting"]
        XCTAssertTrue(begin.waitForExistence(timeout: 15), "No Begin accounting on the Account tab.\n\(app.debugDescription)")
        XCTAssertTrue(begin.isHittable)
        begin.tap()

        // The walkthrough opens on its first entry; how many entries exist depends
        // on commitments left by earlier tests. If it does not open, name what is
        // on screen instead.
        let header = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "Commitment [0-9]+ of [0-9]+"))
            .firstMatch
        XCTAssertTrue(
            header.waitForExistence(timeout: 15),
            "The walkthrough did not open after Begin accounting. Static texts on screen: \(app.staticTexts.allElementsBoundByIndex.prefix(15).map(\.label))\n\(app.debugDescription)"
        )
        XCTAssertTrue(header.isHittable)

        // Answer every entry Kept and advance with the bottom bar's Next/Review
        // button (scoped to the scroll view so the toolbar Review is never picked
        // up early). The note is typed on the first entry; its keyboard must be
        // dismissed before the advance button is hittable.
        var answered = 0
        while app.buttons["Kept"].firstMatch.waitForExistence(timeout: 3), answered < 25 {
            let kept = app.buttons["Kept"].firstMatch
            if answered == 0 {
                XCTAssertTrue(kept.isHittable)
            }
            kept.tap()
            if answered == 0 {
                let note = app.textFields["walkthrough.note"]
                XCTAssertTrue(note.waitForExistence(timeout: 5), "No note field after answering.\n\(app.debugDescription)")
                // The note field is disabled until the answer has been recorded, and answering
                // reloads the entries. Typing before that lands goes nowhere: the characters are
                // dropped and the note is silently empty, which then shows up much later as "the
                // saved note is missing from the review". Wait for the field to accept input, and
                // read it back, so a lost keystroke fails here where it happened.
                expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: note)
                waitForExpectations(timeout: 5)
                let typedNote = "Paid from the joint account"
                note.tapAndTypeText(typedNote, in: app)
                let landedNote = note.value as? String
                if landedNote != typedNote {
                    // The assertion is the same one: the field has to hold everything that was
                    // typed. What changes is the failure. #225 lost characters here twice and both
                    // times the message named only the symptom, so the app's own timings for the
                    // answer that preceded it are read and carried in the failure.
                    let timings = recordedWalkthroughTimings(in: app)
                    XCTFail(
                        "The note text never reached the field: typed \"\(typedNote)\", the field holds \"\(landedNote ?? "nil")\", so anything after this would be testing a partial note.\nRecorded walkthrough timings:\n\(timings)\n\(app.debugDescription)"
                    )
                }
                // Dismiss the keyboard so the advance button stays hittable; the
                // note itself is saved by the advance button's action either way.
                if app.keyboards.buttons["return"].waitForExistence(timeout: 2) {
                    app.keyboards.buttons["return"].tap()
                }
            }
            let next = app.scrollViews.buttons["Next"].firstMatch
            let advance = next.exists ? next : app.scrollViews.buttons["Review"].firstMatch
            XCTAssertTrue(
                advance.waitForExistence(timeout: 5),
                "No Next/Review button on entry \(answered + 1).\n\(app.debugDescription)"
            )
            advance.tap()
            answered += 1
        }
        XCTAssertGreaterThan(answered, 0, "The walkthrough showed no entries.\n\(app.debugDescription)")
        XCTAssertLessThan(answered, 25, "The walkthrough did not reach its review page after 24 entries.\n\(app.debugDescription)")

        // Review page: every entry is listed with its answer, and completion is a
        // labelled action.
        let ownEntry = app.staticTexts["Labelled journey commitment"]
        scrollUntilHittable(ownEntry, in: app)
        XCTAssertTrue(ownEntry.waitForExistence(timeout: 10), "Own entry missing from the review.\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Paid from the joint account"].exists, "The saved note is missing from the review.\n\(app.debugDescription)")
        let complete = app.buttons["Complete account"]
        scrollUntilHittable(complete, in: app)
        XCTAssertTrue(complete.waitForExistence(timeout: 10), "No Complete account action on the review.\n\(app.debugDescription)")
        XCTAssertTrue(complete.isHittable)
        complete.tap()

        // Completion opens the completed account: the immutable record, labelled
        // throughout.
        XCTAssertTrue(app.navigationBars["Completed account"].waitForExistence(timeout: 15), "Completion did not open the completed account.\n\(app.debugDescription)")
        let recordedEntry = app.staticTexts["Labelled journey commitment"]
        scrollUntilHittable(recordedEntry, in: app)
        XCTAssertTrue(recordedEntry.waitForExistence(timeout: 10), "Own entry missing from the completed account.\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["Paid from the joint account"].exists, "The note is missing from the completed account.\n\(app.debugDescription)")
        let amendmentHistory = app.buttons["Amendment history"]
        scrollUntilHittable(amendmentHistory, in: app)
        XCTAssertTrue(amendmentHistory.exists)

        // Back through the walkthrough to the Account tab, then into history: the
        // completed account is listed under its period and opens from its labelled
        // row.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let pastAccounts = app.buttons["Past accounts"]
        XCTAssertTrue(pastAccounts.waitForExistence(timeout: 10), "No Past accounts row on the Account tab.\n\(app.debugDescription)")
        pastAccounts.tap()
        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Latest completed")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "No completed account row in history.\n\(app.debugDescription)")
        row.tap()
        XCTAssertTrue(app.navigationBars["Completed account"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Labelled journey commitment"].waitForExistence(timeout: 10))

        // #225: the timings are printed whether or not anything failed above, so a run that passes
        // still says what each step of the answer cost. A failure carries them in its message; this
        // is how a green run answers the same question without a second diagnostic harness.
        print("WALKTHROUGH-TIMINGS-BEGIN\n\(recordedWalkthroughTimings(in: app))\nWALKTHROUGH-TIMINGS-END")
    }

    // MARK: AC-044

    /// AC-044: at the largest accessibility text size, with a long name, the add
    /// journey still completes: every control stays reachable by scrolling and the
    /// long name is listed.
    @MainActor
    func testAddJourneyCompletesAtTheLargestAccessibilityTextSizeWithALongName() throws {
        let app = launchFresh(
            permission: "notDetermined",
            extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        finishSetup(app)
        addCommitment(named: "Quarterly municipal rates and refuse collection instalment", in: app)

        let listed = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Quarterly municipal")
        ).firstMatch
        // This assertion decides the test, and at the largest text size the row can sit below the
        // fold, so the list is scrolled to it before it is looked for. When it is not there the
        // failure says what was on screen.
        scrollUntilHittable(listed, in: app)
        XCTAssertTrue(
            listed.waitForExistence(timeout: 20),
            "The commitment added by the add journey is not listed. \(app.debugDescription)"
        )
    }

    // MARK: AC-045

    /// AC-045 (dark appearance only): the setup, tabs and Settings reminder controls
    /// render and work in dark appearance. Increase Contrast and Reduce Motion are not
    /// exercised here.
    @MainActor
    func testSettingsReminderControlsWorkInDarkAppearance() throws {
        XCUIDevice.shared.appearance = .dark
        addTeardownBlock { XCUIDevice.shared.appearance = .light }

        let app = launchFresh(permission: "notDetermined")
        finishSetup(app)
        openSettings(app)

        let monthEnd = app.switches["Month-end reminder"]
        scrollUntilHittable(monthEnd, in: app)
        XCTAssertTrue(monthEnd.exists)
        XCTAssertEqual(monthEnd.value as? String, "1")
    }
}
