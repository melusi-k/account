import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The backup and restore screens (S5-B2, BL-09b UI). The Files app is the working path for
/// saving and opening backup files; iCloud Drive appears only when it is actually available,
/// with a plain message when it is not. No iCloud entitlement is added. All rules live in
/// BackupRestoreViewModel.swift so they are unit-testable.

private let archiveContentType = UTType(filenameExtension: ArchiveBackupStore.fileExtension, conformingTo: .data) ?? .data

struct BackupRestoreView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AutomaticBackupPreferences.enabledKey) private var automaticBackupEnabled = false

    @State private var iCloudAvailable = false
    @State private var showingPassphraseSheet = false
    @State private var pendingPassphrase = ""
    @State private var pendingConfirm = ""
    @State private var passphraseError: String?
    private let passphraseVault: AutomaticBackupPassphraseVault = KeychainAutomaticBackupPassphraseVault()
    @State private var backupState = BackupState()
    @State private var showingImporter = false
    @State private var restoreFile: PickedArchiveFile?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                // Turning this on asks for a passphrase there and then and keeps it in the Keychain, so
                // the daily run never works with a secret the person did not type at the moment they
                // opted in. The switch means what it says: the coordinator runs on launch and on
                // returning to the foreground.
                Toggle("Automatic backup", isOn: Binding(
                    get: { automaticBackupEnabled },
                    set: { wantsOn in
                        if wantsOn {
                            passphraseError = nil
                            pendingPassphrase = ""
                            pendingConfirm = ""
                            showingPassphraseSheet = true
                        } else {
                            AutomaticBackupCoordinator.disable(vault: passphraseVault, defaults: .standard)
                        }
                    }
                ))
                if automaticBackupEnabled, let lastSuccess = backupState.lastSuccessAt {
                    Text("Last automatic backup: \(lastSuccess.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
                // The deletion guidance (Decision 33, AC-004) sits in its own row, not the
                // section footer: a footer's second Text is not reliably exposed to the
                // accessibility tree, and the guidance must stay inspectable.
                Text(BackupSectionCopy.deletionWarning)
                    .foregroundStyle(.secondary)
            } footer: {
                Text(BackupSectionCopy.automaticBackupFooter)
            }

            Section {
                if iCloudAvailable {
                    Label("iCloud Drive is available", systemImage: "checkmark.circle")
                    Text("Automatic backups are stored in iCloud Drive.")
                        .foregroundStyle(.secondary)
                } else {
                    Text(BackupSectionCopy.iCloudUnavailable)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Storage")
            }

            Section {
                NavigationLink("Create a backup") {
                    CreateBackupView(iCloudAvailable: iCloudAvailable)
                }
                Button("Restore from a backup file") {
                    showingImporter = true
                }
            } footer: {
                Text("A backup is a file you control. Save it and open it with the Files app.")
            }
        }
        .navigationTitle("Backup and restore")
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [archiveContentType, .data]) { result in
            switch result {
            case .success(let url):
                loadRestoreFile(url)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $restoreFile) { file in
            NavigationStack {
                RestoreBackupView(data: file.data)
            }
        }
        .sheet(isPresented: $showingPassphraseSheet) {
            NavigationStack {
                Form {
                    Section {
                        SecureField("Passphrase", text: $pendingPassphrase)
                        SecureField("Repeat passphrase", text: $pendingConfirm)
                    } footer: {
                        Text("Automatic backups always use a passphrase. It is kept in this device's Keychain so the daily backup can run without asking, and it is removed if you turn automatic backup off.")
                    }
                    if let passphraseError {
                        Text(passphraseError).foregroundStyle(.red)
                    }
                    Section {
                        Button("Turn on automatic backup") {
                            do {
                                try AutomaticBackupCoordinator.enable(passphrase: pendingPassphrase,
                                                                      confirm: pendingConfirm,
                                                                      vault: passphraseVault,
                                                                      defaults: .standard)
                                showingPassphraseSheet = false
                            } catch {
                                // A save that did not happen says so, instead of asking the person to
                                // fix a passphrase that is already right.
                                passphraseError = BackupSectionCopy.refusalMessage(for: error)
                            }
                        }
                    }
                }
                .navigationTitle("Automatic backup")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingPassphraseSheet = false }
                    }
                }
            }
        }
        .alert("Backup and restore", isPresented: .constant(errorMessage != nil)) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            // #437: this screen is where the preference is read, so a preference that cannot back anything
            // up is repaired before the switch is drawn. Launch repairs it too; this covers the state
            // arriving while the app is already running.
            AutomaticBackupRepair.repairIfNeeded(vault: passphraseVault)
            backupState = AutomaticBackupPreferences.state(in: .standard)
            // The first iCloud lookup can block, so it runs off the main thread.
            iCloudAvailable = await Task.detached(priority: .utility) {
                BackupStoreLocations.iCloudStore() != nil
            }.value
        }
        .onChange(of: automaticBackupEnabled) { _, _ in
            backupState = AutomaticBackupPreferences.state(in: .standard)
        }
    }

    private func loadRestoreFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            restoreFile = PickedArchiveFile(data: try Data(contentsOf: url))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// A backup file picked for restore. Each pick is a new identity so the sheet always shows.
