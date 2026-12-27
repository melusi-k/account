import Foundation
import Security
import Testing
@testable import Account

/// Whether this environment can hold a passphrase at all.
///
/// Both walks that turn automatic backup on end with it still off, and neither can say why from the
/// screen: the Settings sheet answers every failure with "the two passphrases must match", and the
/// onboarding offer goes through the same vault. Nothing else in the app touches the Keychain, so a
/// device or simulator that refuses to store a passphrase would leave every backup test looking like a
/// product fault. This asks the real vault directly, in the same process the app runs in, and reports
/// the OSStatus it gets back.
///
/// It is a probe, not a rule: a failure here says the environment cannot hold a passphrase, and proves
/// nothing about the backup code either way.
struct KeychainPassphraseVaultTests {
    @Test
    func theKeychainAcceptsAPassphrase() {
        var vault = KeychainAutomaticBackupPassphraseVault()
        // A service of its own, so this never reads, overwrites or removes the passphrase the app
        // itself stored on this device.
        vault.service = "com.melusi.account.automaticBackup.tests"
        vault.remove()
        defer { vault.remove() }

        do {
            try vault.save("correct horse battery")
        } catch AutomaticBackupError.keychain(let status) {
            Issue.record("""
                The Keychain refused the passphrase with OSStatus \(status). \
                Nothing about the backup code is proven by this: a save that cannot happen here cannot \
                turn the preference on, in Settings or in the onboarding offer.
                """)
            return
        } catch {
            Issue.record("The vault threw \(error), which is not a Keychain status.")
            return
        }

        #expect(
            vault.passphrase() == "correct horse battery",
            "The Keychain accepted the passphrase and then did not give it back."
        )
    }
}
