import Foundation
import Testing
@testable import Account

/// Unit tests for the rules behind the backup and restore screens (S5-B2): form validation,
/// the automatic-backup preference and its persisted state, and the restore plan's defaults and
/// per-record choices.
@MainActor
struct BackupRestoreViewModelTests {
    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "backup-restore-vm-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    /// A stand-in for the Keychain vault, counting what the offer writes.
    private final class MemoryPassphraseVault: AutomaticBackupPassphraseVault {
        var stored: String?
        private(set) var saves = 0
        /// Set to make the vault refuse, the way a Keychain failure does.
        var failure: Error?
        func save(_ passphrase: String) throws {
            if let failure { throw failure }
            stored = passphrase
            saves += 1
        }
        func passphrase() -> String? { stored }
        func remove() { stored = nil }
    }

    // MARK: Automatic-backup preference

    @Test func automaticBackupDefaultsToOff() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
    }

    @Test func automaticBackupTogglePersists() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        AutomaticBackupPreferences.setEnabled(true, in: defaults)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == true)
        AutomaticBackupPreferences.setEnabled(false, in: defaults)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
    }

    @Test func backupStateRoundTripsThroughDefaults() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        var state = BackupState()
        #expect(AutomaticBackupPreferences.state(in: defaults) == state)
        state.markChanged()
        state.lastSuccessAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        state.lastContentChecksum = "abc123"
        AutomaticBackupPreferences.saveState(state, in: defaults)
        #expect(AutomaticBackupPreferences.state(in: defaults) == state)
    }

    @Test func corruptStoredStateFallsBackToEmpty() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        defaults.set(Data("not json".utf8), forKey: AutomaticBackupPreferences.stateKey)
        #expect(AutomaticBackupPreferences.state(in: defaults) == BackupState())
    }

    // MARK: Create-backup form

    @Test func encryptedBackupNeedsMatchingPassphraseAndAcknowledgement() {
        var form = CreateBackupForm()
        #expect(form.canCreate == false)
        form.passphrase = "correct horse"
        form.confirmPassphrase = "correct horse"
        #expect(form.canCreate == false, "The lost-passphrase warning must be acknowledged")
        form.acknowledgedLossRisk = true
        #expect(form.canCreate)
        form.confirmPassphrase = "different"
        #expect(form.canCreate == false)
        #expect(form.showsPassphraseMismatch)
    }

    @Test func emptyPassphraseCannotCreate() {
        var form = CreateBackupForm()
        form.acknowledgedLossRisk = true
        #expect(form.canCreate == false)
    }

    @Test func unencryptedBackupIsAnExplicitChoice() {
        var form = CreateBackupForm()
        form.useEncryption = false
        #expect(form.canCreate)
        #expect(form.protection == .none)
        #expect(form.showsPassphraseMismatch == false)
    }

    @Test func protectionCarriesPassphraseAndRecoveryKeyChoice() {
        var form = CreateBackupForm()
        form.passphrase = "pw"
        form.withRecoveryKey = true
        #expect(form.protection == .encrypted(passphrase: "pw", withRecoveryKey: true))
    }

    // MARK: Restore plan

    private func makePreview() -> ArchiveMergeSummary {
        var summary = ArchiveMergeSummary()
        summary.conflicts = [
            ArchiveConflict(kind: .commitment, itemID: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!, label: "Rent")
        ]
        summary.similarNames = [
            ArchiveConflict(kind: .category, itemID: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!, label: "Home")
        ]
        return summary
    }

    @Test func restorePlanDefaultsKeepLocalAndImportSimilar() {
        let preview = makePreview()
        let plan = RestorePlan(preview: preview)
        let conflictID = preview.conflicts[0].itemID
        let similarID = preview.similarNames[0].itemID
        #expect(plan.choice(for: conflictID) == .keepLocal)
        #expect(plan.skipsSimilar(similarID) == false)
        #expect(plan.settingsChoice == .keepLocal)
        #expect(plan.mode == .merge)
        if case .merge(let choices, let settings) = plan.restoreMode {
            #expect(choices.isEmpty)
            #expect(settings == .keepLocal)
        } else {
            Issue.record("Expected a merge mode")
        }
    }

    @Test func perRecordChoicesReachTheRestoreMode() {
        let preview = makePreview()
        var plan = RestorePlan(preview: preview)
        let conflictID = preview.conflicts[0].itemID
        let similarID = preview.similarNames[0].itemID
        plan.setChoice(.useImported, for: conflictID)
        plan.setChoice(.skipImported, for: similarID)
        plan.settingsChoice = .fillUnset
        guard case .merge(let choices, let settings) = plan.restoreMode else {
            Issue.record("Expected a merge mode")
            return
        }
        #expect(choices[conflictID] == .useImported)
        #expect(choices[similarID] == .skipImported)
        #expect(settings == .fillUnset)
    }

    @Test func replaceModeIgnoresChoices() {
        let preview = makePreview()
        var plan = RestorePlan(preview: preview)
        plan.mode = .replace
        plan.setChoice(.useImported, for: preview.conflicts[0].itemID)
        #expect(plan.restoreMode == .replace)
    }

    // MARK: Onboarding backup offer (AC-004)

    @Test func onboardingOfferDefaultsToOffWithNoAnswer() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        // A fresh install has not answered the offer, and finishing setup without
        // answering it leaves backup off: no implicit opt-in, no backup created.
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
    }

    @Test func decliningTheOfferLeavesBackupOffAndStoresNothing() throws {
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let vault = MemoryPassphraseVault()
        try OnboardingBackupOffer.apply(.later, vault: vault, defaults: defaults)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
        #expect(vault.stored == nil)
        #expect(vault.saves == 0)
        #expect(OnboardingBackupOffer.statusLine(isEnabled: false).contains("Settings"))
    }

    @Test func enablingTheOfferWithoutAMatchingPassphraseLeavesBackupOff() throws {
        // #432 AC-1, AC-2: accepting the offer asks for a passphrase and a confirmation first. An
        // empty passphrase, and a confirmation that does not match, throw and leave the preference
        // off with nothing stored, so the runner is never left with a switch on and no secret.
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let vault = MemoryPassphraseVault()

        #expect(throws: AutomaticBackupError.noPassphrase) {
            try OnboardingBackupOffer.apply(.enable, vault: vault, defaults: defaults)
        }
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
        #expect(vault.stored == nil)

        #expect(throws: AutomaticBackupError.noPassphrase) {
            try OnboardingBackupOffer.apply(.enable,
                                            passphrase: "correct horse battery",
                                            confirm: "correct horse batter",
                                            vault: vault,
                                            defaults: defaults)
        }
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
        #expect(vault.stored == nil)
        #expect(vault.saves == 0)
        // The offer's own status line must not claim a backup is on in this state.
        #expect(OnboardingBackupOffer.statusLine(isEnabled: false).contains("off"))
    }

    @Test func enablingTheOfferWithAMatchingPassphraseStoresItOnceAndTurnsBackupOn() throws {
        // #432 AC-3, AC-7, AC-8: the offer uses the enable path Settings uses, so one Keychain entry
        // backs both, the preference is set only after the vault accepted the passphrase, and the
        // passphrase never reaches UserDefaults.
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let vault = MemoryPassphraseVault()
        let passphrase = "correct horse battery"

        try OnboardingBackupOffer.apply(.enable,
                                        passphrase: passphrase,
                                        confirm: passphrase,
                                        vault: vault,
                                        defaults: defaults)

        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == true)
        #expect(vault.stored == passphrase)
        #expect(vault.saves == 1)
        #expect(OnboardingBackupOffer.statusLine(isEnabled: true).contains("on"))

        let persistedStrings = defaults.dictionaryRepresentation().values.compactMap { $0 as? String }
        #expect(persistedStrings.contains { $0.contains(passphrase) } == false)

        // The choice is the same preference the Settings toggle carries, so the two never disagree.
        AutomaticBackupPreferences.setEnabled(false, in: defaults)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
    }

    @Test func onboardingOfferStatesWhatBackupStoresAndTheDeletionRisk() {
        let explanation = OnboardingBackupOffer.explanation
        // What iCloud backup stores and where it lives (Decision 33).
        #expect(explanation.contains("commitments, accounts and settings"))
        #expect(explanation.contains("iCloud Drive"))
        // The deletion warning, told before the choice.
        #expect(explanation.contains("Deleting the app"))
        #expect(explanation.contains("may"))
        #expect(explanation.contains("lose"))
        // The later opt-in path is named.
        #expect(explanation.contains("Settings"))
        // The titles are affirmative actions; neither is a pre-selected state.
        #expect(OnboardingBackupOffer.enableTitle.contains("Turn on"))
        #expect(OnboardingBackupOffer.laterTitle.contains("later"))
    }

    // MARK: Copy

    @Test func lostPassphraseWarningIsPlain() {
        #expect(BackupSectionCopy.lostPassphraseWarning.contains("cannot be recovered"))
        #expect(BackupSectionCopy.iCloudUnavailable.contains("Files app"))
    }

    @Test func theScreenDescribesTheBuildNotTheDevice() {
        // The entitlement is missing, so iCloud is not a device problem and the copy must not say it is.
        #expect(BackupSectionCopy.iCloudUnavailable.contains("this build"))
        #expect(BackupSectionCopy.iCloudUnavailable.contains("Files app"))
        // The switch now has something behind it, and the copy says what an automatic backup costs:
        // a passphrase, once a day, only after something changed.
        #expect(BackupSectionCopy.automaticBackupFooter.contains("passphrase"))
        #expect(BackupSectionCopy.automaticBackupFooter.contains("one automatic backup a day"))
    }

    @Test func deletionWarningIsPlainAndInspectable() {
        // AC-004: the backup/deletion guidance is inspectable after onboarding.
        #expect(BackupSectionCopy.deletionWarning.contains("Deleting the app removes its data"))
        #expect(BackupSectionCopy.deletionWarning.contains("backup or export"))
        #expect(BackupSectionCopy.deletionWarning.contains("may be lost"))
    }

    @Test func aKeychainFailureIsNotReportedAsAMismatch() throws {
        // #432: matching passphrases that the Keychain refuses must not come back as "they do not
        // match", which would send the person to fix input that is already right.
        let (defaults, cleanup) = try makeDefaults()
        defer { cleanup() }
        let vault = MemoryPassphraseVault()
        vault.failure = AutomaticBackupError.keychain(-34018)

        #expect(throws: AutomaticBackupError.keychain(-34018)) {
            try OnboardingBackupOffer.apply(.enable,
                                            passphrase: "correct horse battery",
                                            confirm: "correct horse battery",
                                            vault: vault,
                                            defaults: defaults)
        }
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
        #expect(vault.stored == nil)
        #expect(OnboardingBackupOffer.message(for: AutomaticBackupError.noPassphrase)
                == OnboardingBackupOffer.passphraseMismatchMessage)
        #expect(OnboardingBackupOffer.message(for: AutomaticBackupError.keychain(-34018))
                == OnboardingBackupOffer.passphraseStorageFailureMessage)
        #expect(OnboardingBackupOffer.passphraseStorageFailureMessage
                != OnboardingBackupOffer.passphraseMismatchMessage)
    }
    @Test func theSettingsSheetSaysAStorageFailureInItsOwnWords() {
        // The Settings sheet answered every failure with the mismatch line, so a Keychain that refused
        // the save told the person to fix a passphrase that was already right. A save that did not
        // happen now says so, and a passphrase that really does not match still says that.
        #expect(BackupSectionCopy.refusalMessage(for: AutomaticBackupError.keychain(-34018))
                == BackupSectionCopy.passphraseStorageFailureMessage)
        #expect(BackupSectionCopy.refusalMessage(for: AutomaticBackupError.noPassphrase)
                == BackupSectionCopy.passphraseMismatchMessage)
        #expect(BackupSectionCopy.refusalMessage(for: AutomaticBackupError.keychain(-34018))
                != BackupSectionCopy.refusalMessage(for: AutomaticBackupError.noPassphrase))
        #expect(BackupSectionCopy.passphraseStorageFailureMessage
                != BackupSectionCopy.passphraseMismatchMessage)
    }

}
