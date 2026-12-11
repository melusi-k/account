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
        now: Date = .now,
        sendToWatch: (@MainActor (SharedAccountSnapshot) -> Void)? = nil
    ) {
        guard let overview = try? MonthlyAccountStore.currentPeriodOverview(
                  accountingDay: accountingDay,
                  in: context
              )
        else { return }

        var entries: [SharedSnapshotEntry] = []
        var isInProgress = false
        if let workingID = overview.workingAccountID,
           let walkthrough = try? MonthlyAccountStore.walkthroughEntries(for: workingID, sort: .alphabetical, in: context) {
            // Quick actions (AC-052): each entry carries its commitment identity, whether
            // it is recurring and whether an open pause covers today, so the widget can
            // offer pause or resume. The pause state read is best-effort like the rest of
            // the snapshot; the action itself always re-reads the authoritative store.
            let openPauses = (try? context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>(
                predicate: #Predicate { $0.endDateISO == nil }
            ))) ?? []
            let openPauseStarts = Dictionary(grouping: openPauses, by: \.commitmentID)
            let today = CivilDate.today()
            entries = walkthrough.map { entry in
                let paused = (openPauseStarts[entry.commitmentID] ?? []).contains { record in
                    (try? CivilDate(iso8601: record.startDateISO)).map { $0 <= today } ?? false
                }
                return SharedSnapshotEntry(
                    id: entry.id,
                    name: entry.name,
                    isAnswered: entry.answer != nil,
                    commitmentID: entry.commitmentID,
                    isRecurring: entry.kind == .recurring && !entry.isEnded,
                    isPaused: paused
                )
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
        // The Watch is handed the snapshot over WCSession and keeps it in its own memory; it never
        // reads the App Group container. So it is sent whether or not a container exists: a signing
        // profile that cannot grant App Groups loses the widget, not the Watch.
        let deliver = sendToWatch ?? { snapshot in WatchSnapshotSender.shared.send(snapshot) }
        deliver(snapshot)

        // The file, and the widget that reads it, are the parts that need the container.
        guard store.isAvailable else { return }
        try? store.write(snapshot)
    }
}
