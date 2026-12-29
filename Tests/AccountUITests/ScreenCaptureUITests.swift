import CoreGraphics
import UIKit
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
    func testCaptureCSVPreviewFixture() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "YES", "-automaticBackupEnabled", "NO",
                               "-uiTestStoreName", "csv-capture-\(UUID().uuidString)", "-csvFixtureCommit"]
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings tab did not appear.")
        settings.tap()
        let register = app.buttons["Transactions"].firstMatch
        XCTAssertTrue(scrollUntilVisible(register, in: app), "Transactions link did not appear in Settings.")
        register.tap()
        let add = app.navigationBars["Transactions"].buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20), "Transactions Add menu did not appear.")
        add.tap()
        let openPreview = app.buttons["Import from a CSV"].firstMatch
        XCTAssertTrue(openPreview.waitForExistence(timeout: 20), "The Add menu omitted Import from a CSV.")
        openPreview.tap()
        let choose = app.buttons["csv.choose"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 20), "Choose CSV is missing.")
        XCTAssertTrue(app.navigationBars["Import from a CSV"].exists, "Wrong picker entry screen.")
        shot(app, "01-csv-choose-file")

        let fixture = app.buttons["csv.capture.load-fixture"].firstMatch
        XCTAssertTrue(fixture.exists, "Sample load is missing from this fixture build.")
        fixture.tap()
        let account = app.buttons["csv.account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 30), "The sample was not read into the mapping screen.")
        account.tap()
        let everyday = app.buttons["Everyday (ZAR)"].firstMatch
        XCTAssertTrue(everyday.waitForExistence(timeout: 10), "The synthetic account was not offered.")
        everyday.tap()
        let header = app.switches["csv.header"].firstMatch
        let headerVisible = scrollUntilVisible(header, in: app)
        shot(app, "02a-csv-mapping-form")
        XCTAssertTrue(headerVisible, "Header setting is missing or not visible.")
        if (header.value as? String) != "1" {
            // On iOS the accessibility frame can cover the entire Toggle row. Tap the
            // actual trailing switch instead of the center of the row's text label.
            header.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: header)
        let headerOn = XCTWaiter.wait(for: [enabled], timeout: 8)
        if headerOn != .completed { shot(app, "02b-csv-header-switch-diagnostic") }
        XCTAssertEqual(headerOn, .completed, "The header switch did not turn on.")
        let suggestion = app.descendants(matching: .any).matching(identifier: "csv.suggest").firstMatch
        let suggest = suggestion.exists ? suggestion : app.buttons["Suggest columns from headings"].firstMatch
        XCTAssertTrue(scrollUntilVisible(suggest, in: app), "Column suggestions are missing with the header switch on.")
        suggest.tap()
        let dateMapping = app.descendants(matching: .any).matching(identifier: "csv.column.date").firstMatch
        let dateVisible = scrollUntilVisible(dateMapping, in: app)
        shot(app, "02c-csv-mapped-columns")
        XCTAssertTrue(dateVisible, "The date mapping is not visible.")
        XCTAssertTrue((dateMapping.label + " " + (dateMapping.value as? String ?? "")).localizedCaseInsensitiveContains("column 1"), "The first column was not selected for Date.")

        let preview = app.buttons["csv.preview"].firstMatch
        XCTAssertTrue(scrollUntilVisible(preview, in: app), "Check every row cannot be reached.")
        preview.tap()
        let duplicate = app.staticTexts["Record 2 · Possible duplicate"].firstMatch
        let invalid = app.staticTexts["Record 3 · Invalid"].firstMatch
        let valid = app.staticTexts["Record 4 · Ready to review"].firstMatch
        XCTAssertTrue(scrollUntilVisible(valid, in: app), "The valid record was not present.")
        shot(app, "03-csv-preview-all-rows")
        XCTAssertTrue(duplicate.exists, "The existing-record match was not flagged in the preview.")
        XCTAssertTrue(invalid.exists, "The invalid record was missing from the preview.")

        duplicate.tap()
        let keep = app.buttons["Keep as a separate movement"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 15))
        shot(app, "04a-csv-duplicate-decision")
        keep.tap()
        let duplicateBack = app.navigationBars.buttons.firstMatch
        if duplicateBack.isHittable { duplicateBack.tap() }

        // Decisions rebuild the preview. A SwiftUI List may return at a different scroll position,
        // so a wait alone cannot find its offscreen rows. Locate the stable row ID in the list.
        let invalidRow = app.descendants(matching: .any).matching(identifier: "csv.row.3").firstMatch
        let invalidTarget = invalidRow.exists ? invalidRow : invalid
        let invalidVisible = discoverPreviewControl(invalidTarget, in: app)
        if !invalidVisible { shot(app, "04b-csv-after-keep-diagnostic") }
        XCTAssertTrue(invalidVisible, "The invalid row was not reachable after keeping the duplicate.")
        invalidTarget.tap()
        let exclude = app.buttons["Exclude this row"].firstMatch
        XCTAssertTrue(exclude.waitForExistence(timeout: 15))
        shot(app, "04c-csv-invalid-row-decision")
        exclude.tap()
        let invalidBack = app.navigationBars.buttons.firstMatch
        if invalidBack.isHittable { invalidBack.tap() }

        let review = app.buttons["csv.review-write-set"].firstMatch
        let reviewVisible = discoverPreviewControl(review, in: app)
        if !reviewVisible || !review.isEnabled { shot(app, "04d-csv-after-exclude-diagnostic") }
        XCTAssertTrue(reviewVisible && review.isEnabled, "The exact write set was not available after resolving both flagged rows.")
        review.tap()
        let begin = app.buttons["csv.import.confirm-start"].firstMatch
        XCTAssertTrue(begin.waitForExistence(timeout: 10))
        let reviewBar = app.navigationBars["Review write set"]
        XCTAssertTrue(reviewBar.exists)
        XCTAssertFalse(app.navigationBars["Import receipt"].exists)
        shot(app, "04-csv-exact-write-set")
        begin.tap()
        let confirm = app.buttons["csv.import.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        shot(app, "05-csv-final-confirmation")
        confirm.tap()

        XCTAssertTrue(app.navigationBars["Import receipt"].waitForExistence(timeout: 20))
        let export = app.buttons["csv.import.export"].firstMatch
        XCTAssertTrue(export.isHittable)
        shot(app, "06-csv-receipt-and-export")
        export.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "The Files export sheet did not offer to save the CSV.")
        shot(app, "07-csv-files-export")
    }

    @MainActor
    func testCaptureCSVAutoMappedOpenState() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "YES", "-automaticBackupEnabled", "NO",
                               "-uiTestStoreName", "csv-automap-\(UUID().uuidString)", "-csvFixtureCommit",
                               "-csvCaptureAutoMap"]
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings tab did not appear.")
        settings.tap()
        let register = app.buttons["Transactions"].firstMatch
        XCTAssertTrue(scrollUntilVisible(register, in: app), "Transactions link did not appear in Settings.")
        register.tap()
        let add = app.navigationBars["Transactions"].buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20), "Transactions Add menu did not appear.")
        add.tap()
        let openPreview = app.buttons["Import from a CSV"].firstMatch
        XCTAssertTrue(openPreview.waitForExistence(timeout: 20), "The Add menu omitted Import from a CSV.")
        openPreview.tap()

        let statement = app.buttons["csv.capture.load-statement"].firstMatch
        XCTAssertTrue(statement.waitForExistence(timeout: 20), "The statement sample is missing from this build.")
        statement.tap()

        // The file maps itself: the columns, the date format, the skipped preamble and the account
        // are already chosen, so this is the state a person meets on opening a statement.
        let account = app.buttons["csv.account"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 30), "The statement sample was not read into the mapping screen.")
        shot(app, "01-csv-auto-mapped-open")
        if app.staticTexts["Needs your answer"].exists { shot(app, "01b-csv-auto-map-questions") }

        let skip = app.steppers["csv.skip"].firstMatch
        if scrollUntilVisible(skip, in: app) { shot(app, "02-csv-auto-mapped-skip-and-formats") }

        let preview = app.buttons["csv.preview"].firstMatch
        XCTAssertTrue(scrollUntilVisible(preview, in: app), "Check every row was not reachable.")
        preview.tap()
        XCTAssertTrue(app.staticTexts["Rows"].waitForExistence(timeout: 30), "The rows did not appear.")
        shot(app, "03-csv-auto-mapped-preview")

        let firstRow = app.descendants(matching: .any).matching(identifier: "csv.row.5").firstMatch
        if discoverPreviewControl(firstRow, in: app) {
            firstRow.tap()
            // The row is named by what it is, not by its position: the description the file gave it
            // is the title, and the record number stays on the secondary line.
            XCTAssertTrue(app.navigationBars["Coffee beans"].waitForExistence(timeout: 10),
                          "The row detail did not lead with the description the file gave the row.")
            shot(app, "04-csv-row-detail-labelled")

            // Repair the row where it is: the fault is a missing category, so the row offers the
            // category itself rather than sending the person into the full editor.
            let fix = app.buttons["csv.row.5.category"].firstMatch
            if fix.waitForExistence(timeout: 10) {
                fix.tap()
                let option = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label == %@", "Groceries")).firstMatch
                if option.waitForExistence(timeout: 10) { option.tap() }
                // The row stops offering the repair once it is settled: that is the evidence the fix
                // applied to this row. The image is taken either way; this lane never gates a PR.
                let settledExpectation = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "exists == false"), object: fix)
                let settled = XCTWaiter.wait(for: [settledExpectation], timeout: 15) == .completed
                shot(app, "05-csv-row-repaired-in-place")
                XCTAssertTrue(settled, "The repaired row did not report itself ready.")
            }
        }
    }

    /// A completed import into the app's own store, not the synthetic one: the account is created in
    /// the flow, the statement sample is read, every expense row is given a category at once, and the
    /// receipt is what the person sees afterwards. This exercises the production writer.
    @MainActor
    func testCaptureCSVRealAccountImport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "YES", "-automaticBackupEnabled", "NO",
                               "-uiTestStoreName", "csv-real-\(UUID().uuidString)", "-csvCaptureFixture",
                               "-csvCaptureAutoMap", "-csvRealStoreSample"]
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings tab did not appear.")
        settings.tap()
        let register = app.buttons["Transactions"].firstMatch
        XCTAssertTrue(scrollUntilVisible(register, in: app), "Transactions link did not appear in Settings.")
        register.tap()
        let add = app.navigationBars["Transactions"].buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20), "Transactions Add menu did not appear.")
        add.tap()
        let openPreview = app.buttons["Import from a CSV"].firstMatch
        XCTAssertTrue(openPreview.waitForExistence(timeout: 20), "The Add menu omitted Import from a CSV.")
        openPreview.tap()

        let statement = app.buttons["csv.capture.load-statement"].firstMatch
        XCTAssertTrue(statement.waitForExistence(timeout: 20), "The statement sample is missing from this build.")
        statement.tap()

        // A fresh store has no account, so the flow offers to add the account the entries will land in.
        let addAccount = app.buttons["csv.add-account"].firstMatch
        XCTAssertTrue(scrollUntilVisible(addAccount, in: app), "The flow did not offer to add an account.")
        addAccount.tap()
        let nameField = app.textFields["Name"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 20), "The account form did not appear.")
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.exists, "The account form has no Save.")
        save.tap()
        let accountPicker = app.buttons["csv.account"].firstMatch
        XCTAssertTrue(accountPicker.waitForExistence(timeout: 30), "The account was not selected after adding it.")

        let preview = app.buttons["csv.preview"].firstMatch
        XCTAssertTrue(scrollUntilVisible(preview, in: app), "Check every row was not reachable.")
        preview.tap()
        XCTAssertTrue(app.staticTexts["Rows"].waitForExistence(timeout: 30), "The rows did not appear.")

        // One category for every expense row that has none, then review exactly what will be added.
        let bulk = app.buttons["csv.bulk-category"].firstMatch
        if scrollUntilVisible(bulk, in: app) {
            bulk.tap()
            let groceries = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Groceries")).firstMatch
            if groceries.waitForExistence(timeout: 10) { groceries.tap() }
        }
        let review = app.buttons["csv.review-write-set"].firstMatch
        XCTAssertTrue(discoverPreviewControl(review, in: app) && review.isEnabled,
                      "The write set was not available after resolving the rows.")
        shot(app, "08-csv-real-write-set")
        review.tap()
        let begin = app.buttons["csv.import.confirm-start"].firstMatch
        XCTAssertTrue(begin.waitForExistence(timeout: 20), "The confirm step did not appear.")
        begin.tap()
        let confirm = app.buttons["csv.import.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), "The confirmation was not offered.")
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Import receipt"].waitForExistence(timeout: 30),
                      "The import did not reach a receipt.")
        XCTAssertTrue(app.buttons["csv.import.export"].firstMatch.isHittable,
                      "The receipt does not offer the export of the entries it added.")
        shot(app, "09-csv-real-account-receipt")
    }

    /// Look in both directions after a navigation pop and a data refresh.
    @MainActor
    private func discoverPreviewControl(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let list = app.collectionViews.firstMatch
        for attempt in 0..<20 {
            if element.exists && element.isHittable { return true }
            if attempt < 10 {
                if list.exists { list.swipeUp() } else { app.swipeUp() }
            } else {
                if list.exists { list.swipeDown() } else { app.swipeDown() }
            }
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func scrollUntilVisible(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<14 {
            if element.exists && element.isHittable { return true }
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
        }
        return element.exists && element.isHittable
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
            "-uiTestStoreName", "capture-\(dark ? "dark" : "light")-\(UUID().uuidString)",
            // #197: this tour types into `walkthrough.note`, which is where the field has twice
            // stopped taking input. With the signposts on, the app writes the note field's focus and
            // any main-actor stall to its timings file, so the next occurrence of that arrives with
            // the lines before the loss rather than as a screenshot of a stuck keyboard.
            "-walkthroughSignpostsEnabled", "YES"
        ]
        // The appearance is not passed here. `-AppleInterfaceStyle Dark` stopped being honoured by
        // this simulator and Xcode combination, and the dark pass went on publishing light images
        // under dark names for a while. The capture workflow sets the simulator's own appearance
        // before each pass, and `shot` below fails any image whose pixels do not match its name, so a
        // dark run that is not dark is a red run rather than a quiet lie.
        app.launchArguments = arguments
        app.launch()

        let suffix = dark ? "dark" : "light"

        // First launch, as it actually opens. This used to be an `if`: a pass that opened on a
        // completed setup skipped the shot and took every later screen anyway, so the set was
        // published without its first screen and nothing said so (#484, run 52464383498). A pass
        // that cannot photograph the screen it starts on is a red run, not a shorter set.
        XCTAssertTrue(
            app.staticTexts["Welcome"].waitForExistence(timeout: 30),
            "The first-launch screen did not open, so this pass is not starting where the set says it does. \(app.debugDescription)"
        )
        shot(app, "01-first-launch-\(suffix)")

        // #447: the passphrase refusal on the onboarding offer. It belongs to the text that was
        // submitted and retires when either field changes, so the shot is taken while it is still
        // the answer - immediately after the empty submit, before anything else touches the form.
        //
        // The name says onboarding: the set already has 07b-backup-passphrase-refusal, which is the
        // Settings sheet's Keychain refusal (#453), and two images called "backup passphrase
        // refusal" would be unreadable by name alone (#443, #445).
        let enableBackup = app.buttons["OnboardingBackupEnableButton"]
        XCTAssertTrue(
            scrollFormToFind(enableBackup, in: app),
            "The first-launch offer has no button that turns automatic backup on, so the passphrase refusal cannot be photographed. \(app.debugDescription)"
        )
        enableBackup.tap()
        let confirmBackup = app.buttons["OnboardingBackupConfirmButton"]
        XCTAssertTrue(
            scrollFormToFind(confirmBackup, in: app),
            "Accepting the offer did not show the passphrase step, so the refusal cannot be photographed. \(app.debugDescription)"
        )
        confirmBackup.tap()
        XCTAssertTrue(
            app.staticTexts["The two passphrases must match and neither can be empty."].waitForExistence(timeout: 15),
            "An empty passphrase did not produce the refusal line, so there is nothing to photograph. \(app.debugDescription)"
        )
        shot(app, "01b-onboarding-passphrase-refusal-\(suffix)")

        // Back to the unanswered offer, so the rest of the capture starts where it used to.
        let cancelOffer = app.buttons["OnboardingBackupCancelButton"]
        XCTAssertTrue(
            scrollFormToFind(cancelOffer, in: app),
            "The passphrase step has no Cancel button, so the capture cannot get back to the offer. \(app.debugDescription)"
        )
        cancelOffer.tap()
        XCTAssertTrue(
            enableBackup.waitForExistence(timeout: 10),
            "Cancelling the passphrase step did not bring the offer back. \(app.debugDescription)"
        )

        let saveButton = app.buttons["Save and start"]
        // The form's own drag, not `app.swipeUp()`: an app-level swipe on this form lands on the row
        // under its centre, and that row is the submit row that finishes setup.
        XCTAssertTrue(
            scrollFormToFind(saveButton, in: app),
            "The first-launch form has no Save and start row, so setup cannot be finished. \(app.debugDescription)"
        )
        saveButton.tap()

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
        XCTAssertTrue(addButton.waitForExistence(timeout: 15), "The commitments screen has no Add button. \(app.debugDescription)")
        addButton.tap()
        let nameField = app.textFields["Name, required"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 20), "The commitment form did not open. \(app.debugDescription)")
        nameField.tapAndTypeText("Rent", in: app)
        // #443: every step here used to be an `if`. A picker that never opened, or an option that was
        // not there, left the form unfilled, Save saved nothing, the sheet stayed open, and the "Rent"
        // the next assertion found was the text in the field rather than a row in the list. The
        // capture could not tell "saved" from "still open", which is how five screens went missing
        // from every published set for five days. Each step now says what it could not do.
        let categoryPicker = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Category")
        ).firstMatch
        XCTAssertTrue(categoryPicker.waitForExistence(timeout: 10), "The commitment form has no category picker. \(app.debugDescription)")
        categoryPicker.tap()
        let household = app.buttons["Household"].firstMatch
        XCTAssertTrue(household.waitForExistence(timeout: 10), "The category picker did not offer Household. \(app.debugDescription)")
        household.tap()
        let typePicker = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Type")
        ).firstMatch
        XCTAssertTrue(typePicker.waitForExistence(timeout: 10), "The commitment form has no type picker. \(app.debugDescription)")
        typePicker.tap()
        let onceOff = app.buttons["Once-off"].firstMatch
        XCTAssertTrue(onceOff.waitForExistence(timeout: 10), "The type picker did not offer Once-off. \(app.debugDescription)")
        onceOff.tap()
        shot(app, "03-add-commitment-form-\(suffix)")
        app.buttons["Save"].firstMatch.tap()
        // The sheet closing is the only proof the save happened. Without this, the next assertion can
        // pass on the text still sitting in the form (#443).
        XCTAssertTrue(
            nameField.waitForNonExistence(timeout: 15),
            "The commitment form stayed open after Save, so nothing was recorded. \(app.debugDescription)"
        )

        // #443: the row this save adds can start below the fold, and a SwiftUI List keeps a row it is
        // not rendering out of the accessibility tree, so an existence check straight after the save
        // finds nothing. `CommitmentJourneyUITests.testAddCommitmentJourneyShowsItInTheList` does these
        // same steps against this same screen in the gating suite and passes, because it scrolls
        // before it asserts. This scrolls the same way, to the same element, with the same bound.
        let rentRow = app.staticTexts["Rent"].firstMatch
        for _ in 0..<8 where !(rentRow.exists && rentRow.isHittable) { app.swipeUp() }
        XCTAssertTrue(rentRow.waitForExistence(timeout: 30), "the recorded commitment is not in the list. \(app.debugDescription)")
        shot(app, "04-commitments-one-recorded-\(suffix)")

        // Saving the sheet leaves the keyboard on screen for a moment, and a row underneath it
        // is not hittable until it goes. Wait for the row to be hittable rather than tapping into
        // a state that is still settling. This is the state the tap needs, not a fixed pause.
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

        // FIN-10 (#85): the monthly review, reached from the Account tab it reviews.
        let accountTabForReview = app.tabBars.buttons["Account"]
        if accountTabForReview.waitForExistence(timeout: 15) { accountTabForReview.tap() }
        let reviewLink = app.buttons["Monthly review"].firstMatch
        if reviewLink.waitForExistence(timeout: 15) {
            reviewLink.tap()
            if app.navigationBars["Monthly review"].waitForExistence(timeout: 20) {
                shot(app, "06b-monthly-review-\(suffix)")
            }
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists { back.tap() }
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

            // What the Settings sheet says when the passphrase cannot be saved. The row is below the
            // fold and Settings realises rows lazily, so it has to be scrolled to before it exists at
            // all: the first version of this block looked for it where it was not, skipped silently,
            // and published a set with no refusal image and no failure. Anything that stops the walk
            // here is an assertion with the tree attached, not a skip.
            let backupRow = app.buttons["Backup and restore"].firstMatch
            XCTAssertTrue(
                scrollToFind(backupRow, in: app),
                "Settings has no Backup and restore row, so the refusal could not be photographed. \(app.debugDescription)"
            )
            backupRow.tap()
            let automaticBackup = app.switches["Automatic backup"]
            XCTAssertTrue(
                automaticBackup.waitForExistence(timeout: 20),
                "The backup screen has no automatic backup switch. \(app.debugDescription)"
            )
            // The switch element matches the whole row, and a tap at its centre lands on the label,
            // which does not move the switch.
            automaticBackup.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let passphrase = app.secureTextFields["Passphrase"]
            XCTAssertTrue(
                passphrase.waitForExistence(timeout: 15),
                "Turning automatic backup on in Settings did not ask for a passphrase. \(app.debugDescription)"
            )
            passphrase.tap()
            passphrase.typeText("correct horse battery")
            let confirmField = app.secureTextFields["Repeat passphrase"]
            XCTAssertTrue(
                confirmField.waitForExistence(timeout: 10),
                "The passphrase sheet has no confirmation field. \(app.debugDescription)"
            )
            confirmField.tap()
            confirmField.typeText("correct horse battery")
            let turnOn = app.buttons["Turn on automatic backup"]
            XCTAssertTrue(
                turnOn.waitForExistence(timeout: 10),
                "The passphrase sheet has no button that turns automatic backup on. \(app.debugDescription)"
            )
            turnOn.tap()
            // Two outcomes are possible and both are photographed, so the set never quietly lacks the
            // screen: a Keychain that refuses the save shows the refusal line, and one that accepts it
            // turns the switch on and says nothing.
            let refusal = app.staticTexts[
                "The passphrase could not be saved to this device's Keychain, so automatic backup stays off."
            ]
            if refusal.waitForExistence(timeout: 10) {
                shot(app, "07b-backup-passphrase-refusal-\(suffix)")
            } else {
                // The switch cannot be read back here: this capture launches with
                // -automaticBackupEnabled NO, and a launch argument sits in the argument domain, which
                // wins over the value the app writes. So a saved passphrase would still read off. What
                // can be read is that the sheet closed without a refusal.
                XCTAssertFalse(
                    passphrase.exists,
                    "The sheet neither refused the passphrase nor closed, so there is no state to photograph. \(app.debugDescription)"
                )
                shot(app, "07b-backup-passphrase-accepted-\(suffix)")
            }
            // Leave the sheet and the screen however it ended, so the rest of the walk starts from
            // the Settings list it expects.
            let cancel = app.buttons["Cancel"]
            if cancel.exists { cancel.tap() }
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists { back.tap() }
        }

        // The register itself (#394). No other screen in this tour photographs it: the CSV captures
        // tap into it and go straight to the import, so their images are all of the import flow. Shot
        // here, from the top of Settings, before the scroll that goes looking for Budget.
        //
        // These are assertions, not guards. A guard would let the run publish a green set with no
        // register image in it, which is the failure #443 is about: a capture that cannot tell "the
        // screen was reached" from "the step was skipped" is worse than one that fails.
        let registerLink = app.buttons["Transactions"].firstMatch
        XCTAssertTrue(scrollUntilVisible(registerLink, in: app), "The Transactions link did not appear in Settings. \(app.debugDescription)")
        registerLink.tap()
        XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 20), "The register did not open from Settings. \(app.debugDescription)")
        shot(app, "07b-transactions-register-\(suffix)")
        back(app)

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

    /// Scroll the first-launch form by dragging inside it, and say whether `element` got there.
    ///
    /// Not `scrollToFind`: that falls back to an app-level swipe, and on this form an app-level swipe
    /// can land on "Save and start" and finish setup before the offer is reached - the hazard the
    /// onboarding walks already document. The drag starts near the top of the form's own scroll
    /// container and stays inside it, so it can only move the form.
    @MainActor
    private func scrollFormToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 12) -> Bool {
        var scrolls = 0
        while !(element.exists && element.isHittable) && scrolls < limit {
            let container = app.collectionViews.firstMatch.exists
                ? app.collectionViews.firstMatch
                : app.tables.firstMatch
            guard container.exists else { break }
            let start = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            let end = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.35))
            start.press(forDuration: 0.05, thenDragTo: end)
            scrolls += 1
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        assertAppearance(of: screenshot, named: name)
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Check that an image looks like the appearance its name claims.
    ///
    /// The name is the only thing a reader of the published set has to go on, so it has to be true:
    /// an image named `-dark` that is light is worse than a missing image, because it is read as
    /// evidence that the dark appearance was checked. The whole image is drawn into one pixel, which
    /// averages it; a light screen lands far above the threshold and a dark one far below.
    private func assertAppearance(of screenshot: XCUIScreenshot, named name: String) {
        let isDark = name.hasSuffix("-dark")
        let isLight = name.hasSuffix("-light")
        guard isDark || isLight else { return }
        guard let image = screenshot.image.cgImage else {
            XCTFail("The screenshot \(name) carried no image, so its appearance could not be checked.")
            return
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not read the appearance of \(name).")
            return
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let luminance = 0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])
        if isDark {
            XCTAssertLessThan(
                luminance, 90,
                "\(name) is named dark but averages \(Int(luminance)) brightness, so the dark appearance was not in effect."
            )
        } else {
            XCTAssertGreaterThan(
                luminance, 150,
                "\(name) is named light but averages \(Int(luminance)) brightness, so a dark appearance was in effect."
            )
        }
    }
}
