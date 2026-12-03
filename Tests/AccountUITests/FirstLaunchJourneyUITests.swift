import XCTest

/// Stage 2 verification work package: the first critical UI journey. A fresh
/// install shows the first-launch setup, finishing it reaches the main tabs, and
/// the setup does not return on the next launch.
final class FirstLaunchJourneyUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFirstLaunchSetupCompletesAndDoesNotReturnOnRelaunch() throws {
        let app = XCUIApplication()
        // UI test classes share one installed app and run alphabetically, so an
        // earlier journey may already have finished setup. Force the completion
        // flag off for this launch only to get a deterministic fresh-install state.
        app.launchArguments = ["-hasCompletedFirstLaunchSetup", "NO"]
        app.launch()

        // Fresh install: the setup sheet is up and offers the save action. The
        // form grew with the Stage 3 reminder section, so the save action can start
        // below the fold; scroll until it is on screen (its cell only exists in the
        // accessibility tree while rendered).
        let saveButton = app.buttons["Save and start"]
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 15))
        var scrolls = 0
        while !saveButton.exists && scrolls < 6 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(saveButton.waitForExistence(timeout: 15))

        saveButton.tap()

        // Setup completes into the main tabs.
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["Account"].exists)
        XCTAssertTrue(app.tabBars.buttons["Settings"].exists)

        // Relaunch: the setup does not come back.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Commitments"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Save and start"].waitForExistence(timeout: 3))
    }
}