struct PickedArchiveFile: Identifiable {
    let id = UUID()
    let data: Data
}

/// Creates one backup. Encrypted by default; turning encryption off is an explicit choice.
struct CreateBackupView: View {
    let iCloudAvailable: Bool

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var form = CreateBackupForm()
    @State private var saveToICloud = false
    @State private var created: ArchiveBackupResult?
    @State private var exportData: Data?
    @State private var showingExporter = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Toggle("Encrypt with a passphrase", isOn: $form.useEncryption)
                if form.useEncryption {
                    SecureField("Passphrase", text: $form.passphrase)
                    SecureField("Repeat passphrase", text: $form.confirmPassphrase)
                    if let problem = form.passphraseProblem, !form.passphrase.isEmpty {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if form.showsPassphraseMismatch {
                        Text("The passphrases do not match.")
                            .foregroundStyle(.red)
                    }
                    Toggle("Also create a recovery key", isOn: $form.withRecoveryKey)
                }
            } footer: {
                if form.useEncryption {
                    Text(BackupSectionCopy.lostPassphraseWarning)
                } else {
                    Text("Anyone who gets this file can read everything in it.")
                }
            }

            if form.useEncryption {
                Section {
                    Toggle("I understand a lost passphrase means the backup is lost", isOn: $form.acknowledgedLossRisk)
                }
            }

            if iCloudAvailable {
                Section {
                    Picker("Save to", selection: $saveToICloud) {
                        Text("This device").tag(false)
                        Text("iCloud Drive").tag(true)
                    }
                }
            }

            Section {
                Button("Create backup") {
                    create()
                }
                .disabled(!form.canCreate || (saveToICloud && !form.useEncryption))
            } footer: {
                if saveToICloud && !form.useEncryption {
                    Text("Backups stored in iCloud Drive are always encrypted.")
                }
            }

