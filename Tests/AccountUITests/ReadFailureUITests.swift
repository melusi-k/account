import XCTest

/// #393: a read that fails says so, and a screen with nothing in it still says that instead.
///
/// Two tests, because the whole point of the issue is that these two states must not look the same.
/// The failure is driven through the store read itself with `-uiTestFailRead past-accounts`, which
/// arms one read and nothing else, so what the test sees is the screen's own failed state and not a
/// stand-in for it.
final class ReadFailureUITests: XCTestCase {
    @MainActor
    private func launch(armingFault armedRead: String?) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        var arguments = [
            "-hasCompletedFirstLaunchSetup", "NO",
            "-automaticBackupEnabled", "NO",
            "-uiTestStoreName", "read-failure-\(UUID().uuidString)"
        ]
        if let armedRead {
            arguments += ["-uiTestFailRead", armedRead]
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
    private func openPastAccounts(in app: XCUIApplication) {
        let accountTab = app.tabBars.buttons["Account"]
        XCTAssertTrue(accountTab.waitForExistence(timeout: 30), "The Account tab never appeared.")
        accountTab.tap()

        let pastAccounts = app.buttons["Past accounts"].firstMatch
        XCTAssertTrue(scrollToFind(pastAccounts, in: app), "The Past accounts row was never reached on the Account screen. \(app.debugDescription)")
        pastAccounts.tap()
        XCTAssertTrue(app.navigationBars["Past accounts"].waitForExistence(timeout: 30), "Past accounts never opened.")
    }

    @MainActor
    func testAPastAccountsReadThatFailsSaysSoAndOffersToReadAgain() throws {
        let app = launch(armingFault: "past-accounts")
        openPastAccounts(in: app)

        XCTAssertTrue(
            app.staticTexts["Past accounts could not be loaded."].waitForExistence(timeout: 30),
            "A failed read was not reported on Past accounts. \(app.debugDescription)"
        )
        XCTAssertTrue(app.buttons["Try again"].exists, "The failed state offered no way to read again.")
        // The empty copy belongs to a store with nothing in it, not to a read that failed.
        XCTAssertFalse(
            app.staticTexts["No past accounts"].exists,
            "A failed read was shown as an empty Past accounts list. \(app.debugDescription)"
        )
    }

    @MainActor
    func testAnEmptyPastAccountsStillShowsItsOwnCopyAndNoFailure() throws {
        let app = launch(armingFault: nil)
        openPastAccounts(in: app)

        XCTAssertTrue(
            app.staticTexts["No past accounts"].waitForExistence(timeout: 30),
            "An empty Past accounts list lost its own copy. \(app.debugDescription)"
        )
        XCTAssertFalse(
            app.staticTexts["Past accounts could not be loaded."].exists,
            "An empty store was reported as a failed read. \(app.debugDescription)"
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
        return element.exists && element.isHittable
    }
}
