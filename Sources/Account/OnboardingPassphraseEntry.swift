import Foundation

/// The onboarding offer's two passphrase fields and the refusal line under them.
///
/// A refusal describes the text that was submitted, so it has to retire the moment either field changes.
/// It used to stay on screen while the person typed the matching passphrase, telling someone who was
/// correcting the mistake that they were still wrong (#447).
struct OnboardingPassphraseEntry: Equatable {
    var passphrase = ""
    var confirm = ""
    private(set) var refusal: String?

    /// Records what the offer said about the submitted text, or nil when it accepted it.
    mutating func record(refusal: String?) {
        self.refusal = refusal
    }

    /// Any change to either field retires the refusal: it was about the old text, and the check has not
    /// been re-run against the new text.
    mutating func textDidChange() {
        refusal = nil
    }
}
