import Foundation
import SwiftData
import UserNotifications
import WidgetKit

/// #388: answering a due reminder from the notification itself.
enum DueReminderAction: String, CaseIterable, Sendable {
    case paid = "account.reminder.action.paid"
    case skip = "account.reminder.action.skip"
    case remindTomorrow = "account.reminder.action.tomorrow"
}

enum DueReminderCategory {
    static let identifier = "account.reminder.due"
    /// A reminder moved past its day: a skip only removes a day that has not passed.
    static let lateIdentifier = "account.reminder.due.late"
    /// App lock is on, so no record is written from the notification.
    static let lockedIdentifier = "account.reminder.due.locked"
    static let commitmentKey = "account.reminder.commitmentID"
    static let dateKey = "account.reminder.occurrence"

    static func categoryIdentifier(for candidate: DueReminderCandidate, appLockEnabled: Bool) -> String {
        if appLockEnabled { return lockedIdentifier }
        return candidate.occurrenceDate == nil ? identifier : lateIdentifier
    }

    static func make() -> Set<UNNotificationCategory> {
        // Actions that write a record need the phone unlocked.
        let paid = UNNotificationAction(identifier: DueReminderAction.paid.rawValue, title: String(localized: "Paid"), options: [.authenticationRequired])
        let skip = UNNotificationAction(identifier: DueReminderAction.skip.rawValue, title: String(localized: "Skip"), options: [.authenticationRequired])
        let later = UNNotificationAction(identifier: DueReminderAction.remindTomorrow.rawValue, title: String(localized: "Remind tomorrow"), options: [])
        let actions: [(String, [UNNotificationAction])] = [
            (identifier, [paid, skip, later]),
            (lateIdentifier, [paid, later]),
            (lockedIdentifier, [later])
        ]
        return Set(actions.map { name, buttons in
            UNNotificationCategory(identifier: name, actions: buttons, intentIdentifiers: [], options: [])
        })
    }
}

enum DueReminderActionOutcome: Equatable, Sendable {
    case recorded
    case skipped
    case snoozed(CivilDate)
    case alreadyAnswered
    case refused(String)
}

@MainActor
enum DueReminderActionPerformer {
    static func unansweredState(
        for record: CommitmentRecord,
        on date: CivilDate,
        today: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> CommitmentOccurrenceState? {
        let lookup = record.kindRawValue == CommitmentKind.onceOff.rawValue ? max(today, date) : date
        return try CommitmentCapture.states(for: record, accountingDay: accountingDay, today: lookup, count: 31, in: context)
            .first { $0.date == date }
    }

    static func perform(
        _ action: DueReminderAction,
        commitmentID: UUID,
        date: CivilDate,
        accountingDay: Int,
        today: CivilDate = CivilDate.today(),
        defaults: UserDefaults = .standard,
        in context: ModelContext
    ) -> DueReminderActionOutcome {
        // A notification or shortcut cannot ask for the app lock, so it records nothing while it is on.
        if action != .remindTomorrow, defaults.bool(forKey: AppLockPreferences.enabledKey) {
            return .refused(String(localized: "App lock is on. Open account to record this."))
        }
        do {
            let id = commitmentID
            guard let record = try context.fetch(FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == id })).first else {
                return .refused(String(localized: "This commitment no longer exists."))
            }
            guard let state = try unansweredState(for: record, on: date, today: today, accountingDay: accountingDay, in: context) else {
                return .refused(String(localized: "This occurrence is no longer due."))
            }
            guard !state.isPaid, !state.isSkipped else { return .alreadyAnswered }
            let answer: CommitmentCaptureAnswer
            switch action {
            case .remindTomorrow:
                guard let tomorrow = today.addingDays(1) else {
                    return .refused(String(localized: "The reminder could not be moved."))
                }
                DueReminderSnoozes.snooze(commitmentID: id, occurrence: date, until: tomorrow, defaults: defaults)
                return .snoozed(tomorrow)
            case .paid:
                guard state.amount != nil else {
                    return .refused(String(localized: "This commitment has no amount. Open account to record it."))
                }
                // The payment is stored in the period it was paid in. Across a period boundary it would
                // leave this occurrence open and count against the next one, so nothing is written.
                if record.kindRawValue == CommitmentKind.recurring.rawValue {
                    let due = try AccountingCalendarEngine.period(containing: date, accountingDay: accountingDay)
                    let now = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
                    guard due.startDate == now.startDate else {
                        return .refused(String(localized: "This was due in an earlier period. Open account to record it."))
                    }
                }
                answer = .paid
            case .skip:
                answer = .skipped
            }
            let offer = CommitmentCapture.offer(for: record, state: state, today: today)
            switch CommitmentCapture.capture(answer, offer: offer, accountingDay: accountingDay, today: today, in: context) {
            case .recorded:
                return answer == .paid ? .recorded : .skipped
            case .refused(let reason):
                return .refused(reason)
            }
        } catch {
            return .refused(String(localized: "The action could not be completed. Nothing changed."))
        }
    }
}