            if let created {
                Section {
                    Text("Backup created: \(created.file.name)")
                        .foregroundStyle(.secondary)
                    Button("Save a copy with the Files app") {
                        showingExporter = true
                    }
                }
                if let recoveryKey = created.recoveryKey {
                    Section {
                        Text(recoveryKey)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    } header: {
                        Text("Recovery key")
                    } footer: {
                        Text("Shown once and never stored. Write it down and keep it somewhere safe; it opens the backup if you forget the passphrase.")
                    }
                }
            }
        }
        .navigationTitle("Create a backup")
        .fileExporter(
            isPresented: $showingExporter,
            item: exportData,
            contentTypes: [archiveContentType],
            defaultFilename: created?.file.name ?? "account-backup.\(ArchiveBackupStore.fileExtension)"
        ) { result in
            if case .failure(let error) = result {
                errorMessage = error.localizedDescription
            }
        }
        .alert("Backup", isPresented: .constant(errorMessage != nil)) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func create() {
        let store = saveToICloud
            ? BackupStoreLocations.iCloudStore() ?? BackupStoreLocations.localStore()
            : BackupStoreLocations.localStore()
        do {
            let result = try ArchiveBackupService.createBackup(
                from: modelContext,
                defaults: .standard,
                store: store,
                protection: form.protection
            )
            created = result
            exportData = try store.read(result.file)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Restore: open a picked archive file, preview what a merge would do, choose per record, then
/// run a merge or a replace. A replace always takes a safety backup of the current data first.
struct RestoreBackupView: View {
    let data: Data

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var secretKind: SecretKind = .passphrase
    @State private var secret = ""
    @State private var preview: ArchiveMergeSummary?
    @State private var plan: RestorePlan?
    @State private var outcome: ArchiveRestoreOutcome?
    @State private var errorMessage: String?

    enum SecretKind: String, CaseIterable {
        case passphrase = "Passphrase"
        case recoveryKey = "Recovery key"
    }

    private var isEncrypted: Bool {
        ArchiveEncryption.isEncrypted(data)
    }

    private var archiveSecret: ArchiveSecret? {
        guard isEncrypted else { return nil }
        switch secretKind {
        case .passphrase: return .passphrase(secret)
        case .recoveryKey: return .recoveryKey(secret)
        }
    }

    var body: some View {
        Form {
            if isEncrypted {
                Section {
                    Picker("Open with", selection: $secretKind) {
                        ForEach(SecretKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    SecureField(secretKind.rawValue, text: $secret)
                }
            }

            if preview == nil {
                Section {
                    Button("Preview what would change") {
                        runPreview()
                    }
                    .disabled(isEncrypted && secret.isEmpty)
                } footer: {
                    Text("Previewing changes nothing.")
                }
            }

            if let preview, let plan {
                Section {
                    Text(summaryLine(preview))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Preview")
                }

                if !preview.conflicts.isEmpty {
                    Section {
                        ForEach(preview.conflicts) { conflict in
                            Picker(conflict.label, selection: conflictBinding(plan: plan, id: conflict.itemID)) {
                                Text("Keep this device").tag(ArchiveConflictChoice.keepLocal)
                                Text("Use backup").tag(ArchiveConflictChoice.useImported)
                            }
                        }
                    } header: {
                        Text("Different on this device and in the backup")
                    }
                }

                if !preview.similarNames.isEmpty {
                    Section {
                        ForEach(preview.similarNames) { similar in
                            Toggle(
                                "Skip \(similar.label)",
                                isOn: similarBinding(plan: plan, id: similar.itemID)
                            )
                        }
                    } header: {
                        Text("Similar names")
                    } footer: {
                        Text("These exist on this device under a different identity. Skipped ones leave out what belongs to them too; otherwise they are imported as new, separate records.")
                    }
                }

                Section {
                    Picker("Settings from the backup", selection: settingsBinding(plan: plan)) {
                        Text("Keep this device's settings").tag(ArchiveSettingsChoice.keepLocal)
                        Text("Fill in only unset settings").tag(ArchiveSettingsChoice.fillUnset)
                        Text("Use the backup's settings").tag(ArchiveSettingsChoice.useImported)
                    }
                    Picker("How to restore", selection: modeBinding(plan: plan)) {
                        ForEach(RestorePlan.Mode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                }

                Section {
                    Button("Restore now", role: plan.mode == .replace ? .destructive : nil) {
                        runRestore(plan: plan)
                    }
                } footer: {
                    if plan.mode == .replace {
                        Text("Replace removes everything on this device and puts the backup in its place. A safety backup of the current data is saved on this device first.")
                    }
                }
            }

            if let outcome {
                Section {
                    Text(outcomeLine(outcome))
                } header: {
                    Text("Done")
                }
                Section {
                    Button("Close") { dismiss() }
                }
            }
        }
        .navigationTitle("Restore")
        .alert("Restore", isPresented: .constant(errorMessage != nil)) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func conflictBinding(plan: RestorePlan, id: UUID) -> Binding<ArchiveConflictChoice> {
        Binding(
            get: { plan.choice(for: id) },
            set: { choice in
                var updated = plan
                updated.setChoice(choice, for: id)
                self.plan = updated
            }
        )
    }

    private func similarBinding(plan: RestorePlan, id: UUID) -> Binding<Bool> {
        Binding(
            get: { plan.skipsSimilar(id) },
            set: { skip in
                var updated = plan
                updated.setChoice(skip ? .skipImported : .keepLocal, for: id)
                self.plan = updated
            }
        )
    }

    private func settingsBinding(plan: RestorePlan) -> Binding<ArchiveSettingsChoice> {
        Binding(
            get: { plan.settingsChoice },
            set: { choice in
                var updated = plan
                updated.settingsChoice = choice
                self.plan = updated
            }
        )
    }

    private func modeBinding(plan: RestorePlan) -> Binding<RestorePlan.Mode> {
        Binding(
            get: { plan.mode },
            set: { mode in
                var updated = plan
                updated.mode = mode
                self.plan = updated
            }
        )
    }

    private func runPreview() {
        do {
            let summary = try ArchiveBackupService.previewMerge(data, secret: archiveSecret, into: modelContext)
            preview = summary
            plan = RestorePlan(preview: summary)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runRestore(plan: RestorePlan) {
        let enteredPassphrase: String? = {
            guard isEncrypted, secretKind == .passphrase, !secret.isEmpty else { return nil }
            return secret
        }()
        do {
            outcome = try ArchiveBackupService.restore(
                data,
                secret: archiveSecret,
                mode: plan.restoreMode,
                into: modelContext,
                defaults: .standard,
                safetyBackup: {
                    // The safety copy uses the passphrase the user just entered when there is
                    // one, so it is never the weaker copy of the two.
                    let protection: ArchiveProtection = enteredPassphrase.map {
                        .encrypted(passphrase: $0, withRecoveryKey: false)
                    } ?? .none
                    _ = try ArchiveBackupService.createBackup(
                        from: modelContext,
                        defaults: .standard,
                        store: BackupStoreLocations.localStore(),
                        protection: protection
                    )
                }
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func summaryLine(_ summary: ArchiveMergeSummary) -> String {
        "Merge would add \(summary.inserted), leave \(summary.identical) unchanged, keep \(summary.keptLocal) local, take \(summary.replacedByImport) from the backup."
    }

    private func outcomeLine(_ outcome: ArchiveRestoreOutcome) -> String {
        switch outcome {
        case .replaced(let summary):
            let counts = summary.counts
            let total = counts.categories + counts.commitments + counts.pauseIntervals
                + counts.workingAccounts + counts.workingEntries + counts.completedSnapshots
                + counts.completedEntries + counts.amendmentEvents + counts.financialCategories
                + counts.incomeSources + counts.expectedIncomeEvents + counts.transactions
                + counts.budgets + counts.budgetAllocations + counts.financialAccounts
                + counts.transactionAmendments
            return "Replaced. This device now holds the backup's data (\(total) records)."
        case .merged(let summary):
            return "Merged: \(summary.inserted) added, \(summary.replacedByImport) taken from the backup, \(summary.keptLocal) kept from this device, \(summary.skippedByChoice) skipped."
        }
    }
}
