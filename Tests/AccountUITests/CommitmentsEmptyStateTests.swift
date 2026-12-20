import XCTest

/// #319/#284: the empty Commitments screen must not put the setup checklist and the empty state in
/// the same space.
///
/// The fault: the empty state was an overlay on the List. With no commitments the List still holds the
/// setup checklist, so the overlay drew "No commitments yet" straight over the card, with "Not now" on
/// the same line and the description running through the card's bottom edge. An overlay cannot be
/// fixed by making it smaller; it has to stop being an overlay, and then something has to check the
/// rectangles, because that is the only way this class of fault is visible to a machine.
///
/// Two tests: one at the default text size where both are on screen at once, and one at an
/// accessibility text size, which is the size the owner's phone was set to when he photographed it.
/// The second attaches the screenshot, so the fix is proved by a picture of the empty state rather
/// than by a run that merely went green.
final class CommitmentsEmptyStateTests: XCTestCase {
    @MainActor
    private func launch(atTextSize size: String?) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        var arguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "commitments-empty-\(UUID().uuidString)"
        ]
        if let size {
            arguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        app.launchArguments = arguments
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 90), "The first-launch screen never appeared.")
        let saveAndStart = app.buttons["Save and start"]
        XCTAssertTrue(scrollToFind(saveAndStart, in: app), "The Save and start button was never reached.")
        saveAndStart.tap()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 30), "The Commitments tab never appeared.")
        return app
    }

    @MainActor
    func testTheEmptyStateSitsBelowTheChecklistAtTheDefaultTextSize() throws {
        let app = launch(atTextSize: nil)

        let checklist = app.otherElements["SetupChecklist"].firstMatch
        XCTAssertTrue(checklist.waitForExistence(timeout: 30), "The setup checklist was not on the empty Commitments screen. \(app.debugDescription)")

        let emptyState = app.otherElements["CommitmentsEmptyState"].firstMatch
        XCTAssertTrue(emptyState.waitForExistence(timeout: 30), "The empty state was not on the empty Commitments screen. \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["No commitments yet"].exists, "The empty state lost its title.")

        assertNoOverlap(checklist: checklist, emptyState: emptyState, app: app)
    }

    @MainActor
    func testTheEmptyStateDoesNotOverlapTheChecklistAtAnAccessibilityTextSize() throws {
        // The size the owner photographed: large enough that the checklist's own rows wrap.
        let app = launch(atTextSize: "UICTContentSizeCategoryAccessibilityL")

        let checklist = app.otherElements["SetupChecklist"].firstMatch
        XCTAssertTrue(checklist.waitForExistence(timeout: 30), "The setup checklist was not on the empty Commitments screen. \(app.debugDescription)")
        let checklistFrameAtTop = checklist.frame

        let emptyState = app.otherElements["CommitmentsEmptyState"].firstMatch
        XCTAssertTrue(scrollToFind(emptyState, in: app), "The empty state was never reached by scrolling. \(app.debugDescription)")

        // Two photographs, because at this size the checklist is taller than the screen and one
        // image cannot show both the card's bottom edge and the whole empty state. The first shows
        // where the card ends and that the empty state begins below it; the second scrolls once more
        // so the empty state is on screen whole, title, sentence and button together.
        let boundary = XCTAttachment(screenshot: app.screenshot())
        boundary.name = "commitments-empty-accessibility-text-top"
        boundary.lifetime = .keepAlways
        add(boundary)

        app.swipeUp()
        let whole = XCTAttachment(screenshot: app.screenshot())
        whole.name = "commitments-empty-accessibility-text-whole"
        whole.lifetime = .keepAlways
        add(whole)

        // After scrolling, the checklist may have left the screen. That is not a pass by itself: the
        // check is that the two never share a rectangle, so a checklist still on screen has to be
        // clear of the empty state, and one that has scrolled away is checked against where it was.
        if checklist.exists {
            assertNoOverlap(checklist: checklist, emptyState: emptyState, app: app)
        } else {
            XCTAssertLessThanOrEqual(
                checklistFrameAtTop.maxY, emptyState.frame.minY,
                "The empty state starts above where the checklist ended, so the two share space."
            )
        }
    }

    /// The assertion the fault would have failed: two things cannot be in the same place, and the
    /// empty state cannot begin before the checklist ends.
    @MainActor
    private func assertNoOverlap(checklist: XCUIElement, emptyState: XCUIElement, app: XCUIApplication) {
        let checklistFrame = checklist.frame
        let emptyFrame = emptyState.frame
        XCTAssertFalse(
            checklistFrame.intersects(emptyFrame),
            "The setup checklist \(checklistFrame) and the empty state \(emptyFrame) intersect: the empty state is drawn over the card. \(app.debugDescription)"
        )
        XCTAssertGreaterThanOrEqual(
            emptyFrame.minY, checklistFrame.maxY,
            "The empty state begins at \(emptyFrame.minY), above the end of the checklist at \(checklistFrame.maxY)."
        )
    }

    @MainActor
    private func scrollToFind(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 15) -> Bool {
        var scrolls = 0
        while !(element.exists && element.isHittable) && scrolls < limit {
            let list = app.collectionViews.firstMatch
            if list.exists { list.swipeUp() } else { app.swipeUp() }
            scrolls += 1
        }
        return element.exists
    }
}
