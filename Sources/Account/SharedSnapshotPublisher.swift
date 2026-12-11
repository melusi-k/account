import Foundation
import SwiftData
import WidgetKit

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
        // The period is the one containing `now`, not the wall clock, so a snapshot can be written
        // for a known date and the widget's period label matches the store it read.
        guard store.isAvailable,
              let overview = try? MonthlyAccountStore.currentPeriodOverview(
                  accountingDay: accountingDay,
                  in: context,
                  today: CivilDate(localDate: now)
              )
        else { return }

        var entries: [SharedSnapshotEntry] = []
        var isInProgress = false
        var isCompleted = false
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
        } else if let snapshotID = overview.latestCompletedSnapshotID,
                  let frozen = try? AccountHistoryStore.snapshotEntries(snapshotID: snapshotID, in: context) {
            // A completed period is not "not started". Its own frozen rows are what the widget shows,
            // with every row answered by definition and no quick actions: a completed account is
            // history, and pausing a commitment from the widget would edit the source, not history.
            isCompleted = true
            entries = frozen.map { row in
                SharedSnapshotEntry(
                    id: row.id,
                    name: row.commitmentName,
                    // A frozen row is answered by construction: an account is only completed once
                    // every one of its entries carries an answer.
                    isAnswered: true,
                    commitmentID: nil,
                    isRecurring: false,
                    isPaused: false
                )
            }
        }

        let answeredCount = isInProgress ? overview.answeredCount : entries.count(where: { $0.isAnswered })
        let totalCount = isInProgress ? overview.entryCount : entries.count
        let snapshot = SharedAccountSnapshot(
            periodLabel: overview.label,
            isInProgress: isInProgress,
            isCompleted: isCompleted,
            answeredCount: answeredCount,
            totalCount: totalCount,
            entries: entries,
            generatedAt: now
        )
        var wrote = true
        do {
            try store.write(snapshot)
        } catch {
            // A widget that cannot be told is not a reason the app fails, but it is also not a
            // reason to reload a timeline that would read the old file.
            wrote = false
        }
        if wrote {
            // The widget's own timeline only refreshes every thirty minutes, so without this a
            // change the user just made in the app stayed invisible on the home screen until then.
            WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        }
        // The Watch is handed the snapshot directly and never reads the file, so a failed write is
        // not a reason to stop updating it.
        WatchSnapshotSender.shared.send(snapshot)
    }
}
