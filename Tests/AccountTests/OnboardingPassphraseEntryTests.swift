import Testing
@testable import Account

/// #447: the refusal under the passphrase fields describes the text that was submitted, so it retires the
/// moment either field changes. It used to stay on screen while the person typed the matching passphrase.
///
/// The rule itself is trivial; the point of keeping it in a value type is that the view has somewhere to
/// put it and the walk can prove the wiring, which `FirstLaunchBackupPassphraseUITests` does.
struct OnboardingPassphraseEntryTests {
    private let refusal = "The two passphrases must match and neither can be empty."

    @Test func theRefusalClearsWhenThePassphraseChanges() {
        var entry = OnboardingPassphraseEntry()
        entry.record(refusal: refusal)
        entry.passphrase = "correct horse battery"
        entry.textDidChange()
        #expect(entry.refusal == nil)
    }

    @Test func theRefusalClearsWhenTheConfirmationChanges() {
        var entry = OnboardingPassphraseEntry()
        entry.record(refusal: refusal)
        entry.confirm = "correct horse battery"
        entry.textDidChange()
        #expect(entry.refusal == nil)
    }

    @Test func theRefusalStaysWhileNothingChanges() {
        var entry = OnboardingPassphraseEntry()
        entry.record(refusal: refusal)
        #expect(entry.refusal == refusal)
    }

    @Test func acceptingTheOfferLeavesNoRefusal() {
        var entry = OnboardingPassphraseEntry()
        entry.record(refusal: refusal)
        entry.record(refusal: nil)
        #expect(entry.refusal == nil)
    }
}
