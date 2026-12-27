import Combine
import SwiftData
import SwiftUI
import UserNotifications

/// Root navigation: the three owner-approved tabs (Decision 101).
struct ContentView: View {
    @AppStorage(FirstLaunchSetup.completionFlagKey) private var hasCompletedFirstLaunchSetup = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingFirstLaunchSetup = false
    /// #159: the tab a reminder tap selects, and whether the budget was asked for. The reminder
    /// carries where its figures live, so a tap opens that screen rather than the app's first one.
    @State private var selectedTab = 0
    @State private var showingBudget = false
    /// #437: automatic backup that is on with no passphrase behind it is turned off at launch, and the
    /// person is told once. The path is owned here so the notice can land on the screen that fixes it.
    @State private var showingBackupRepairNotice = false
    @State private var settingsPath = NavigationPath()
    @State private var appLock: AppLockCoordinator
    @State private var privacyWindow = PrivacyWindowPresenter()

    @MainActor
    init() {
        // #159: the notification delegate has to exist before a tap can be delivered, and this is
        // the earliest point the app's own root view is built.
        UNUserNotificationCenter.current().delegate = NotificationRouterDelegate.shared
        AppLockEnvironment.resetForUITestsIfRequested()
        // #284: a UI test launch can ask for a known checklist cohort; a normal launch is untouched.
        SetupChecklistStore.prepareForUITestsIfRequested()
        _appLock = State(initialValue: AppLockCoordinator(
            authenticator: AppLockEnvironment.makeAuthenticator()
        ))
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                CommitmentsHomeView(onOpenReminderSettings: { selectedTab = 2 })
            }
            .tabItem {
                Label("Commitments", systemImage: "checklist")
            }
            .tag(0)
            NavigationStack {
                AccountHomeView()
            }
            .tabItem {
                Label("Account", systemImage: "calendar.badge.checkmark")
            }
            .tag(1)
            NavigationStack(path: $settingsPath) {
                SettingsView()
                    .navigationDestination(for: SettingsRoute.self) { route in
                        switch route {
                        case .backupAndRestore:
                            BackupRestoreView()
                        }
                    }
            }
            .tabItem {
                Label("Settings", systemImage: "gear")
            }
            .tag(2)
        }
        .onAppear {
            // #89: a capture of the historical summary needs completed periods in the store. Debug
            // builds only, so a release binary cannot write a fixture record at all.
            #if DEBUG
            HistoricalSummaryCaptureSeed.seedIfRequested(into: modelContext)
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .accountNotificationDestination)) { note in
            guard let raw = note.userInfo?[ReminderNotificationKind.destinationKey] as? String,
                  let destination = WeeklyDigestDestination(rawValue: raw) else { return }
            switch destination {
            case .commitments:
                selectedTab = 0
            case .budget:
                showingBudget = true
            }
        }
        .sheet(isPresented: $showingBudget) {
            NavigationStack {
                BudgetView()
            }
        }
        .environment(appLock)
        .background {
            // The Live Activity's copy of the progress follows the store, not the walkthrough that
            // happened to build it last.
            LiveActivityProgressSync()
        }
        .accessibilityHidden(appLock.isLocked)
        .overlay {
            if appLock.isLocked || appLock.isObscured {
                AppLockOverlayView(lock: appLock)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: appLock.phaseChanged(to: .active)
            case .inactive: appLock.phaseChanged(to: .inactive)
            case .background: appLock.phaseChanged(to: .background)
            @unknown default: appLock.phaseChanged(to: .inactive)
            }
            syncPrivacyWindow()
            if phase == .active {
                // The widget and the Watch read a snapshot the app writes into the App Group
                // container. Nothing published one when the app merely launched or came back to the
                // foreground, so a build installed over existing data showed the widget's "open
                // account" placeholder until the user happened to answer an entry.
                snapshotRefresher.onActive()
                // FIN-17: the automatic backup had a policy and no trigger. This is the trigger: the one
                // moment every session passes through, whatever wrote to the store. The runner writes
                // nothing when the content matches the last successful backup, so this cannot duplicate.
                _ = AutomaticBackupCoordinator.runIfDue(
                    defaults: .standard,
                    vault: KeychainAutomaticBackupPassphraseVault(),
                    context: modelContext,
                    store: BackupStoreLocations.localStore()
                )
            }
            if phase == .active, appLock.isLocked {
                Task { await appLock.unlock() }
            }
        }
        .onChange(of: appLock.isLocked) { _, _ in syncPrivacyWindow() }
        .onChange(of: appLock.isObscured) { _, _ in syncPrivacyWindow() }
        .alert(AutomaticBackupRepair.noticeTitle, isPresented: $showingBackupRepairNotice) {
            Button(AutomaticBackupRepair.noticeSettingsAction) {
                AutomaticBackupRepair.noticeWasShown(in: .standard)
                selectedTab = 2
                settingsPath.append(SettingsRoute.backupAndRestore)
            }
            Button(AutomaticBackupRepair.noticeDismissAction, role: .cancel) {
                AutomaticBackupRepair.noticeWasShown(in: .standard)
            }
        } message: {
            Text(AutomaticBackupRepair.noticeMessage)
        }
        .sheet(isPresented: $showingFirstLaunchSetup) {
            FirstLaunchSetupView {
                hasCompletedFirstLaunchSetup = true
                showingFirstLaunchSetup = false
            }
            .interactiveDismissDisabled(true)
        }
        .onAppear {
            syncPrivacyWindow()
            // #437: a preference that says automatic backup is on with nothing in the vault is turned off
            // here, before anything reads it, and the person is told once.
            let repairedBackupPreference = AutomaticBackupRepair.repairIfNeeded()
            if !hasCompletedFirstLaunchSetup {
                showingFirstLaunchSetup = true
            } else if repairedBackupPreference || AutomaticBackupRepair.noticeIsPending(in: .standard) {
                // The notice waits rather than competing with the setup sheet: it is only cleared once it
                // has actually been shown, so a launch mid-setup keeps it for the next one.
                showingBackupRepairNotice = true
            }
            // #284 SETUP-01: the first successful launch records the checklist cohort, not the first
            // visit to Commitments, so a person who never opens the tab still has a stable first week.
            SetupChecklistStore.enrollIfNeeded(
                hasCompletedFirstLaunchSetup: hasCompletedFirstLaunchSetup,
                commitmentCount: (try? modelContext.fetchCount(FetchDescriptor<CommitmentRecord>())) ?? 0
            )
        }
        .task {
            if appLock.isLocked {
                await appLock.unlock()
            }
        }
        .task {
            // Launch: publish before the user touches anything, so the widget shows this period's
            // state from the first moment the app has been opened.
            snapshotRefresher.onAppear()
        }
        .task {
            // BL-06: rebuild reminder notifications from the current preferences,
            // permission and eligibility whenever the root view appears.
            await ReminderCoordinator.synchronizeReminders(
                in: modelContext,
                scheduler: ReminderEnvironment.makeScheduler()
            )
        }
        .task {
            // FIN-04: the default financial categories exist once, before any budget or
            // transaction screen needs them. A default the user archived keeps its canonical key,
            // so it is never re-created here.
            try? await FinancialCategoryManagement.seedDefaultsIfNeeded(in: modelContext)
        }
        .task {
            // #286: evidence files whose payment has gone are removed once, at launch. Quiet on
            // failure by design: a sweep that cannot read the store deletes nothing.
            PaymentEvidenceSweeper.sweep(in: modelContext)
        }
    }
}

