import XCTest
@testable import Account

/// The rule that decides whether a rebuild of the walkthrough page gives the note field its focus
/// back. These tests stand in for a simulator tour: they drive the events the view sees, in the
/// order a run recorded them.
final class WalkthroughNoteFocusTests: XCTestCase {
    // MARK: Today's rule, stated so the change to it is visible

    func testARebuildWhileTheFieldStillHasFocusAsksForItBack() {
        var focus = WalkthroughNoteFocus()
        focus.focusChanged(true)
        XCTAssertTrue(focus.pageWillRebuild(.reload), "A reload under the keyboard must give focus back.")
        XCTAssertEqual(focus.restoresRequested, 1)
    }

    func testARebuildWithNoFocusEverGainedAsksForNothing() {
        var focus = WalkthroughNoteFocus()
        XCTAssertFalse(focus.pageWillRebuild(.reload))
        XCTAssertEqual(focus.restoresRequested, 0)
    }

    // MARK: The invariant the failing run needs

    /// Run 52512301257 recorded `note-focus-gained`, then `note-focus-lost` eighteen seconds later
    /// with no `reload-entries` after it, and the field kept one character. Nothing asked for the
    /// focus back, because nothing rebuilt the page afterwards - and when a rebuild did come, the
    /// rule only looked at whether the field still had focus, which it no longer did.
    ///
    /// This is the invariant: a loss the person did not ask for must not turn the page into one
    /// that never gets focus back.
    func testARebuildAfterAnUnexpectedFocusLossStillAsksForFocusBack() {
        var focus = WalkthroughNoteFocus()
        focus.focusChanged(true)
        focus.focusChanged(false)
        XCTAssertTrue(
            focus.pageWillRebuild(.reload),
            "The field lost focus without the person moving away, so a rebuild must ask for it back."
        )
        XCTAssertEqual(focus.restoresRequested, 1)
    }

    /// The other side of it: a person who moved to another entry is not typing in this one any
    /// more, so no rebuild may pull the keyboard back to it.
    func testMovingToAnotherEntryDoesNotAskForFocusBack() {
        var focus = WalkthroughNoteFocus()
        focus.focusChanged(true)
        focus.movedToAnotherEntry()
        XCTAssertFalse(focus.pageWillRebuild(.reload))
        XCTAssertEqual(focus.restoresRequested, 0)
    }

    /// An answer tap is the person's own hand leaving the field. Restoring there would put the
    /// keyboard back under a finger that has just pressed a button, so it keeps today's rule.
    func testAnAnswerTapWithTheFieldAlreadyLosingFocusAsksForNothing() {
        var focus = WalkthroughNoteFocus()
        focus.focusChanged(true)
        focus.focusChanged(false)
        XCTAssertFalse(focus.pageWillRebuild(.answerTapped))
        XCTAssertEqual(focus.restoresRequested, 0)
    }
}
