import Foundation

/// What the walkthrough does about the note field's focus when the page is rebuilt.
///
/// The field is rebuilt whenever the page changes under it: an answer re-reads the entry list, a
/// saved note re-reads it, the field's disabled state flips when an entry gains its first answer,
/// and moving to another entry rebuilds the page with a different field. A rebuild takes the
/// keyboard away, and only some of those moments should give it back.
///
/// #197 is the case where it was not given back: on run 52512301257 the app wrote `note-focus-lost`
/// for `walkthrough.note` and never wrote a restore, and the field kept one character of what was
/// typed. The rule that decides now lives here, in one place, so it can be read and tested without
/// a simulator: the view asks, and does not decide for itself.
struct WalkthroughNoteFocus: Equatable {
    /// The rebuild that is about to happen.
    enum Rebuild {
        /// The page is re-read: a saved note, a dismissed sheet, the walkthrough opening.
        case reload
        /// The person tapped an answer, which writes and re-reads in one step.
        case answerTapped
    }

    /// The person put the caret in the field and has not moved to another entry since.
    private(set) var noteWantsFocus = false
    /// Whether the view last saw the field holding focus.
    private(set) var fieldHasFocus = false
    /// How many times this asked the view to put focus back. Read by the tests.
    private(set) var restoresRequested = 0
    /// Bumped when a restore is asked for and when the person moves to another entry. A restore
    /// queued with an older value is refused when it runs, so a move cancels work the view has
    /// already queued.
    private(set) var restoreEpoch = 0

    /// The field gained or lost focus.
    mutating func focusChanged(_ focused: Bool) {
        fieldHasFocus = focused
        if focused { noteWantsFocus = true }
    }

    /// The person moved to another entry, so this caret is not theirs to keep here.
    mutating func movedToAnotherEntry() {
        noteWantsFocus = false
        // Anything already queued was asked for by the entry the person has just left.
        restoreEpoch += 1
    }

    /// The page is about to be rebuilt under the keyboard. True means put focus back afterwards.
    ///
    /// A reload asks for the caret back while the person still wants it, whether or not the field
    /// happened to hold focus at that instant. The rule used to read the last observation instead
    /// of the person's intent, so the moment a rebuild dropped focus the page could never ask for
    /// it again - which is the state run 52512301257 ended in.
    mutating func pageWillRebuild(_ rebuild: Rebuild) -> Bool {
        switch rebuild {
        case .reload:
            guard noteWantsFocus else { return false }
        case .answerTapped:
            // The person's own hand left the field for a button. Putting the keyboard back under
            // that finger is not what they asked for, so this keeps the old rule.
            guard fieldHasFocus else { return false }
        }
        restoresRequested += 1
        restoreEpoch += 1
        return true
    }

    /// The handle for the restore asked for by the last `pageWillRebuild`. The view takes this when
    /// it queues the work and hands it back before putting focus on the field.
    var pendingRestoreToken: Int { restoreEpoch }

    /// Whether a restore queued with this token may still run.
    ///
    /// A move between entries bumps the epoch, so a restore queued before the move is refused
    /// rather than landing on the destination entry's field. The token makes a stale restore
    /// impossible; it does not make the order between the queued task and the view's own updates
    /// deterministic, which is why the Back and Next handlers also clear the intent before they
    /// save.
    func mayRestore(_ token: Int) -> Bool { token == restoreEpoch }
}
