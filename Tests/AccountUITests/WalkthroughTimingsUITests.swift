import XCTest

/// #197: the timings screen, photographed in both of its states, with what it shows asserted.
///
/// The blank screen the owner saw is the defect this test is written against: the export used to be
/// a sheet built from an optional file, so it could present as an empty panel. Here the screen is
/// reached with nothing recorded and has to say so, then reached again after one answer and has to
/// show every step that answer measures. Both images are kept, and the run is red if either state is
/// not what it claims.
final class WalkthroughTimingsUITests: XCTestCase {
    /// #470: every step the instrumentation names, in the order the screen lists them. The screen
    /// shows all of them whether or not this run recorded one, so a step that is missing is a screen
    /// that lost a row rather than a run that did not reach that step.
    private let steps = [
        "answer-total",
        "answer-write",
        "answer-reread",
        "answer-pending",
        "snapshot-publish-first",
        "snapshot-publish",
        "live-activity-sync",
        "reload-entries"
    ]

    @MainActor
    func testCaptureWalkthroughTimings() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "walkthrough-timings-\(UUID().uuidString)",
            // #225: the timings file lives in the app container, not in the named store, so a test
            // that runs earlier in the suite can leave lines in it. The empty state this test asserts
            // is therefore produced at launch rather than inherited.
            "-uiTestClearWalkthroughTimings"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90), "The first-launch screen never appeared.")
        let saveAndStart = app.buttons["Save and start"]
        XCTAssertTrue(scrollToFind(saveAndStart, in: app), "The Save and start button was never reached.")
        saveAndStart.tap()

        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["No commitments yet"].waitForExistence(timeout: 30), "The capture did not start in an empty fixture store.")

        addOnceOffCommitment(named: "Rent", amount: "5000", in: app)

        // Logging on, from the screen the owner was told to use.
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab never appeared.")
        settingsTab.tap()

        // The empty state first, while logging has never been on: that is the state the owner was
        // left in when the old export opened a blank panel, so it is photographed before anything
        // can write a line.
        openTimingsScreen(in: app)
        // #225: another test in the suite can leave recorded lines in the shared container (the
        // journey test runs with the signposts on), so the empty state is produced here rather than
        // assumed from test order.
        // Nothing to clear here: the launch hook above starts the file empty, which is the state this
        // screen is being photographed in.
        let empty = app.staticTexts["Nothing has been recorded yet."].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 30), "The timings screen said nothing about being empty. \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["No timings"].firstMatch.exists, "The empty timings screen has no heading saying it is empty.")
        XCTAssertFalse(app.buttons["walkthroughTimings.export"].firstMatch.isEnabled, "The empty timings screen offered an export with nothing to export.")
        let emptyShot = XCTAttachment(screenshot: app.screenshot())
        emptyShot.name = "walkthrough-timings-empty"
        emptyShot.lifetime = .keepAlways
        add(emptyShot)

        // Logging on, from the screen the owner was told to use.
        app.navigationBars["Walkthrough timings"].buttons.firstMatch.tap()
        let loggingToggle = app.switches["Log walkthrough timings"].firstMatch
        XCTAssertTrue(scrollToFind(loggingToggle, in: app), "The Log walkthrough timings toggle was never reached.")
        if (loggingToggle.value as? String) != "1" {
            // A Toggle in a List does not always flip from a tap on its middle: the row takes it.
            // The switch itself sits at the trailing edge, so aim there, then fall back to a tap.
            loggingToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
        if (loggingToggle.value as? String) != "1" {
            loggingToggle.tap()
        }
        XCTAssertEqual(loggingToggle.value as? String, "1", "The logging toggle did not turn on.")

        // One answer, which is what the file has to record.
        app.tabBars.buttons["Account"].tap()
        openTheWalkthrough(in: app)
        let kept = app.buttons["Kept"].firstMatch
        XCTAssertTrue(scrollToFind(kept, in: app), "The walkthrough offered no Kept answer. \(app.debugDescription)")
        kept.tap()

        // Back to the same screen, which now has to show every step.
        openTimingsScreen(in: app)
        for step in steps {
            // #470: the row is looked for by its own identifier, so a step cannot be satisfied by a
            // marker line that happens to contain the same words. A missing step fails here with the
            // tree attached rather than being skipped.
            let row = app.staticTexts["walkthroughTimings.step.\(step)"]
            XCTAssertTrue(
                scrollToFind(row, in: app),
                "The timings screen does not list \(step) among its steps. \(app.debugDescription)"
            )
        }
        // #225: the numbers themselves, so a run's log carries what each step cost and the split
        // between the publish and the live-activity sync does not depend on the journey test
        // reaching its own end.
        for _ in 0..<3 where app.collectionViews.firstMatch.exists {
            app.collectionViews.firstMatch.swipeDown()
        }
        let recorded = app.staticTexts.allElementsBoundByIndex
            .map(\.label)
            .filter { $0.hasSuffix("ms") }
        print("WALKTHROUGH-TIMINGS-BEGIN\n\(recorded.joined(separator: "\n"))\nWALKTHROUGH-TIMINGS-END")

        let populatedShot = XCTAttachment(screenshot: app.screenshot())
        populatedShot.name = "walkthrough-timings-populated"
        populatedShot.lifetime = .keepAlways
        add(populatedShot)
    }

    /// The walkthrough is reached from the Account screen's own button: "Begin accounting" on a
    /// period with nothing answered yet, "Resume accounting" once it has been started.
    @MainActor
    private func openTheWalkthrough(in app: XCUIApplication) {
        let begin = app.buttons["Begin accounting"].firstMatch
        if scrollToFind(begin, in: app) {
            begin.tap()
            return
        }
        let resume = app.buttons["Resume accounting"].firstMatch
        if scrollToFind(resume, in: app) {
            resume.tap()
            return
        }
        XCTFail("The Account screen offered no way into the walkthrough. \(app.debugDescription)")
    }

    @MainActor
    private func openTimingsScreen(in app: XCUIApplication) {
        if app.navigationBars["Walkthrough timings"].exists { return }
        let settingsTab = app.tabBars.buttons["Settings"]
        if settingsTab.exists { settingsTab.tap() }
        let row = app.buttons["Walkthrough timings"].firstMatch
        XCTAssertTrue(scrollToFind(row, in: app), "The Walkthrough timings row was never reached in Settings.")
        row.tap()
        XCTAssertTrue(app.navigationBars["Walkthrough timings"].waitForExistence(timeout: 30), "The walkthrough timings screen never opened.")
    }

    @MainActor
    private func addOnceOffCommitment(named name: String, amount: String, in app: XCUIApplication) {
        let addCommitment = app.buttons["AddCommitmentToolbar"]
        XCTAssertTrue(scrollToFind(addCommitment, in: app), "The Add commitment button was never reached.")
        addCommitment.tap()

        let nameField = app.textFields["Name, required"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 20), "The commitment form has no Name field.")
        nameField.tapAndTypeText(name, in: app)

        let categoryPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 20), "The commitment form has no category picker.")
        categoryPicker.tap()
        let household = app.buttons["Household"].firstMatch
        XCTAssertTrue(household.waitForExistence(timeout: 20), "The category menu offered no Household option.")
        household.tap()

        let typePicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Type")).firstMatch
        XCTAssertTrue(scrollToFind(typePicker, in: app), "The commitment form has no reachable Type picker.")
        typePicker.tap()
        let onceOff = app.buttons["Once-off"].firstMatch
        XCTAssertTrue(onceOff.waitForExistence(timeout: 20), "The Type menu offered no Once-off option.")
        onceOff.tap()

        let amountField = app.textFields["Amount"]
        for _ in 0..<8 where !amountField.isHittable { app.swipeUp() }
        XCTAssertTrue(amountField.isHittable, "The commitment form has no reachable Amount field. \(app.debugDescription)")
        amountField.tapAndTypeText(amount, in: app)

        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(scrollToFind(save, in: app), "The commitment form Save button was not reachable.")
        save.tap()
        // #285 draws the due line above the list, so the row this save adds can start below the
        // fold, and a SwiftUI List keeps an off-screen row out of the accessibility tree: an
        // existence check straight after the save finds nothing while the row is there the whole
        // time. The timings run of 27 December failed here with "no Rent row appeared" after the
        // form had saved. Scroll to it first, as the monthly review capture does. The assertion
        // below is unchanged.
        let savedRow = app.staticTexts[name].firstMatch
        for _ in 0..<8 where !(savedRow.exists && savedRow.isHittable) { app.swipeUp() }
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 30), "The commitment was not saved: no \(name) row appeared.")
    }

    /// Scrolls until the element exists and can be tapped, and fails loudly if it never does.
    @MainActor
    /// Finds a row anywhere in the list, searching from the top down.
    ///
    /// The steps are looked for in the order they are named, and the first of them, `answer-total`,
    /// is the last line of the file, so the list is already at its end by the time the others are
    /// looked for. Swiping only downwards from there cannot reach a row above the window, and the
    /// file grows with every publish, so one screenful of it is not the same as the whole of it.
    /// This starts at the top and then sweeps to the end before failing.
    private func scrollToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 15) -> Bool {
        let list = app.collectionViews.firstMatch
        for _ in 0..<limit {
            if element.exists && element.isHittable { return true }
            if list.exists { list.swipeDown() } else { app.swipeDown() }
        }
        for _ in 0..<limit {
            if element.exists && element.isHittable { return true }
            if list.exists { list.swipeUp() } else { app.swipeUp() }
        }
        return element.exists && element.isHittable
    }
}
