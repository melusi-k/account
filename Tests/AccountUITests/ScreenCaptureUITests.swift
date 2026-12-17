import XCTest

/// Screenshots of the app as a person meets it, for the owner to look at without a device.
///
/// This suite is a capture, not a gate: the build-and-test job skips it, and only the screen-capture
/// workflow runs it. Each image is attached under the name of the screen it shows, and a screen that
/// is an empty state says so in its name, so an empty list is never passed off as the feature.
final class ScreenCaptureUITests: XCTestCase {
    override func setUpWithError() throws {
        // A capture keeps going after a missing element: the screens after it are still worth having,
        // and the failure is recorded either way.
        continueAfterFailure = true
    }

    @MainActor
    func testCaptureLightAppearance() throws {
        try capture(dark: false)
    }

    @MainActor
    func testCaptureDarkAppearance() throws {
        try capture(dark: true)
    }

    @MainActor
    private func capture(dark: Bool) throws {
        let app = XCUIApplication()
        var arguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            // A store of this test's own. The two appearance runs used to share the default store,
            // so the dark run's "Rent" was still there when the light run saved its own: the app
            // raised its duplicate-name warning, XCTest's default handler cancelled it, the sheet
            // stayed open, and the "Rent" the test then waited on was the text in the form rather
            // than a row in the list. It could never become hittable, which is the failure the
            // capture has been reporting at line 91.
            "-uiTestStoreName", "capture-\(dark ? "dark" : "light")-\(UUID().uuidString)"
        ]
        if dark { arguments += ["-AppleInterfaceStyle", "Dark"] }
        app.launchArguments = arguments
        app.launch()

        let suffix = dark ? "dark" : "light"

