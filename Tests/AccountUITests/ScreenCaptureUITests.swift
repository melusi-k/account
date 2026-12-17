import CoreGraphics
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
        let openPreview = app.buttons["Preview a CSV"].firstMatch
        XCTAssertTrue(openPreview.waitForExistence(timeout: 20), "The Add menu omitted Preview a CSV.")
        openPreview.tap()
        let choose = app.buttons["csv.choose"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 20), "Choose CSV is missing.")
        XCTAssertTrue(app.navigationBars["Preview a CSV"].exists, "Wrong picker entry screen.")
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
        XCTAssertTrue(scrollUntilVisible(preview, in: app), "Preview rows cannot be reached.")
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
        let duplicateBack = app.navigationBars["Record 2"].buttons.firstMatch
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
        let invalidBack = app.navigationBars["Record 3"].buttons.firstMatch
        if invalidBack.isHittable { invalidBack.tap() }

        let review = app.buttons["csv.review-write-set"].firstMatch
        let reviewVisible = discoverPreviewControl(review, in: app)
        if !reviewVisible || !review.isEnabled { shot(app, "04d-csv-after-exclude-diagnostic") }
        XCTAssertTrue(reviewVisible && review.isEnabled, "The exact write set was not available after resolving both flagged rows.")
        review.tap()
        let begin = app.buttons["csv.fixture.confirm-start"].firstMatch
        XCTAssertTrue(begin.waitForExistence(timeout: 10))
        let reviewBar = app.navigationBars["Review write set"]
        XCTAssertTrue(reviewBar.exists)
        XCTAssertFalse(app.navigationBars["Import receipt"].exists)
        shot(app, "04-csv-exact-write-set")
        begin.tap()
        let confirm = app.buttons["csv.fixture.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        shot(app, "05-csv-final-confirmation")
        confirm.tap()

        XCTAssertTrue(app.navigationBars["Import receipt"].waitForExistence(timeout: 20))
        let export = app.buttons["csv.fixture.export"].firstMatch
        XCTAssertTrue(export.isHittable)
        shot(app, "06-csv-receipt-and-export")
        export.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "The Files export sheet did not offer to save the CSV.")
        shot(app, "07-csv-files-export")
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
        }

        let settingsTab = app.tabBars.buttons["Settings"]
        if settingsTab.waitForExistence(timeout: 15) {
            settingsTab.tap()
            shot(app, "07-settings-\(suffix)")
        }
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
