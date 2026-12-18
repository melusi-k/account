import Foundation
import Security
import SwiftData

/// Where the passphrase for unattended backups lives (owner's decision, 18 Dec): in the Keychain, saved
/// at the moment he turns automatic backup on, and read only by the automatic path. Nothing runs with a
/// secret he did not type at the moment he opted in.
protocol AutomaticBackupPassphraseVault {
    func save(_ passphrase: String) throws
    func passphrase() -> String?
    func remove()
}

/// The Keychain-backed vault. Readable after the first unlock so a run at launch works, never synced to
/// another device, and not included in a backup of this device's Keychain.
struct KeychainAutomaticBackupPassphraseVault: AutomaticBackupPassphraseVault {
    var service = "com.melusi.account.automaticBackup"
    var account = "passphrase"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func save(_ passphrase: String) throws {
        let data = Data(passphrase.utf8)
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemDelete(baseQuery as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw AutomaticBackupError.keychain(status) }
    }

    func passphrase() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty
        else { return nil }
        return text
    }

    func remove() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

enum AutomaticBackupError: Error, Equatable {
    case keychain(OSStatus)
    case noPassphrase
}

/// The missing wiring behind the automatic-backup switch: something that flags a change, something that
/// runs the policy, and something that supplies the passphrase from the vault.
///
/// The change is flagged when the app comes to the foreground, which is the one moment that cannot be
/// missed however the store was written. The runner then compares the content checksum of what it would
/// write against the last successful backup and writes nothing when they match, so flagging broadly
/// never produces a duplicate file, and the 24-hour limit still holds.
@MainActor
enum AutomaticBackupCoordinator {
    struct Outcome: Equatable {
        var ran = false
        var result: AutomaticBackupOutcome?
        var state: BackupState
    }

    /// One check, as the app calls it at launch and whenever it returns to the foreground.
    static func runIfDue(
        defaults: UserDefaults,
        vault: AutomaticBackupPassphraseVault,
        context: ModelContext,
        store: ArchiveBackupStore,
        appVersion: String? = nil,
        now: Date = .now
    ) -> Outcome {
        var state = AutomaticBackupPreferences.state(in: defaults)
        let enabled = AutomaticBackupPreferences.isEnabled(in: defaults)
        guard enabled else { return Outcome(ran: false, result: nil, state: state) }

        // A session that reached the foreground may have written something. Marking it here is what
        // makes `pendingChanges` true; the checksum below is what stops a duplicate file.
        state.markChanged()
        guard let passphrase = vault.passphrase() else {
            AutomaticBackupPreferences.saveState(state, in: defaults)
            return Outcome(ran: false, result: .failed("no passphrase"), state: state)
        }
        let result = AutomaticBackupRunner.run(
            enabled: enabled,
            state: &state,
            context: context,
            defaults: defaults,
            store: store,
            passphrase: passphrase,
            appVersion: appVersion,
            now: now
        )
        AutomaticBackupPreferences.saveState(state, in: defaults)
        return Outcome(ran: true, result: result, state: state)
    }

    /// Turning the switch on: the passphrase is typed here, kept in the vault, and the preference is set
    /// only after the vault accepted it, so the switch can never be on without a secret behind it.
    static func enable(passphrase: String, confirm: String, vault: AutomaticBackupPassphraseVault,
                       defaults: UserDefaults) throws {
        let trimmed = passphrase
        guard !trimmed.isEmpty, trimmed == confirm else { throw AutomaticBackupError.noPassphrase }
        try vault.save(trimmed)
        AutomaticBackupPreferences.setEnabled(true, in: defaults)
    }

    /// Turning it off forgets the secret as well as the preference.
    static func disable(vault: AutomaticBackupPassphraseVault, defaults: UserDefaults) {
        vault.remove()
        AutomaticBackupPreferences.setEnabled(false, in: defaults)
    }
}