extension ContentView {
    /// Writes the widget and Watch snapshot for the current period. Quiet on failure by design:
    /// widgets are a bonus surface, never a reason the app fails.
    /// The two triggers that publish, in one testable place. The fault this covers was the wiring,
    /// not the publisher: nothing published until the user answered an entry, and a test that calls
    /// the publisher directly cannot fail when the view stops calling it.
    private var snapshotRefresher: SharedSnapshotRefresher {
        SharedSnapshotRefresher { publishSharedSnapshot() }
    }

    private func publishSharedSnapshot() {
        let day = UserDefaults.standard.object(forKey: FirstLaunchSetup.accountingDayKey) as? Int ?? 1
        SharedSnapshotPublisher.publish(in: modelContext, accountingDay: day)
    }

    private func syncPrivacyWindow() {
        privacyWindow.update(visible: appLock.isLocked || appLock.isObscured, lock: appLock)
    }
}

#Preview {
    ContentView()
        .modelContainer(
            for: [
                CategoryRecord.self,
                CommitmentRecord.self,
                CommitmentPauseIntervalRecord.self,
                WorkingAccountRecord.self,
                WorkingAccountEntryRecord.self,
                CompletedAccountSnapshotRecord.self,
                CompletedAccountEntrySnapshotRecord.self,
                AmendmentEventRecord.self,
                FinancialCategoryRecord.self,
                IncomeSourceRecord.self,
                ExpectedIncomeEventRecord.self,
                TransactionRecord.self,
                BudgetRecord.self,
                BudgetAllocationRecord.self,
                FinancialAccountRecord.self,
                TransactionAmendmentRecord.self
            ],
            inMemory: true
        )
}
