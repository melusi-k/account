import Foundation
import SwiftData
import WidgetKit

/// Builds the shared snapshot from the live store and writes it for the extensions. Called
/// wherever the app already knows something relevant changed; every write failure is swallowed
/// because widgets and Watch are a bonus surface, never a reason the app itself fails.
enum SharedSnapshotPublisher {
    /// The cost of this process's first publish, in milliseconds. Nil until one has run. Read by the
    /// timings file so the cold number survives to a device run whose logging was turned on later.
    @MainActor static var firstPublishMilliseconds: Double?

    /// The same conversion the timings log uses, so a number in the file and a number here are the
    /// same measurement.
    @MainActor private static func millisecondsSince(_ instant: ContinuousClock.Instant) -> Double {
        let parts = (ContinuousClock.now - instant).components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1_000_000_000_000_000
    }
    @MainActor
    static func publish(
        in context: ModelContext,
        accountingDay: Int,
        store: SharedSnapshotStore = SharedSnapshotStore(),
        now: Date = .now,
        sendToWatch: (@MainActor (SharedAccountSnapshot) -> Void)? = nil
    ) {
        // #197: the first publish in a process is the one a person feels, so it is named apart from
        // the rest and its number is kept for the timings file even when logging is off (see
        // WalkthroughSignposts.flushFirstPublishIfNeeded). Everything else is measured as before.
        let isFirstPublishInProcess = firstPublishMilliseconds == nil
        let firstPublishClock = isFirstPublishInProcess ? ContinuousClock.now : nil
        let interval = WalkthroughSignposts.begin(
            isFirstPublishInProcess
                ? WalkthroughSignposts.Step.snapshotPublishFirst
                : WalkthroughSignposts.Step.snapshotPublish
        )
        defer {
            interval.end()
            if let firstPublishClock {
                firstPublishMilliseconds = millisecondsSince(firstPublishClock)
            }
        }
        // The period is the one containing `now`, not the wall clock, so a snapshot can be written
        // for a known date and the widget's period label matches the store it read.
        guard let overview = try? MonthlyAccountStore.currentPeriodOverview(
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
            generatedAt: now,
            // #383: the extensions cannot read the app's own defaults, so the answer travels with
            // the data they already read.
            hidesNames: PrivacyPreferences.hidesNames(in: .standard)
        )
        // The Watch is handed the snapshot over WCSession and keeps it in its own memory; it never
        // reads the App Group container. So it is sent before the container is consulted: a signing
        // profile that cannot grant App Groups loses the widget, not the Watch. It is sent before
        // the file write for the same reason, because a failed write is not a reason to leave the
        // Watch showing yesterday.
        let deliver = sendToWatch ?? { snapshot in WatchSnapshotSender.shared.send(snapshot) }
        deliver(snapshot)

        // The file, and the widget that reads it, are the parts that need the container.
        guard store.isAvailable else { return }
        // #197: the file write and the widget reload are I/O - an App Group write and an
        // inter-process reload of the widget's timeline - and neither needs the main thread. They
        // used to run in the same turn as the answer that published them, which is the turn a person
        // is typing the walkthrough's note into, and that turn was long enough to lose characters.
        // The snapshot is a value, so it is handed over and the caller returns; the Watch has
        // already been given its copy above, because that send is not a container operation.
        Task.detached(priority: .utility) {
            do {
                try store.write(snapshot)
            } catch {
                // A widget that cannot be told is not a reason the app fails, but it is also not a
                // reason to reload a timeline that would read the old file.
                return
            }
            // The widget's own timeline only refreshes every thirty minutes, so without this a
            // change the user just made in the app stayed invisible on the home screen until then.
            WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        }
    }
}
