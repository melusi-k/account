import Foundation

/// Unit-testable logic behind the backup and restore Settings screens (S5-B2). The views keep
/// no rules of their own; every decision a test can reach lives here.

/// The fixed user-facing wording for the backup section. Kept in one place so the screens and
/// the tests agree on it.
enum BackupSectionCopy {
    /// Shown next to the passphrase field and required to be acknowledged before an encrypted
    /// backup can be created (product call 5: the UI states the consequence plainly).
    static let lostPassphraseWarning =
        "If you lose this passphrase, the backup cannot be recovered. There is no reset and no other way in."
    /// The refusal shown under the passphrase fields. The two passphrases must match and neither can
    /// be empty, so there is something for the person to fix.
    ///
    /// Both refusals are computed strings rather than plain view literals, so SwiftUI's literal
    /// extraction cannot see them: they carry their own key, the whole sentence, as AGENTS.md requires
    /// of error reasons.
    static let passphraseMismatchMessage = String(
        localized: "The two passphrases must match and neither can be empty."
    )
    /// A Keychain failure is not a validation error: the passphrases may have matched perfectly, so the
    /// person must not be sent back to fix something that is not wrong. Shown instead of the line above.
    static let passphraseStorageFailureMessage = String(
        localized: "The passphrase could not be saved to this device's Keychain, so automatic backup stays off."
    )
    /// Which of the two a failure is shown in. Input to fix is the person's to correct; anything else
    /// is the save not happening, and saying "they do not match" there would be a lie about their input.
    static func refusalMessage(for error: Error) -> String {
        if let automaticBackupError = error as? AutomaticBackupError, automaticBackupError == .noPassphrase {
            return passphraseMismatchMessage
        }
        return passphraseStorageFailureMessage
    }

    /// Shown when iCloud Drive is not available. Plain wording, per the S5-B2 decision: the
    /// Files app is the working path and iCloud is shown only when it is actually available.
    static let iCloudUnavailable =
        "iCloud backup is not available in this build yet. You can still save and open backup files with the Files app."
    static let automaticBackupFooter =
        "When on, account makes at most one automatic backup a day, only after something changed, and keeps daily backups for a week plus weekly ones for a month. An automatic backup always uses a passphrase."
    /// The deletion guidance (Decision 33, AC-004): stated during onboarding and inspectable
    /// here afterwards. It says plainly what deleting the app means for the data.
    static let deletionWarning =
        "Deleting the app removes its data from this device. Without a usable backup or export, that data may be lost."
}

/// The first-launch backup offer (AC-004, Decisions 33–35, 91, 93). Onboarding offers
/// automatic backup once, with the deletion guidance next to it. The choice is an
/// affirmative opt-in: nothing is pre-selected, finishing setup without answering leaves
/// backup off, and no backup file is created during onboarding either way — enabling only
/// sets the same preference the Settings toggle carries, and the automatic runner takes it
/// from there. Declining leaves local use and explicit export untouched, and the offer's
/// guidance stays inspectable under Settings > Backup and restore.
enum OnboardingBackupOffer {
    enum Choice: Equatable {
        case enable
        case later
    }

    /// What the offer tells the user before they choose: what a backup holds, where it is
    /// stored, and what deleting the app without one means (Decision 33).
    static let explanation =
        "account can keep an automatic backup of your commitments, accounts and settings. " +
        "A backup is an encrypted file you control, stored in iCloud Drive when it is available " +
        "and on this device otherwise. Deleting the app without a usable backup or export may " +
        "lose your data. You can change this any time in Settings."

    static let enableTitle = "Turn on automatic backup"
    static let laterTitle = "Set up later in Settings"

    /// The passphrase step the offer asks for before it turns anything on (AC-1). It is the same
    /// passphrase Settings asks for, kept in the same Keychain entry (AC-3).
    static let passphrasePrompt = "Passphrase"
    static let confirmPrompt = "Repeat passphrase"
    static let passphraseConfirmTitle = "Turn on backup"
    /// The wording is not written here. It lives with the rest of the backup copy in
    /// `BackupSectionCopy`, which the Settings sheet already uses, so one place decides it rather than
    /// two that happen to agree today (#452, #432).
    static var passphraseMismatchMessage: String { BackupSectionCopy.passphraseMismatchMessage }
    /// Why the offer asks at all, in the same terms Settings uses. One sentence, catalogued whole, so a
    /// translator can reorder it rather than being handed two fragments.
    static let passphraseFooter =
        "An automatic backup always uses a passphrase. It is kept in this device's Keychain so the daily backup can run without asking, and it is removed if you turn automatic backup off."
    /// A Keychain failure is not a validation error: the passphrases may have matched perfectly, so the
    /// person must not be sent back to fix something that is not wrong.
    static var passphraseStorageFailureMessage: String { BackupSectionCopy.passphraseStorageFailureMessage }

    /// Applies the user's choice to the shared preference. `.later` is an explicit decline: it
    /// leaves the preference off (it defaults off) and stores nothing, so no backup is ever created.
    ///
    /// `.enable` goes through `AutomaticBackupCoordinator.enable`, the same path Settings uses, so
    /// the preference is set only after the vault accepted a passphrase (AC-1, AC-2, AC-3). Turning
    /// the preference on by itself was the bug: the runner guards on `vault.passphrase()`, so a
    /// switch with no secret behind it meant no backup was ever written, while the offer said one was
    /// on (#432).
    @MainActor
    static func apply(_ choice: Choice,
                      passphrase: String = "",
                      confirm: String = "",
                      vault: AutomaticBackupPassphraseVault,
                      defaults: UserDefaults) throws {
        switch choice {
        case .later:
            AutomaticBackupPreferences.setEnabled(false, in: defaults)
        case .enable:
            try AutomaticBackupCoordinator.enable(
                passphrase: passphrase,
                confirm: confirm,
                vault: vault,
                defaults: defaults
            )
        }
    }

