import SwiftUI

/// Minimal first-launch setup (Stage 2, owner-approved minimal scope): the essentials
/// Decision 91 requires before recording — the accounting day and the primary display
/// currency — plus the Stage 3 (BL-06, Decision 24) month-end reminder time.
/// Reminders explain themselves here, but iOS is only asked for notification
/// permission after the explicit "Turn on reminders" confirmation (Decisions 25, 90);
/// skipping it leaves the preference visible for later enablement in Settings. The
/// resolution rules live in FirstLaunchSetup so they are unit-tested.
///
/// The backup section is the AC-004 offer (owner decision, 9 December 2026): it explains
/// what a backup holds and what deleting the app without one means, then asks for an
/// affirmative opt-in. Nothing is pre-selected; finishing without answering leaves backup
/// off, and no backup file is created during onboarding. The rules and wording live in
/// OnboardingBackupOffer so they are unit-tested.
struct FirstLaunchSetupView: View {
    @AppStorage(FirstLaunchSetup.accountingDayKey) private var accountingDay = 1
    @AppStorage(FirstLaunchSetup.primaryCurrencyCodeKey) private var primaryCurrencyCode = ""
    @AppStorage(ReminderPreferences.monthEndTimeKey) private var monthEndTime = ""
    @AppStorage(AutomaticBackupPreferences.enabledKey) private var automaticBackupEnabled = false

    let onFinished: () -> Void

    private let scheduler = ReminderEnvironment.makeScheduler()

    @State private var reminderPermission: NotificationPermissionState = .notDetermined
    @State private var reminderPermissionAsked = false
    @State private var backupOfferAnswered = false
    @State private var askingForBackupPassphrase = false
    @State private var backupPassphrase = ""
    @State private var backupConfirm = ""
    @State private var backupPassphraseError: String?
    private let backupPassphraseVault: AutomaticBackupPassphraseVault = KeychainAutomaticBackupPassphraseVault()

    private var deviceRegionCurrency: String? {
        FirstLaunchSetup.deviceRegionCurrency()
    }

    private var canFinish: Bool {
        FirstLaunchSetup.canFinish(selection: primaryCurrencyCode, deviceRegion: deviceRegionCurrency)
    }