/// "Remind tomorrow" is a preference about the reminder, not a financial record, so it lives in
/// defaults and survives the next reminder sync.
enum DueReminderSnoozes {
    static let key = "account.reminder.snoozes"

    static func stored(_ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func snooze(commitmentID: UUID, occurrence: CivilDate, until: CivilDate, defaults: UserDefaults) {
        var all = stored(defaults)
        all["\(commitmentID.uuidString)|\(occurrence.iso8601)"] = until.iso8601
        defaults.set(all, forKey: key)
    }

    /// Puts unanswered snoozed occurrences ahead of the ordinary candidates and drops stale ones.
    @MainActor
    static func apply(
        to candidates: [DueReminderCandidate],
        today: CivilDate,
        accountingDay: Int,
        defaults: UserDefaults,
        in context: ModelContext
    ) -> [DueReminderCandidate] {
        var kept: [String: String] = [:]
        var snoozed: [DueReminderCandidate] = []
        for (entry, untilISO) in stored(defaults) {
            let parts = entry.split(separator: "|").map(String.init)
            guard parts.count == 2,
                  let id = UUID(uuidString: parts[0]),
                  let occurrence = try? CivilDate(iso8601: parts[1]),
                  let until = try? CivilDate(iso8601: untilISO),
                  until >= today,
                  let record = try? context.fetch(FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == id })).first,
                  !record.isEnded,
                  let state = try? DueReminderActionPerformer.unansweredState(
                      for: record, on: occurrence, today: today, accountingDay: accountingDay, in: context
                  ),
                  !state.isPaid, !state.isSkipped
            else { continue }
            kept[entry] = untilISO
            snoozed.append(DueReminderCandidate(
                commitmentID: id,
                commitmentName: record.name,
                date: until,
                amount: state.amount,
                occurrenceDate: occurrence
            ))
        }
        defaults.set(kept, forKey: key)
        let moved = Set(snoozed.map(\.id))
        let rest = candidates.filter { !moved.contains($0.id) }
        return Array((snoozed + rest).sorted { ($0.date, $0.commitmentName) < ($1.date, $1.commitmentName) }
            .prefix(DueReminderCandidates.maximumCandidates))
    }
}

@MainActor
enum DueReminderActionHandler {
    static func handle(_ action: DueReminderAction, commitmentID: UUID, date: CivilDate) async {
        let accountingDay = UserDefaults.standard.object(forKey: FirstLaunchSetup.accountingDayKey) as? Int ?? 1
        let container: ModelContainer
        do {
            container = try AppStoreHandle.container ?? ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self
            )
        } catch {
            await report(String(localized: "The store could not be opened. Open account and try again."))
            return
        }
        let context = container.mainContext
        let outcome = DueReminderActionPerformer.perform(
            action, commitmentID: commitmentID, date: date, accountingDay: accountingDay, in: context
        )
        if case .refused(let reason) = outcome {
            await report(reason)
        }
        SharedSnapshotPublisher.publish(in: context, accountingDay: accountingDay)
        WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        await ReminderCoordinator.synchronizeReminders(in: context, scheduler: LiveNotificationScheduler())
    }

    private static func report(_ reason: String) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Nothing was recorded")
        content.body = reason
        let request = UNNotificationRequest(identifier: "account.reminder.action.result", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
