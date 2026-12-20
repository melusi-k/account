import SwiftData
import SwiftUI

/// The Account tab: the current period's state, plus every missed period that is still
/// waiting for answers (Decision 16, AC-024). An empty period never offers an account
/// (Decisions 88-89, AC-020).
struct AccountHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var currentOverview: MonthlyAccountPeriodOverview?
    @State private var unansweredPeriods: [MonthlyAccountPeriodOverview] = []
    @State private var loadError: String?
    @State private var openAccountID: UUID?

    var body: some View {
        List {
            if let currentOverview {
                Section("This period") {
                    periodRow(currentOverview, isCurrent: true)
                }
            }
            let missed = unansweredPeriods.filter { $0.period != currentOverview?.period }
            if !missed.isEmpty {
                Section("Waiting for answers") {
                    ForEach(missed, id: \.period.startDate) { overview in
                        periodRow(overview, isCurrent: false)
                    }
                }
            }
            Section {
                NavigationLink("Plan") {
                    PlanOverviewView()
                }
                NavigationLink("Monthly review") {
                    MonthlyReviewView()
                }
                NavigationLink("Coming up") {
                    ComingUpView()
                }
                NavigationLink("Past accounts") {
                    PastAccountsView()
                }
            }
            if let loadError {
                Section {
                    Text("The account state could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Account")
        .navigationDestination(item: $openAccountID) { accountID in
            MonthlyWalkthroughView(accountID: accountID)
        }
        .onAppear(perform: reload)
    }

    @ViewBuilder
    private func periodRow(_ overview: MonthlyAccountPeriodOverview, isCurrent: Bool) -> some View {
        switch overview.availability {
        case .empty:
            VStack(alignment: .leading, spacing: 4) {
                Text(overview.label)
                    .font(.headline)
                Text("Nothing to account for in this period.")
                    .foregroundStyle(.secondary)
                Text("When a commitment becomes due this period, accounting becomes available here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        case .available:
            VStack(alignment: .leading, spacing: 4) {
                Text(overview.label)
                    .font(.headline)
                Button(isCurrent ? "Begin accounting" : "Answer this period") {
                    open(overview.period)
                }
            }
            .padding(.vertical, 4)
        case .inProgress:
            VStack(alignment: .leading, spacing: 4) {
                Text(overview.label)
                    .font(.headline)
                Text("\(overview.answeredCount) of \(overview.entryCount) answered")
                    .foregroundStyle(.secondary)
                Button("Resume accounting") {
                    if let id = overview.workingAccountID {
                        openAccountID = id
                    }
                }
            }
            .padding(.vertical, 4)
        case .completed:
            VStack(alignment: .leading, spacing: 4) {
                Text(overview.label)
                    .font(.headline)
                if let snapshotID = overview.latestCompletedSnapshotID {
                    NavigationLink {
                        CompletedAccountDetailView(snapshotID: snapshotID)
                    } label: {
                        Text("Completed — view the completed account")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Completed")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func open(_ period: AccountingPeriod) {
        do {
            if let account = try MonthlyAccountStore.begin(period: period, in: modelContext) {
                openAccountID = account.id
            }
            reload()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func reload() {
        do {
            currentOverview = try MonthlyAccountStore.currentPeriodOverview(
                accountingDay: accountingDay,
                in: modelContext
            )
            unansweredPeriods = try MonthlyAccountStore.unansweredPeriodOverviews(
                accountingDay: accountingDay,
                in: modelContext
            )
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        AccountHomeView()
    }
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
