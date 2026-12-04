import Foundation
import SwiftData

/// Builds the shared snapshot from the live store and writes it for the extensions. Called
/// wherever the app already knows something relevant changed; every write failure is swallowed
/// because widgets and Watch are a bonus surface, never a reason the app itself fails.
enum SharedSnapshotPublisher {
    @MainActor
    static func publish(
        in context: ModelContext,
        accountingDay: Int,
        store: SharedSnapshotStore = SharedSnapshotStore(),
        now: Date = .now
    ) {
        guard store.isAvailable,
              let overview = try? MonthlyAccountStore.currentPeriodOverview(
                  accountingDay: accountingDay,
                  in: context
              )
        else { return }

        var entries: [SharedSnapshotEntry] = []
        var isInProgress = false
        if let workingID = overview.workingAccountID,
           let walkthrough = try? MonthlyAccountStore.walkthroughEntries(for: workingID, sort: .alphabetical, in: context) {
            entries = walkthrough.map {
                SharedSnapshotEntry(id: $0.id, name: $0.name, isAnswered: $0.answer != nil)
            }
            isInProgress = true
        }

        let snapshot = SharedAccountSnapshot(
            periodLabel: overview.label,
            isInProgress: isInProgress,
            answeredCount: overview.answeredCount,
            totalCount: overview.entryCount,
            entries: entries,
            generatedAt: now
        )
        try? store.write(snapshot)
        WatchSnapshotSender.shared.send(snapshot)
    }
}
