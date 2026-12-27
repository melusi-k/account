import SwiftData
import SwiftUI

/// Past Accounts: one row per accounting period with at least one completed version.
/// The latest completed version stays identified as authoritative; an unfinished
/// amendment is surfaced separately and never relabels it (contract sections 1 and 5).
struct PastAccountsView: View {
    @Environment(\.modelContext) private var modelContext

    /// The read, kept as a state rather than a list plus an error string, so a failed read cannot be
    /// shown as a shorter history (#393).
    @State private var overviews: LoadState<[PastAccountOverview]> = .loaded([])

    private var listed: [PastAccountOverview] { overviews.value ?? [] }

    var body: some View {
        List {
            if !listed.isEmpty {
                Section {
                    NavigationLink("Insights") {
                        InsightsView()
                    }
                }
            }
            if let failure = overviews.failure {
                CouldNotLoadSection(subject: "Past accounts", reason: failure, retry: reload)
            }
            if overviews.value?.isEmpty == true {
                ContentUnavailableView(
                    "No past accounts",
                    systemImage: "calendar",
                    description: Text("Completed monthly accounts appear here.")
                )
            }
            ForEach(listed) { overview in
                Section(overview.periodLabel) {
                    NavigationLink {
                        CompletedAccountDetailView(snapshotID: overview.latestSnapshotID)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AccountVersionState.latestCompleted(version: overview.latestVersionNumber).label)
                            Text("Completed \(overview.completedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let amendmentID = overview.amendmentInProgressAccountID,
                       let version = overview.amendmentInProgressVersion {
                        NavigationLink {
                            MonthlyWalkthroughView(accountID: amendmentID)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(AccountVersionState.amendmentInProgress(version: version).label)
                                    .foregroundStyle(.orange)
                                if let savedAt = overview.amendmentLastSavedAt {
                                    Text("Last saved \(savedAt.formatted(date: .abbreviated, time: .shortened)) · Resume amendment")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Resume amendment")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Past accounts")
        .onAppear(perform: reload)
    }

    private func reload() {
        overviews = StoreRead.load("past-accounts") {
            try AccountHistoryStore.pastAccountOverviews(in: modelContext)
        }
    }
}

#Preview {
    NavigationStack {
        PastAccountsView()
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
