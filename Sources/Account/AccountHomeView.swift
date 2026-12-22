import SwiftData
import SwiftUI

/// The Account tab: the current period's state, plus every missed period that is still
/// waiting for answers (Decision 16, AC-024). An empty period never offers an account
/// (Decisions 88-89, AC-020).
struct AccountHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    /// What the tab reads in one pass. Kept as one `LoadState` so a failed read cannot be shown as a
    /// period with nothing in it (#393).
    private struct Periods {
        var current: MonthlyAccountPeriodOverview?
        var unanswered: [MonthlyAccountPeriodOverview]
    }

    @State private var periods: LoadState<Periods> = .loaded(Periods(current: nil, unanswered: []))
    @State private var openAccountID: UUID?

    var body: some View {
        List {
            if let current = periods.value?.current {
                Section("This period") {
                    periodRow(current, isCurrent: true)
                }
            }
            if !missedPeriods.isEmpty {
                Section("Waiting for answers") {
                    ForEach(missedPeriods, id: \.period.startDate) { overview in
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
            if let failure = periods.failure {
                CouldNotLoadSection(subject: "The account", reason: failure, retry: reload)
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
            periods = .failed(error.localizedDescription)
        }
    }

    /// Every period still waiting on answers, excluding the one already shown above it.
    private var missedPeriods: [MonthlyAccountPeriodOverview] {
        guard let read = periods.value else { return [] }
        return read.unanswered.filter { $0.period != read.current?.period }
    }

    private func reload() {
        periods = StoreRead.load {
            Periods(
                current: try MonthlyAccountStore.currentPeriodOverview(
                    accountingDay: accountingDay,
                    in: modelContext
                ),
                unanswered: try MonthlyAccountStore.unansweredPeriodOverviews(
                    accountingDay: accountingDay,
                    in: modelContext
                )
            )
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
