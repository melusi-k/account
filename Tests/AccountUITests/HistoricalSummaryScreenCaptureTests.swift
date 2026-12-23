import XCTest

/// One screen, photographed on a real build with completed history in it: Account > Past accounts >
/// Insights > Historical summary (#89 slice 1).
///
/// The screen's figures are reconciled to their records by unit tests, but a figure in a test is not
/// a figure on a screen: the tests cannot say whether the rows are reachable, whether the comparison
/// line is on screen at all, or whether the section that states what a completed record cannot answer
/// was ever drawn. So every step here asserts, the seeded periods are asserted present by their own
/// text, and the refusal of a cross-currency comparison is asserted as a sentence rather than assumed.
///
/// The history comes from `-uiTestSeedCompletedHistory`, which writes only into the isolated store this
/// launch names. Three periods: two in ZAR so one comparison can be stated, and a third that adds USD
/// so the next one is refused, plus an entry with no amount.
final class HistoricalSummaryScreenCaptureTests: XCTestCase {
    @MainActor
    func testCaptureHistoricalSummary() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "historical-summary-\(UUID().uuidString)",
            "-uiTestSeedCompletedHistory"
        ]
        app.launch()

        let accountTab = app.tabBars.buttons["Account"]
        XCTAssertTrue(accountTab.waitForExistence(timeout: 90), "The Account tab never appeared.")
        accountTab.tap()

        let pastAccounts = app.buttons["Past accounts"].firstMatch
        XCTAssertTrue(scrollToFind(pastAccounts, in: app), "The Past accounts row was never reached. \(app.debugDescription)")
        pastAccounts.tap()
        XCTAssertTrue(app.navigationBars["Past accounts"].waitForExistence(timeout: 30), "The Past accounts screen never opened.")

        // The seeded history is real enough that Past accounts lists it; if the seed did not land,
        // there is nothing to photograph and the run must not go green.
        XCTAssertFalse(app.staticTexts["No past accounts"].firstMatch.exists, "The seeded history did not reach Past accounts.")

        let insights = app.buttons["Insights"].firstMatch
        XCTAssertTrue(scrollToFind(insights, in: app), "The Insights row was never reached on Past accounts. \(app.debugDescription)")
        insights.tap()
        XCTAssertTrue(app.navigationBars["Insights"].waitForExistence(timeout: 30), "The Insights screen never opened.")

        let historical = app.buttons["Historical summary"].firstMatch
        XCTAssertTrue(scrollToFind(historical, in: app), "The Historical summary row was never reached on Insights. \(app.debugDescription)")
        historical.tap()
        XCTAssertTrue(app.navigationBars["Historical summary"].waitForExistence(timeout: 30), "The Historical summary screen never opened.")

        // The screen exists to say how much history there is before it says anything else.
        let recorded = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "periods recorded")).firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 30), "The screen did not state how many periods are recorded. \(app.debugDescription)")
        XCTAssertEqual(recorded.label, "3 periods recorded.", "The screen did not count the three seeded periods.")
        XCTAssertFalse(app.staticTexts["No history yet"].firstMatch.exists, "The screen showed its empty state with three periods in the store.")

        // The screen as it opens, before anything scrolls: how much history there is, and the first
        // period with its own figures. The bottom of the screen is photographed separately below, so
        // one image is not made to stand for the whole screen.
        shot(app, "historical-summary-top")

        // The most recent period, with its currency on the line rather than a bare figure.
        let decemberHeader = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Dec")).firstMatch
        XCTAssertTrue(scrollToSee(decemberHeader, in: app), "No December period row was drawn. \(app.debugDescription)")
        let zarLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Committed in ZAR")).firstMatch
        XCTAssertTrue(zarLine.exists, "The period row did not state its committed amount in ZAR. \(app.debugDescription)")
        let usdLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Committed in USD")).firstMatch
        XCTAssertTrue(scrollToSee(usdLine, in: app), "The period with two currencies did not state the second currency. \(app.debugDescription)")

        shot(app, "historical-summary-latest-period")

        // The refusal: December holds ZAR and USD, November only ZAR, so no difference is stated.
        let refusal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "not like-for-like")).firstMatch
        XCTAssertTrue(scrollToSee(refusal, in: app, limit: 10), "The screen did not refuse the cross-currency comparison. \(app.debugDescription)")

        // The newest period states the totals it was closed with, each with the count behind it.
        let incomeLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Income in ZAR")).firstMatch
        XCTAssertTrue(scrollToSee(incomeLine, in: app, limit: 10), "The period with frozen totals did not state its income. \(app.debugDescription)")
        let allocatedLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Allocated in ZAR")).firstMatch
        XCTAssertTrue(scrollToSee(allocatedLine, in: app, limit: 10), "The period with frozen totals did not state its allocation. \(app.debugDescription)")
        let countedLine = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "from 3 records")).firstMatch
        XCTAssertTrue(scrollToSee(countedLine, in: app, limit: 10), "No total stated how many records it rests on. \(app.debugDescription)")

        // And the older periods say the totals are not recorded, which is not the same as zero.
        let notRecorded = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "totals are not recorded")).firstMatch
        XCTAssertTrue(scrollToSee(notRecorded, in: app, limit: 12), "The periods completed before totals were frozen did not say so. \(app.debugDescription)")

        // And the part that stops silence being read as zero.
        let notStated = app.staticTexts["Not stated for past periods"].firstMatch
        XCTAssertTrue(scrollToSee(notStated, in: app, limit: 12), "The screen did not say what a completed record cannot answer. \(app.debugDescription)")
        // The section now says where those totals come from and that a period completed before they
        // were frozen says so, which is what stops a missing figure being read as zero.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Income, expenses and allocations are stated only where the period froze them")).firstMatch.exists, "The not-stated section lost its income, expense and allocation sentence.")

        shot(app, "historical-summary-not-stated")
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func scrollToSee(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 6) -> Bool {
        scrollToFind(element, in: app, limit: limit)
    }

    @MainActor
    private func scrollToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 8) -> Bool {
        var scrolls = 0
        while !element.exists && scrolls < limit {
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
            scrolls += 1
        }
        return element.exists
    }
}
