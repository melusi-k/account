import SwiftData
import SwiftUI

/// Past Accounts: one row per accounting period with at least one completed version.
/// The latest completed version stays identified as authoritative; an unfinished
/// amendment is surfaced separately and never relabels it (contract sections 1 and 5).
struct PastAccountsView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var overviews: [PastAccountOverview] = []
    @State private var loadError: String?

    var body: some View {
        List {
            if !overviews.isEmpty {
                Section {
                    NavigationLink("Insights") {
                        InsightsView()
                    }
                }
            }
            if overviews.isEmpty && loadError == nil {
                ContentUnavailableView(
                    "No past accounts",
                    systemImage: "calendar",
                    description: Text("Completed monthly accounts appear here.")
                )
            }
            ForEach(overviews) { overview in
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
            if let loadError {
                Section {
                    Text("Past accounts could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Past accounts")
        .onAppear(perform: reload)
    }

    private func reload() {
        do {
            overviews = try AccountHistoryStore.pastAccountOverviews(in: modelContext)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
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