        // First launch, as it actually opens.
        if app.staticTexts["Welcome"].waitForExistence(timeout: 30) {
            shot(app, "01-first-launch-\(suffix)")
            let saveButton = app.buttons["Save and start"]
            var scrolls = 0
            while !saveButton.isHittable && scrolls < 12 {
                app.swipeUp()
                scrolls += 1
            }
            saveButton.tap()
        }

        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 30))
        // The store is this capture's own only while the app honours `-uiTestStoreName`. If it stops,
        // both appearance runs silently share the default store again and the screenshots start
        // showing each other's records. This is the check that catches that: an empty list here
        // means the named store was used.
        XCTAssertTrue(
            app.staticTexts["No commitments yet"].waitForExistence(timeout: 30),
            "The commitments list was not empty, so -uiTestStoreName was not honoured and this capture is sharing the default store. \(app.debugDescription)"
        )
        shot(app, "02-commitments-empty-state-\(suffix)")

        // One commitment, recorded through the form exactly as a person would.
        let addButton = app.buttons["Add commitment"].firstMatch
        if addButton.waitForExistence(timeout: 15) {
            addButton.tap()
            let nameField = app.textFields["Name, required"]
            if nameField.waitForExistence(timeout: 20) {
                nameField.tapAndTypeText("Rent", in: app)
                let categoryPicker = app.buttons.matching(
                    NSPredicate(format: "label BEGINSWITH %@", "Category")
                ).firstMatch
                if categoryPicker.waitForExistence(timeout: 10) {
                    categoryPicker.tap()
                    let household = app.buttons["Household"].firstMatch
                    if household.waitForExistence(timeout: 10) { household.tap() }
                }
                let typePicker = app.buttons.matching(
                    NSPredicate(format: "label BEGINSWITH %@", "Type")
                ).firstMatch
                if typePicker.waitForExistence(timeout: 10) {
                    typePicker.tap()
                    let onceOff = app.buttons["Once-off"].firstMatch
                    if onceOff.waitForExistence(timeout: 10) { onceOff.tap() }
                }
                shot(app, "03-add-commitment-form-\(suffix)")
                app.buttons["Save"].firstMatch.tap()
            }
        }

        XCTAssertTrue(app.staticTexts["Rent"].waitForExistence(timeout: 30), "the recorded commitment is not in the list")
        shot(app, "04-commitments-one-recorded-\(suffix)")

        // Saving the sheet leaves the keyboard on screen for a moment, and a row underneath it
        // is not hittable until it goes. Wait for the row to be hittable rather than tapping into
        // a state that is still settling. This is the state the tap needs, not a fixed pause.
        let rentRow = app.staticTexts["Rent"].firstMatch
        let rowIsHittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: rentRow)
        XCTAssertEqual(
            XCTWaiter().wait(for: [rowIsHittable], timeout: 20),
            .completed,
            "The recorded commitment row never became hittable, so tapping it would have failed. \(app.debugDescription)"
        )
        rentRow.tap()
        if app.navigationBars.firstMatch.waitForExistence(timeout: 20) {
            shot(app, "05-commitment-detail-\(suffix)")
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists { back.tap() }
        }

        let accountTab = app.tabBars.buttons["Account"]
        if accountTab.waitForExistence(timeout: 15) {
            accountTab.tap()
            shot(app, "06-account-empty-state-\(suffix)")

            // The walkthrough is the screen this app exists for, and the capture used to stop one
            // tap short of it: no screenshot of the page where a commitment is answered and the
            // note typed existed at all. Begin accounting, then photograph that page and the note
            // being typed into it.
            let begin = app.buttons["Begin accounting"].firstMatch
            if begin.waitForExistence(timeout: 15) {
                begin.tap()
                let kept = app.buttons["Kept"].firstMatch
                if kept.waitForExistence(timeout: 30) {
                    // The note field is disabled until an answer is chosen
                    // (MonthlyWalkthroughView: .disabled(entry.answer == nil)), so answer first and
                    // photograph the page with the answer recorded and the note field live.
                    kept.tap()
                    let note = app.textFields["walkthrough.note"]
                    if note.waitForExistence(timeout: 30) {
                        shot(app, "08-walkthrough-answer-row-\(suffix)")
                        note.tapAndTypeText("Paid from the joint account", in: app)
                        shot(app, "09-walkthrough-note-typed-\(suffix)")
                        // Typing leaves the keyboard up over the tab bar, and the next step's tab tap
                        // then lands on the keyboard and does nothing: run 16 lost the Settings and
                        // comparison screenshots exactly there, with no failure reported. Leaving the
                        // field through Review closes the keyboard and stays inside the same account.
                        let review = app.buttons["Review"].firstMatch
                        if review.waitForExistence(timeout: 10) { review.tap() }
                    }
                }
            }
        }

        let settingsTab = app.tabBars.buttons["Settings"]
        if settingsTab.waitForExistence(timeout: 15) {
            // A keyboard still up over the tab bar makes this tap land on the keyboard. Settle it
            // before tapping, rather than publishing a set that silently stops here.
            var keyboardWaits = 0
            while !settingsTab.isHittable && keyboardWaits < 5 {
                app.swipeDown()
                keyboardWaits += 1
            }
            settingsTab.tap()
            shot(app, "07-settings-\(suffix)")
        }

        // FIN-09 (#84): the comparison screen, reached from the plan it compares. A plan is recorded
        // first where the form can be driven, so the image shows a plan against a record; where it
        // cannot, the screen states the figures it cannot produce and the image's name says so.
        let budgetLink = app.buttons["Budget"].firstMatch
        let foundBudget = scrollToFind(budgetLink, in: app)
        // Photograph where the scroll ended. When a screen below the fold is missing from the set,
        // this image says whether the row was reached and the tap missed, or never reached at all.
        shot(app, "10a-settings-scrolled-\(suffix)")
        if foundBudget {
            budgetLink.tap()
            if app.navigationBars["Budget"].waitForExistence(timeout: 20) {
                shot(app, "10b-budget-\(suffix)")
            }
            // The comparison screen is opened first, with nothing planned. It states the figures it
            // cannot produce and needs no form driven, so the screen this capture exists for is
            // never the one an optional step can lose. Run 18 reached Budget and stopped there: the
            // plan form is tapped before the comparison row, and a guard inside it returns while the
            // app is still on the form, so the row was looked for on the wrong screen.
            if openComparison(app) {
                shot(app, "10-budget-versus-actual-nothing-planned-\(suffix)")
                back(app)
            }
            // Then a plan is recorded, and the same screen is shot again against it.
            if addOnePlannedCategory(app) {
                if !app.navigationBars["Budget"].waitForExistence(timeout: 5) { back(app) }
                if openComparison(app) {
                    shot(app, "10-budget-versus-actual-with-a-plan-\(suffix)")
                }
            }
            // Wherever the run ended, say so in an image: a set without a comparison screen then
            // shows whether the row was never reached or the tap landed on something else.
            shot(app, "10c-where-the-budget-capture-ended-\(suffix)")
        }
    }

    /// Opens the comparison screen from the Budget screen and says whether it got there.
    ///
    /// The row is looked up by the words a person reads rather than by an exact label, so a subtitle
    /// added to the row does not turn this into a silent miss. The screen's own title is what says
    /// the tap arrived.
    @MainActor
    private func openComparison(_ app: XCUIApplication) -> Bool {
        let byLabel = NSPredicate(format: "label BEGINSWITH %@", "Budget versus actual")
        var row = app.buttons.matching(byLabel).firstMatch
        if !scrollToFind(row, in: app) {
            row = app.staticTexts.matching(byLabel).firstMatch
            if !scrollToFind(row, in: app) { return false }
        }
        row.tap()
        return app.navigationBars["Budget versus actual"].waitForExistence(timeout: 20)
    }

    /// Leaves a pushed screen the way a person does, so the next step starts from the list it
    /// expects rather than from wherever the last step stopped.
    @MainActor
    private func back(_ app: XCUIApplication) {
        let backButton = app.navigationBars.buttons.element(boundBy: 0)
        if backButton.exists && backButton.isHittable { backButton.tap() }
    }

    /// Plans one category, so the comparison screen has a plan to show against its record. Best
    /// effort on purpose: the capture carries on without it, and the screen then states what it
    /// cannot show. It answers whether the plan was actually recorded, so the image's name never
    /// claims a plan the image does not have.
    @MainActor
    private func addOnePlannedCategory(_ app: XCUIApplication) -> Bool {
        let start = app.buttons["Start this period's plan"].firstMatch
        if scrollToFind(start, in: app) { start.tap() }
        // The plan's add button is the trailing toolbar item. It is looked up by its own label
        // first and only falls back to the last navigation-bar button, so a future toolbar change
        // cannot quietly turn this into a capture of the wrong screen.
        var addButton = app.navigationBars.buttons["Add"]
        if !addButton.waitForExistence(timeout: 10) {
            let toolbarButtons = app.navigationBars.buttons
            guard toolbarButtons.count > 0 else { return false }
            addButton = toolbarButtons.element(boundBy: toolbarButtons.count - 1)
        }
        guard addButton.waitForExistence(timeout: 10) else { return false }
        addButton.tap()
        let amountField = app.textFields["Planned amount"].firstMatch
        guard amountField.waitForExistence(timeout: 20) else { return false }
        let categoryPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Category")).firstMatch
        guard categoryPicker.waitForExistence(timeout: 10) else { return false }
        categoryPicker.tap()
        let household = app.buttons["Household"].firstMatch
        guard household.waitForExistence(timeout: 10) else { return false }
        household.tap()
        amountField.tapAndTypeText("1200.00", in: app)
        app.buttons["Save"].firstMatch.tap()
        return app.staticTexts["Household"].waitForExistence(timeout: 20)
    }

    /// Scrolls until an element exists and can be tapped, and says whether it got there.
    ///
    /// A SwiftUI List keeps rows below the fold out of the accessibility tree, so a plain wait finds
    /// nothing on a long screen. That is not a failure the run reports: the capture simply ends one
    /// screen short and publishes a clean set without it, which is how the comparison screen was
    /// missing from run 15 even though the step was there. Scrolling to the row is the same thing a
    /// person does, and it is what the first-launch step already does for "Save and start".
    @MainActor
    private func scrollToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 12) -> Bool {
        var scrolls = 0
        while !(element.exists && element.isHittable) && scrolls < limit {
            // Scroll the list itself where there is one. An app-level swipe can be absorbed by the
            // surrounding navigation and leave the list exactly where it was, which looks identical
            // to a row that is not there.
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
            scrolls += 1
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
