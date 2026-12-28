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
    /// The two passphrase fields and the refusal line, in one value so the refusal can be retired when
    /// the text changes rather than outliving it (#447).
    @State private var passphraseEntry = OnboardingPassphraseEntry()
    /// Which passphrase field holds the keyboard. The keyboard carries its own Done button, so the
    /// confirmation button underneath can be reached without knowing that Return closes it (#432).
    @FocusState private var focusedBackupField: BackupPassphraseField?
    private let backupPassphraseVault: AutomaticBackupPassphraseVault = KeychainAutomaticBackupPassphraseVault()

    private enum BackupPassphraseField: Hashable {
        case passphrase
        case confirm
    }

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
                        VStack(alignment: .leading, spacing: 0) {
                            SecureField(OnboardingBackupOffer.passphrasePrompt, text: $passphraseEntry.passphrase)
                                .focused($focusedBackupField, equals: .passphrase)
                                .accessibilityIdentifier("OnboardingBackupPassphraseField")
                                .onChange(of: passphraseEntry.passphrase) { _, _ in
                                    passphraseEntry.textDidChange()
                                }
                        }
                        .accessibilityElement(children: .contain)
                        VStack(alignment: .leading, spacing: 0) {
                            SecureField(OnboardingBackupOffer.confirmPrompt, text: $passphraseEntry.confirm)
                                .focused($focusedBackupField, equals: .confirm)
                                .accessibilityIdentifier("OnboardingBackupConfirmField")
                                .onChange(of: passphraseEntry.confirm) { _, _ in
                                    passphraseEntry.textDidChange()
                                }
                        }
                        .accessibilityElement(children: .contain)
                        // The warning is its own row, not the section footer: a footer's second Text is
                        // not reliably exposed to the accessibility tree, and this warning has to be
                        // readable next to the field (AC-5).
                        Text(BackupSectionCopy.lostPassphraseWarning)
                            .foregroundStyle(.secondary)
                        Text(OnboardingBackupOffer.passphraseFooter)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let refusal = passphraseEntry.refusal {
                            Text(refusal).foregroundStyle(.red)
                        }
                        Button(OnboardingBackupOffer.passphraseConfirmTitle) {
                            enableAutomaticBackup()
                        }
                        .accessibilityIdentifier("OnboardingBackupConfirmButton")
                        Button("Cancel") {
                            askingForBackupPassphrase = false
                            passphraseEntry = OnboardingPassphraseEntry()
                        }
                        .accessibilityIdentifier("OnboardingBackupCancelButton")
                    } else {
                        Button(OnboardingBackupOffer.enableTitle) {
                            passphraseEntry = OnboardingPassphraseEntry()
                            askingForBackupPassphrase = true
                        }
                        .accessibilityIdentifier("OnboardingBackupEnableButton")
                        Button(OnboardingBackupOffer.laterTitle) {
                            try? OnboardingBackupOffer.apply(.later,
                                                             vault: backupPassphraseVault,
                                                             defaults: .standard)
                            backupOfferAnswered = true
                        }
                        .accessibilityIdentifier("OnboardingBackupLaterButton")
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
            .toolbar {
                // A Done button on the keyboard itself: the confirmation button sits under the keyboard,
                // and nothing on this screen should require knowing that Return closes it (#432).
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    // The same action as the button in the form, on the keyboard itself: the form's
                    // button sits under the keyboard, so without this the only way to finish the step
                    // is to know that Return closes the field first (#432).
                    Button(OnboardingBackupOffer.passphraseConfirmTitle) { enableAutomaticBackup() }
                        .accessibilityIdentifier("OnboardingKeyboardConfirmBackup")
                    Button("Done") { focusedBackupField = nil }
                        .accessibilityIdentifier("OnboardingKeyboardDone")
                }
            }
        }
    }

    /// The offer's affirmative answer: the same enable path Settings uses, so the Keychain entry and
    /// the preference are one implementation (AC-3). A refusal leaves the preference off and says why.
    private func enableAutomaticBackup() {
        do {
            try OnboardingBackupOffer.apply(.enable,
                                            passphrase: passphraseEntry.passphrase,
                                            confirm: passphraseEntry.confirm,
                                            vault: backupPassphraseVault,
                                            defaults: .standard)
            passphraseEntry = OnboardingPassphraseEntry()
            askingForBackupPassphrase = false
            backupOfferAnswered = true
            // Focus is deliberately not cleared here. The fields go away when
            // askingForBackupPassphrase turns false, and clearing focus from inside the action the
            // keyboard tap invoked dismisses the keyboard, which lifts the form under the finger that
            // dismissed it - and the row that arrives there is "Save and start".
        } catch {
            passphraseEntry.record(refusal: OnboardingBackupOffer.message(for: error))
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