    /// The picker shows 18:00 as a starting position until the user picks a time;
    /// saving stores whatever the picker shows, which is the user's selection
    /// (Decision 24: the time is chosen during setup, not imposed).
    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: { ReminderTimePicker.displayDate(for: monthEndTime) },
            set: { monthEndTime = ReminderTimePicker.canonicalString(for: $0) }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Before you record your first commitment, set up the two essentials. Everything else can wait.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    Picker("Accounting day", selection: $accountingDay) {
                        ForEach(1...31, id: \.self) { day in
                            Text("\(day)").tag(day)
                        }
                    }
                } footer: {
                    Text("Each accounting period runs from this day to the day before it next month.")
                }
                Section {
                    Picker("Primary display currency", selection: $primaryCurrencyCode) {
                        if let device = deviceRegionCurrency {
                            Text("Device region (\(device))").tag("")
                        } else {
                            Text("Not set").tag("")
                        }
                        ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                } footer: {
                    Text("New commitments default to this currency; you can change it any time in Settings.")
                }
                Section {
                    DatePicker(
                        "Month-end reminder time",
                        selection: reminderTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                    reminderConfirmation
                } header: {
                    Text("Month-end reminder")
                } footer: {
                    Text("On the last day of each accounting month, account reminds you to face the month. A month with no commitments never gets a reminder. You can change or turn off the reminder any time in Settings.")
                }
                Section {
                    Text(OnboardingBackupOffer.explanation)
                        .foregroundStyle(.secondary)
                    if backupOfferAnswered || automaticBackupEnabled {
                        Text(OnboardingBackupOffer.statusLine(isEnabled: automaticBackupEnabled))
                            .foregroundStyle(.secondary)
                    } else if askingForBackupPassphrase {
                        // The offer asks for the passphrase before it turns anything on, so the
                        // preference can never be on without a secret behind it (#432).
                        SecureField(OnboardingBackupOffer.passphrasePrompt, text: $backupPassphrase)
                        SecureField(OnboardingBackupOffer.confirmPrompt, text: $backupConfirm)
                            // Done on the confirmation field completes the step, so a person who has
                            // typed the passphrase twice does not have to hunt for a button below the
                            // keyboard (#432).
                            .submitLabel(.done)
                            .onSubmit { enableAutomaticBackup() }
                        // The warning is its own row, not the section footer: a footer's second Text is
                        // not reliably exposed to the accessibility tree, and this warning has to be
                        // readable next to the field (AC-5).
                        Text(BackupSectionCopy.lostPassphraseWarning)
                            .foregroundStyle(.secondary)
                        Text(OnboardingBackupOffer.passphraseFooter)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let backupPassphraseError {
                            Text(backupPassphraseError).foregroundStyle(.red)
                        }
                        Button(OnboardingBackupOffer.passphraseConfirmTitle) {
                            enableAutomaticBackup()
                        }
                        Button("Cancel") {
                            askingForBackupPassphrase = false
                            backupPassphrase = ""
                            backupConfirm = ""
                            backupPassphraseError = nil
                        }
                    } else {
                        Button(OnboardingBackupOffer.enableTitle) {
                            backupPassphrase = ""
                            backupConfirm = ""
                            backupPassphraseError = nil
                            askingForBackupPassphrase = true
                        }
                        Button(OnboardingBackupOffer.laterTitle) {
                            try? OnboardingBackupOffer.apply(.later,
                                                             vault: backupPassphraseVault,
                                                             defaults: .standard)
                            backupOfferAnswered = true
                        }
                    }
                } header: {
                    Text("Backup")
                }
                Section {
                    Button("Save and start") {
                        guard let currency = FirstLaunchSetup.resolvedPrimaryCurrency(
                            selection: primaryCurrencyCode,
                            deviceRegion: deviceRegionCurrency
                        ) else { return }
                        primaryCurrencyCode = currency
                        if monthEndTime.isEmpty {
                            monthEndTime = ReminderTimePicker.canonicalString(
                                for: ReminderTimePicker.displayDate(for: monthEndTime)
                            )
                        }
                        onFinished()
                    }
                    .disabled(!canFinish)
                } footer: {
                    if !canFinish {
                        Text("Choose a currency to continue. Your device region does not provide a supported one.")
                    }
                }
            }
            .navigationTitle("Welcome")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// The offer's affirmative answer: the same enable path Settings uses, so the Keychain entry and
    /// the preference are one implementation (AC-3). A refusal leaves the preference off and says why.
    private func enableAutomaticBackup() {
        do {
            try OnboardingBackupOffer.apply(.enable,
                                            passphrase: backupPassphrase,
                                            confirm: backupConfirm,
                                            vault: backupPassphraseVault,
                                            defaults: .standard)
            backupPassphrase = ""
            backupConfirm = ""
            backupPassphraseError = nil
            askingForBackupPassphrase = false
            backupOfferAnswered = true
        } catch {
            backupPassphraseError = OnboardingBackupOffer.message(for: error)
        }
    }

    @ViewBuilder
    private var reminderConfirmation: some View {
        if reminderPermissionAsked {
            switch reminderPermission {
            case .granted:
                Text("Reminders are on.")
                    .foregroundStyle(.secondary)
            case .denied:
                Text("Notifications are off for account. The preference stays here; you can turn reminders on later from Settings.")
                    .foregroundStyle(.secondary)
            case .notDetermined:
                EmptyView()
            }
        } else {
            Text("iOS asks for notification permission only when you turn reminders on. Skipping this keeps the reminder set up for later.")
                .foregroundStyle(.secondary)
            Button("Turn on reminders") {
                Task {
                    reminderPermission = await scheduler.requestAuthorization()
                    reminderPermissionAsked = true
                }
            }
        }
    }
}
