import Foundation
import Testing
@testable import Account

/// #437: automatic backup could be on with no passphrase behind it, and nothing said so. The switch read
/// "on", the coordinator failed with "no passphrase" on every launch, and no backup was ever written.
///
/// These prove the repair: the preference is turned off when the vault is empty, the person is told once
/// and only once, and a preference that is off, or that has a passphrase behind it, is left alone.
@MainActor
struct AutomaticBackupRepairTests {
    private final class MemoryVault: AutomaticBackupPassphraseVault {
        var stored: String?
        func save(_ passphrase: String) throws { stored = passphrase }
        func passphrase() -> String? { stored }
        func remove() { stored = nil }
    }

    private func freshDefaults() throws -> (UserDefaults, String) {
        let name = "backup-repair-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    /// AC-1 and AC-4: on with nothing in the vault is turned off, and the person is told.
    @Test func turnsOffAnOrphanPreferenceAndRecordsTheNotice() throws {
        let (defaults, name) = try freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutomaticBackupPreferences.setEnabled(true, in: defaults)

        let repaired = AutomaticBackupRepair.repairIfNeeded(vault: MemoryVault(), defaults: defaults)

        #expect(repaired)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
        #expect(AutomaticBackupRepair.noticeIsPending(in: defaults))
    }

    /// AC-3: the notice is shown once. After it has been seen, the next launch repairs nothing and says
    /// nothing.
    @Test func theNoticeIsShownOnceAndNotAgain() throws {
        let (defaults, name) = try freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutomaticBackupPreferences.setEnabled(true, in: defaults)
        _ = AutomaticBackupRepair.repairIfNeeded(vault: MemoryVault(), defaults: defaults)

        AutomaticBackupRepair.noticeWasShown(in: defaults)

        #expect(AutomaticBackupRepair.noticeIsPending(in: defaults) == false)
        #expect(AutomaticBackupRepair.repairIfNeeded(vault: MemoryVault(), defaults: defaults) == false)
        #expect(AutomaticBackupRepair.noticeIsPending(in: defaults) == false)
    }

    /// AC-2: a preference with a passphrase behind it is a working backup, so it is not touched and there
    /// is nothing to say.
    @Test func leavesAWorkingPreferenceAlone() throws {
        let (defaults, name) = try freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutomaticBackupPreferences.setEnabled(true, in: defaults)
        let vault = MemoryVault()
        try vault.save("correct horse battery staple")

        let repaired = AutomaticBackupRepair.repairIfNeeded(vault: vault, defaults: defaults)

        #expect(repaired == false)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults))
        #expect(AutomaticBackupRepair.noticeIsPending(in: defaults) == false)
        #expect(vault.stored == "correct horse battery staple")
    }

    /// AC-2: automatic backup that is already off is not a fault, so nothing changes and nothing is said.
    @Test func leavesTheOffPreferenceAlone() throws {
        let (defaults, name) = try freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutomaticBackupPreferences.setEnabled(false, in: defaults)

        let repaired = AutomaticBackupRepair.repairIfNeeded(vault: MemoryVault(), defaults: defaults)

        #expect(repaired == false)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults) == false)
        #expect(AutomaticBackupRepair.noticeIsPending(in: defaults) == false)
    }

    /// A launch argument is not the app's own state: it wins over anything the app writes, so a repair
    /// would fire on every launch of that run and never stick. The repair stays out of the way.
    ///
    /// The override is passed in rather than written to the argument domain: that domain is process-wide,
    /// so a test that set it would change what every other test in the run reads, and the whole suite
    /// would see automatic backup on. That is exactly what happened on the first attempt at this branch.
    @Test func ignoresAPreferenceSetByLaunchArgument() throws {
        let (defaults, name) = try freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutomaticBackupPreferences.setEnabled(true, in: defaults)

        let repaired = AutomaticBackupRepair.repairIfNeeded(vault: MemoryVault(), defaults: defaults,
                                                            isOverridden: { _ in true })

        #expect(repaired == false)
        #expect(AutomaticBackupPreferences.isEnabled(in: defaults))
        #expect(AutomaticBackupRepair.noticeIsPending(in: defaults) == false)
    }

    /// The check itself: an argument for the preference is an override, anything else is not. It is tested
    /// through the dictionary form because writing to the argument domain would change what every other
    /// test in the run reads.
    @Test func recognisesTheLaunchArgumentForThePreference() {
        #expect(AutomaticBackupRepair.isOverridden(launchArguments:
            [AutomaticBackupPreferences.enabledKey: true]))
        #expect(AutomaticBackupRepair.isOverridden(launchArguments: ["hasCompletedFirstLaunchSetup": false]) == false)
        #expect(AutomaticBackupRepair.isOverridden(launchArguments: [:]) == false)
    }

    /// AC-5: the repair touches the one preference it is about. The recorded backup state, which is what
    /// the Settings screen shows about the last attempt, and unrelated preferences stay as they were.
    @Test func touchesNothingElse() throws {
        let (defaults, name) = try freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        AutomaticBackupPreferences.setEnabled(true, in: defaults)
        var state = BackupState()
        state.pendingChanges = true
        state.lastFailureAt = Date(timeIntervalSince1970: 1_700_000_000)
        state.lastSuccessAt = Date(timeIntervalSince1970: 1_600_000_000)
        state.lastContentChecksum = "abc123"
        AutomaticBackupPreferences.saveState(state, in: defaults)
        defaults.set(3, forKey: "accountingDay")

        _ = AutomaticBackupRepair.repairIfNeeded(vault: MemoryVault(), defaults: defaults)

        #expect(AutomaticBackupPreferences.state(in: defaults) == state)
        #expect(defaults.integer(forKey: "accountingDay") == 3)
    }

    /// The message has to be plain enough to act on: it says what was turned off and why, and it does not
    /// claim a backup exists.
    @Test func theNoticeSaysWhatHappenedAndWhy() {
        #expect(AutomaticBackupRepair.noticeMessage.contains("turned off"))
        #expect(AutomaticBackupRepair.noticeMessage.contains("no backup could be written"))
        #expect(AutomaticBackupRepair.noticeSettingsAction == "Open Backup and restore")
    }
}
