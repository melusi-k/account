import Foundation

/// #437: automatic backup could be on with no passphrase behind it.
///
/// The preference and the Keychain vault are two places, and every build before #436 could set the
/// preference without ever asking for a passphrase: accepting the first-launch offer turned it on and
/// stored nothing. `AutomaticBackupCoordinator.runIfDue` then returns `.failed("no passphrase")` on every
/// launch and foreground return, and nothing tells the person, so the switch says backups are on while no
/// backup is ever written. If they delete the app in that state there is nothing to restore from.
///
/// #436 stops new installs entering it. This repairs the ones already in it: the state is not ambiguous -
/// a preference with no secret behind it cannot back anything up - so it is turned off, and the person is
/// told once, in plain words, with a route to the screen where they can set it up properly.
enum AutomaticBackupRepair {
    /// Set when the preference was repaired and the person has not been told yet. Removed when the notice
    /// has actually been shown, so a launch that never reaches the screen does not lose the message.
    static let noticePendingKey = "automaticBackupRepairNoticePending"

    /// Turns automatic backup off when it is on with nothing in the vault, and records that the person
    /// still has to be told. Returns whether it repaired anything, so a caller can tell "nothing to do"
    /// from "repaired" without reading the preference again.
    ///
    /// Nothing else is touched: no backup file is deleted, the recorded backup state stays as it is, and
    /// the deletion guidance is unchanged. Turning the preference off does not remove anything from the
    /// vault - there is nothing there by definition - so this cannot destroy a secret.
    @discardableResult
    static func repairIfNeeded(vault: AutomaticBackupPassphraseVault = KeychainAutomaticBackupPassphraseVault(),
                               defaults: UserDefaults = .standard,
                               isOverridden: (UserDefaults) -> Bool = isOverriddenByLaunchArgument) -> Bool {
        guard !isOverridden(defaults) else { return false }
        guard AutomaticBackupPreferences.isEnabled(in: defaults) else { return false }
        guard vault.passphrase() == nil else { return false }
        AutomaticBackupPreferences.setEnabled(false, in: defaults)
        defaults.set(true, forKey: noticePendingKey)
        return true
    }

    /// A launch argument is a harness overriding the preference, not a value the app wrote. It cannot be
    /// repaired either: writing the persistent value would not change what the app reads while the argument
    /// is there, so the repair would fire on every launch of that run. It is skipped instead.
    static func isOverriddenByLaunchArgument(_ defaults: UserDefaults = .standard) -> Bool {
        isOverridden(launchArguments: defaults.volatileDomain(forName: UserDefaults.argumentDomain))
    }

    /// The same check over a plain dictionary, so the rule can be tested without writing to the argument
    /// domain, which is process-wide.
    static func isOverridden(launchArguments: [String: Any]) -> Bool {
        launchArguments[AutomaticBackupPreferences.enabledKey] != nil
    }

    /// True when a repair happened and the person has not been told. Reading it does not consume it.
    static func noticeIsPending(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: noticePendingKey)
    }

    /// Called once the notice has been shown, whichever way it was dismissed.
    static func noticeWasShown(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: noticePendingKey)
    }

    /// What the notice says. It states what happened to the setting, and what would have happened if they
    /// had relied on it, without alarm and without detail they cannot act on.
    static let noticeTitle = String(localized: "Automatic backup was turned off")
    static let noticeMessage = String(
        localized: "Automatic backup was on, but no passphrase was saved on this device, so no backup could be written. It has been turned off. Set a passphrase to turn it back on."
    )
    static let noticeSettingsAction = String(localized: "Open Backup and restore")
    static let noticeDismissAction = String(localized: "Not now")
}
