import SwiftData
import SwiftUI

/// Root navigation: the three owner-approved tabs (Decision 101).
struct ContentView: View {
    @AppStorage(FirstLaunchSetup.completionFlagKey) private var hasCompletedFirstLaunchSetup = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingFirstLaunchSetup = false
    @State private var appLock: AppLockCoordinator
    @State private var privacyWindow = PrivacyWindowPresenter()

    @MainActor
    init() {
        AppLockEnvironment.resetForUITestsIfRequested()
        _appLock = State(initialValue: AppLockCoordinator(
            authenticator: AppLockEnvironment.makeAuthenticator()
        ))
    }

    var body: some View {
        TabView {
            NavigationStack {
                CommitmentsHomeView()
            }
            .tabItem {
                Label("Commitments", systemImage: "checklist")
            }
            NavigationStack {
                AccountHomeView()
            }
            .tabItem {
                Label("Account", systemImage: "calendar.badge.checkmark")
            }
            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("Settings", systemImage: "gear")
            }
        }
        .environment(appLock)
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
            if phase == .active, appLock.isLocked {
                Task { await appLock.unlock() }
            }
        }
        .onChange(of: appLock.isLocked) { _, _ in syncPrivacyWindow() }
        .onChange(of: appLock.isObscured) { _, _ in syncPrivacyWindow() }
        .sheet(isPresented: $showingFirstLaunchSetup) {
            FirstLaunchSetupView {
                hasCompletedFirstLaunchSetup = true
                showingFirstLaunchSetup = false
            }
            .interactiveDismissDisabled(true)
        }
        .onAppear {
            syncPrivacyWindow()
            if !hasCompletedFirstLaunchSetup {
                showingFirstLaunchSetup = true
            }
        }
        .task {
            if appLock.isLocked {
                await appLock.unlock()
            }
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
    }
}

extension ContentView {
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
