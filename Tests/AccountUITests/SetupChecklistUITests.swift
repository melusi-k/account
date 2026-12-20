import XCTest

/// #284 — the first-week setup checklist on Commitments.
///
/// These cover the surfaces the decision layer cannot: that a first-week install actually sees the
/// guide at the top of Commitments, that "Not now" hides it without completing anything, that the
/// list-options entry brings it back, and that an existing install never sees it at all.
final class SetupChecklistUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(cohort: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedFirstLaunchSetup", "YES",
            "-automaticBackupEnabled", "NO",
            cohort
        ]
        app.launch()
        return app
    }

    @MainActor
    func testAFreshInstallSeesTheChecklistAndCanPutItAwayAndBringItBack() throws {
        let app = launch(cohort: "-uiTestSetupChecklistFresh")

        // SETUP-06: the guide sits on Commitments without blocking it.
        let header = app.staticTexts["Set up your commitments"]
        XCTAssertTrue(
            header.waitForExistence(timeout: 20),
            "The checklist did not appear on Commitments. \(app.debugDescription)"
        )
        XCTAssertTrue(
            app.buttons["SetupChecklistAddCommitments"].exists,
            "The add-commitments row is missing. \(app.debugDescription)"
        )
        // SETUP-13: the household row is informational and disabled until FIN-15.
        let household = app.buttons["SetupChecklistHousehold"]
        XCTAssertTrue(household.exists, "The household row is missing. \(app.debugDescription)")
        XCTAssertFalse(household.isEnabled, "The household row should be disabled before FIN-15.")

        // The Add toolbar action is still there: the guide is subordinate to it.
        XCTAssertTrue(app.buttons["AddCommitmentToolbar"].exists)

        // SETUP-15: "Not now" hides the guide without completing a task.
        app.buttons["SetupChecklistNotNow"].tap()
        XCTAssertFalse(
            header.waitForExistence(timeout: 5),
            "The checklist stayed on screen after Not now. \(app.debugDescription)"
        )

        // SETUP-15: the explicit entry in the list-options menu brings it back.
        // The list-options control is a menu, so query it by identifier rather than by button type.
        let options = app.descendants(matching: .any)["CommitmentsListOptions"].firstMatch
        XCTAssertTrue(
            options.waitForExistence(timeout: 10),
            "The list-options control is missing. \(app.debugDescription)"
        )
        options.tap()
        let reopen = app.buttons["SetupChecklistReopen"]
        XCTAssertTrue(
            reopen.waitForExistence(timeout: 10),
            "The Setup checklist entry is missing from the list options. \(app.debugDescription)"
        )
        reopen.tap()
        XCTAssertTrue(
            header.waitForExistence(timeout: 10),
            "Reopening did not show the checklist again. \(app.debugDescription)"
        )
    }

    @MainActor
    func testAnExistingInstallNeverSeesTheChecklist() throws {
        let app = launch(cohort: "-uiTestSetupChecklistExisting")

        // Commitments is the first tab, so this waits for the app to be usable before asserting absence.
        XCTAssertTrue(
            app.buttons["AddCommitmentToolbar"].waitForExistence(timeout: 20),
            "Commitments did not appear. \(app.debugDescription)"
        )
        XCTAssertFalse(
            app.staticTexts["Set up your commitments"].exists,
            "An existing install was shown the first-week checklist. \(app.debugDescription)"
        )
    }
}
