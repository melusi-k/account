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
                               "-uiTestStoreName", "csv-capture-\(UUID().uuidString)", "-csvCaptureFixture"]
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
        XCTAssertTrue(header.exists, "Header setting is missing.")
        header.tap()
        let suggest = app.buttons["csv.suggest"].firstMatch
        XCTAssertTrue(suggest.waitForExistence(timeout: 10), "Column suggestions are missing.")
        suggest.tap()
        let dateMapping = app.buttons["csv.column.date"].firstMatch
        XCTAssertTrue(scrollUntilVisible(dateMapping, in: app), "The date mapping is not visible.")
        XCTAssertTrue((dateMapping.label + " " + (dateMapping.value as? String ?? "")).localizedCaseInsensitiveContains("column 1"), "The first column was not selected for Date.")
        shot(app, "02-csv-map-columns")

        let preview = app.buttons["csv.preview"].firstMatch
        XCTAssertTrue(scrollUntilVisible(preview, in: app), "Preview rows cannot be reached.")
        preview.tap()
        let duplicate = app.staticTexts["Record 2 · Possible duplicate"].firstMatch
        let invalid = app.staticTexts["Record 3 · Invalid"].firstMatch
        let valid = app.staticTexts["Record 4 · Ready to review"].firstMatch
        XCTAssertTrue(scrollUntilVisible(valid, in: app), "The valid record was not present.")
        XCTAssertTrue(duplicate.isHittable, "The existing-record match was not visibly flagged beside the valid row.")
        XCTAssertTrue(invalid.isHittable, "The invalid record was not visible beside the valid row.")
        shot(app, "03-csv-preview-all-rows")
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
