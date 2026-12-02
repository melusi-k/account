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

        // Commitment detail.
        app.staticTexts["Rent"].firstMatch.tap()
        XCTAssertTrue(
            app.buttons["End commitment"].waitForExistence(timeout: 10),
            "The commitment detail did not open"
        )
        capture("02-commitment-detail")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(
            app.navigationBars["Commitments"].waitForExistence(timeout: 10),
            "The commitments list did not reappear after the detail"
        )

        // Add commitment form.
        app.buttons["Add commitment"].firstMatch.tap()
        XCTAssertTrue(
            app.navigationBars["Add commitment"].waitForExistence(timeout: 10),
            "The add commitment form did not open"
        )
        capture("03-add-commitment")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(
            app.navigationBars["Commitments"].waitForExistence(timeout: 10),
            "The commitments list did not reappear after the form"
        )

        // Category management, behind the list-options menu.
        app.buttons["List options"].tap()
        XCTAssertTrue(
            app.buttons["Manage categories"].waitForExistence(timeout: 5),
            "The list options menu did not open"
        )
        app.buttons["Manage categories"].tap()
        XCTAssertTrue(
            app.navigationBars["Categories"].waitForExistence(timeout: 10),
            "Category management did not open"
        )
        capture("04-categories")
        app.buttons["Done"].tap()
        XCTAssertTrue(
            app.navigationBars["Commitments"].waitForExistence(timeout: 10),
            "The commitments list did not reappear after categories"
        )

        // Account tab: the current period is in progress with one answer given.
        app.tabBars.buttons["Account"].tap()
        XCTAssertTrue(
            app.buttons["Resume accounting"].waitForExistence(timeout: 10),
            "The Account tab did not show the in-progress period"
        )
        capture("05-account")

        // Walkthrough resumes at the first unanswered commitment.
        app.buttons["Resume accounting"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["Commitment 1 of 3"].waitForExistence(timeout: 10),
            "The walkthrough did not open on the first unanswered commitment"
        )
        capture("06-walkthrough")

        // Answer every remaining commitment "Kept" and open the review screen.
        // "Kept" never raises the partly-kept carry/close prompt, so this is a
        // straight walk to the last page, whose bottom button is "Review".
        var steps = 0
        while steps < 6 {
            let next = app.buttons["Next"].firstMatch
            guard next.waitForExistence(timeout: 2) else { break }
            let kept = app.buttons["Kept"].firstMatch
            if kept.exists && kept.isHittable { kept.tap() }
            next.tap()
            steps += 1
        }
        let keptOnLastPage = app.buttons["Kept"].firstMatch
        if keptOnLastPage.exists && keptOnLastPage.isHittable { keptOnLastPage.tap() }
        app.buttons["Review"].firstMatch.tap()
        XCTAssertTrue(
            app.buttons["Complete account"].waitForExistence(timeout: 10),
            "The walkthrough review did not open with every commitment answered"
        )
        capture("07-walkthrough-review")

        // Back to the Account tab root WITHOUT completing: the seeded in-progress
        // period must stay open for the remaining captures.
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
        capture("08-past-accounts")

        // Completed account detail, rendered from the immutable snapshot.
        latestRow.tap()
        XCTAssertTrue(
            app.navigationBars["Completed account"].waitForExistence(timeout: 10),
            "The completed account detail did not open"
        )
        capture("09-completed-account")

        // The amend controls sit at the bottom of the detail list. iOS 26's floating
        // tab bar overlays them, and lazy list rows are not in the accessibility tree
        // until they scroll on screen, so scroll them into reach before tapping.
        XCTAssertTrue(
            reveal(app.buttons["Amend this account"].firstMatch),
            "The amend controls did not scroll into reach on the completed account"
        )

        // Amendment history names the commitment on every change.
        let historyLink = app.buttons["Amendment history"].firstMatch
        XCTAssertTrue(reveal(historyLink), "The amendment-history link did not scroll into reach")
        historyLink.tap()
        XCTAssertTrue(
            app.staticTexts["Groceries · Answer"].waitForExistence(timeout: 10),
            "The amendment history did not show the named answer change"
        )
        capture("10-amendment-history")

        // Settings tab.
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(
            app.staticTexts["Accounting day"].waitForExistence(timeout: 10),
            "Settings did not open"
        )
        capture("11-settings")
    }

    /// Scrolls the frontmost list until `element` exists and is hittable. Returns
    /// false when it stays out of reach after `maxSwipes` upward swipes. iOS 26
    /// exposes SwiftUI Lists as collection views, not scroll views, so fall back
    /// through the container types and finally swipe the app window itself.
    @discardableResult
    private func reveal(_ element: XCUIElement, maxSwipes: Int = 6) -> Bool {
        for _ in 0...maxSwipes {
            if element.exists && element.isHittable { return true }
            let scroller: XCUIElement
            if app.scrollViews.firstMatch.exists {
                scroller = app.scrollViews.firstMatch
            } else if app.collectionViews.firstMatch.exists {
                scroller = app.collectionViews.firstMatch
            } else {
                scroller = app
            }
            scroller.swipeUp()
        }
        return element.exists && element.isHittable
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
