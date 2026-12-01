import XCTest

/// Captures one screenshot per screen against the seeded demo dataset. The app is
/// launched with -seedScreenshotData (see ScreenshotSeedData in the app target), which
/// puts it on an in-memory store with a completed-and-amended previous period and an
/// in-progress current period. Runs only in the AccountScreenshots scheme; the
/// screenshots workflow exports these attachments from the result bundle.
final class ScreenshotTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-seedScreenshotData"]
        app.launch()
    }

    func testCaptureScreens() {
        // Commitments tab (the default tab), seeded list visible.
        XCTAssertTrue(
            app.staticTexts["Rent"].waitForExistence(timeout: 20),
            "The seeded commitment list did not appear"
        )
        capture("01-commitments")

        // Account tab: the current period is in progress with one answer given.
        app.tabBars.buttons["Account"].tap()
        XCTAssertTrue(
            app.buttons["Resume accounting"].waitForExistence(timeout: 10),
            "The Account tab did not show the in-progress period"
        )
        capture("02-account")

        // Walkthrough resumes at the first unanswered commitment.
        app.buttons["Resume accounting"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["Commitment 1 of 3"].waitForExistence(timeout: 10),
            "The walkthrough did not open on the first unanswered commitment"
        )
        capture("03-walkthrough")

        // Back to the Account tab root, then into Past Accounts.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(
            app.buttons["Past accounts"].waitForExistence(timeout: 10),
            "The Account tab root did not reappear after the walkthrough"
        )
        app.buttons["Past accounts"].firstMatch.tap()
        let latestRow = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@", "Latest completed"))
            .firstMatch
        XCTAssertTrue(
            latestRow.waitForExistence(timeout: 10),
            "Past accounts did not list the completed lineage"
        )
        capture("04-past-accounts")

        // Completed account detail, rendered from the immutable snapshot.
        latestRow.tap()
        XCTAssertTrue(
            app.buttons["Amend this account"].waitForExistence(timeout: 10),
            "The completed account detail did not open"
        )
        capture("05-completed-account")

        // Amendment history names the commitment on every change.
        app.buttons["Amendment history"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["Groceries · Answer"].waitForExistence(timeout: 10),
            "The amendment history did not show the named answer change"
        )
        capture("06-amendment-history")

        // Settings tab.
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(
            app.staticTexts["Accounting day"].waitForExistence(timeout: 10),
            "Settings did not open"
        )
        capture("07-settings")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
