import SwiftData
import SwiftUI

/// Root navigation: the three owner-approved tabs (Decision 101).
struct ContentView: View {
    @AppStorage(FirstLaunchSetup.completionFlagKey) private var hasCompletedFirstLaunchSetup = false
    @Environment(\.modelContext) private var modelContext
    @State private var showingFirstLaunchSetup = false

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
        .sheet(isPresented: $showingFirstLaunchSetup) {
            FirstLaunchSetupView {
                hasCompletedFirstLaunchSetup = true
                showingFirstLaunchSetup = false
            }
            .interactiveDismissDisabled(true)
        }
        .onAppear {
            if !hasCompletedFirstLaunchSetup {
                showingFirstLaunchSetup = true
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
                AmendmentEventRecord.self
            ],
            inMemory: true
        )
}