    /// What the offer says when it refuses. Empty and mismatched passphrases are the person's input to
    /// fix; anything else is a storage failure and says so.
    static func message(for error: Error) -> String {
        BackupSectionCopy.refusalMessage(for: error)
    }

    /// The one-line state the offer collapses to once answered.
    static func statusLine(isEnabled: Bool) -> String {
        isEnabled
            ? "Automatic backup is on."
            : "Backup stays off. You can turn it on any time in Settings."
    }
}

/// Backup store locations. iCloud Drive is optional; the Files app (the on-device store plus
/// save/open panels) always works, including in a sideloaded build with no iCloud entitlement.
enum BackupStoreLocations {
    /// The on-device backup folder, visible to the user through save/open panels.
    static func localStore(fileManager: FileManager = .default) -> ArchiveBackupStore {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return ArchiveBackupStore(
            directory: documents.appendingPathComponent("Backups", isDirectory: true),
            requiresEncryption: false
        )
    }

    /// The iCloud Drive backup store, or nil when iCloud Drive is off, the user is signed out,
    /// or the build has no iCloud entitlement. The first lookup can block; call it off the main
    /// thread.
    static func iCloudStore(fileManager: FileManager = .default) -> ArchiveBackupStore? {
        guard let directory = ArchiveBackupStore.iCloudDirectory(fileManager: fileManager) else { return nil }
        return ArchiveBackupStore(directory: directory, requiresEncryption: true)
    }
}

/// The automatic-backup toggle and its persisted run state (AC-032..034 wiring). The toggle is
/// a plain preference; the state survives launches so the 24-hour limit and the failure backoff
/// keep working across them. Scheduling the runner is the background-task wiring and is not
/// part of this change.
enum AutomaticBackupPreferences {
    static let enabledKey = "automaticBackupEnabled"
    static let stateKey = "automaticBackupState"

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool, in defaults: UserDefaults) {
        defaults.set(enabled, forKey: enabledKey)
    }

    static func state(in defaults: UserDefaults) -> BackupState {
        guard let data = defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(BackupState.self, from: data)
        else { return BackupState() }
        return state
    }

    static func saveState(_ state: BackupState, in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(state), forKey: stateKey)
    }
}

/// Validation for the create-backup form. Choosing no encryption is always explicit.
struct CreateBackupForm: Equatable {
    var useEncryption = true
    var passphrase = ""
    var confirmPassphrase = ""
    var withRecoveryKey = false
    /// The user has read and accepted the lost-passphrase warning. Required for encryption.
    var acknowledgedLossRisk = false

    var showsPassphraseMismatch: Bool {
        useEncryption && !confirmPassphrase.isEmpty && passphrase != confirmPassphrase
    }

    /// Why the chosen passphrase is not acceptable yet, or nil. Shown under the fields so a short
    /// one is a sentence rather than a Create button that does nothing (#387).
    var passphraseProblem: String? {
        useEncryption ? ArchiveEncryption.passphraseProblem(passphrase) : nil
    }

    var canCreate: Bool {
        guard useEncryption else { return true }
        return passphraseProblem == nil
            && passphrase == confirmPassphrase
            && acknowledgedLossRisk
    }

    var protection: ArchiveProtection {
        useEncryption ? .encrypted(passphrase: passphrase, withRecoveryKey: withRecoveryKey) : .none
    }
}

/// The plan a restore screen builds up: merge or replace, a settings choice, and one choice per
/// flagged record. Defaults are the conservative ones: keep local data, import lookalikes as
/// separate records, and keep local settings (AC-036).
struct RestorePlan: Equatable {
    enum Mode: String, CaseIterable, Equatable, Sendable {
        case merge = "Merge"
        case replace = "Replace everything"
    }

    var mode: Mode = .merge
    var settingsChoice: ArchiveSettingsChoice = .keepLocal
    /// Same-ID conflicts from the preview, in preview order.
    let conflictIDs: [UUID]
    /// Similar-name records from the preview, in preview order.
    let similarIDs: [UUID]
    private var choices: [UUID: ArchiveConflictChoice] = [:]

    init(preview: ArchiveMergeSummary) {
        conflictIDs = preview.conflicts.map(\.itemID)
        similarIDs = preview.similarNames.map(\.itemID)
    }

    /// The effective choice for a record: the explicit one, or the default for its kind.
    func choice(for itemID: UUID) -> ArchiveConflictChoice {
        if let explicit = choices[itemID] { return explicit }
        return .keepLocal
    }

    /// Whether a similar-name record is skipped. Default is to import it as a separate record.
    func skipsSimilar(_ itemID: UUID) -> Bool {
        choices[itemID] == .skipImported
    }

    mutating func setChoice(_ choice: ArchiveConflictChoice, for itemID: UUID) {
        choices[itemID] = choice
    }

    /// Only the choices that mean something for the mode go in: a Replace ignores them all.
    var restoreMode: ArchiveRestoreMode {
        switch mode {
        case .replace:
            return .replace
        case .merge:
            return .merge(choices: choices, settings: settingsChoice)
        }
    }
}
