import Foundation
import SwiftData

// #158: the reminder on the morning an occurrence is due. It is scheduled only for occurrences that
// are actually due: not paused, not skipped, not already paid, not ended. The rules are the reminder
// rules the app already follows (BL-06): nothing is scheduled without the in-app preference being on,
// a time the person picked, and iOS permission; a denied permission never changes the stored
// preference.

/// One occurrence that raises a reminder on its own morning.
struct DueReminderCandidate: Equatable, Identifiable, Sendable {
    let commitmentID: UUID
    let commitmentName: String
    let date: CivilDate
    /// The commitment's amount for this occurrence, nil when it carries none.
    let amount: DecimalAmount?
    /// Set when "Remind tomorrow" moved the reminder off the day the occurrence was due.
    var occurrenceDate: CivilDate? = nil

    /// Stable per occurrence, so rebuilding the pending set never leaves a stale duplicate behind.
    var id: String { "\(commitmentID.uuidString).\((occurrenceDate ?? date).iso8601)" }

    var notificationIdentifier: String { "account.reminder.due.\(id)" }

    /// The amount as the notification reads it, or nil when the commitment carries none.
    var amountText: String? {
        guard let amount else { return nil }
        return "\(amount.currencyCode) \(amount.canonicalValue)"
    }
}

/// What a due-morning reminder says. Split out from the scheduler so the wording, and what it is
/// allowed to reveal, is testable without the system notification centre (#383).
enum DueReminderCopy {
    /// The reminder for one occurrence.
    ///
    /// With names hidden it says a commitment is due and nothing else: no name, no amount, no
    /// currency. The rest of the wording is unchanged, because the reminder's tone is a product
    /// decision and hiding a name is not a reason to change it.
    /// Each sentence is a whole sentence with its values in place, so it is one catalogue key and a
    /// translator never has to assemble it from fragments (AGENTS.md, Localisation).
    static func text(for candidate: DueReminderCandidate, hidesNames: Bool) -> (title: String, body: String) {
        let ask = String(localized: "Mark it paid, part paid or skipped in account.")
        if let due = candidate.occurrenceDate {
            let title = hidesNames
                ? String(localized: "A commitment is still unanswered")
                : String(localized: "\(candidate.commitmentName) was due on \(due.dateForPicker().formatted(date: .abbreviated, time: .omitted))")
            return (title: title, body: ask)
        }
        guard !hidesNames else {
            return (title: String(localized: "A commitment is due today"), body: ask)
        }
        let title = String(localized: "\(candidate.commitmentName) is due today")
        guard let amountText = candidate.amountText else {
            return (title: title, body: ask)
        }
        return (
            title: title,
            body: String(localized: "\(amountText) due today. Mark it paid, part paid or skipped in account.")
        )
    }
}

enum DueReminderSkipReason: Equatable, Sendable {
    case preferenceOff
    case noReminderTimeChosen
    case permissionUnavailable
    case noOccurrenceDue
}

/// What the due-morning reminder should do right now.
enum DueReminderDecision: Equatable, Sendable {
    case schedule([DueReminderCandidate])
    case skipped(DueReminderSkipReason)
}

/// The deterministic rules for the due-morning reminder, in the same shape as the month-end rules.
enum DueReminderEngine {
    static func decision(
        candidates: [DueReminderCandidate],
        preferences: ReminderPreferences,
        permission: NotificationPermissionState
    ) -> DueReminderDecision {
        guard preferences.dueMorningEnabled else { return .skipped(.preferenceOff) }
        guard preferences.dueMorningTime != nil else { return .skipped(.noReminderTimeChosen) }
        guard permission == .granted else { return .skipped(.permissionUnavailable) }
        guard !candidates.isEmpty else { return .skipped(.noOccurrenceDue) }
        return .schedule(candidates)
    }
}

/// Reads the occurrences a reminder may be raised for: the next ones, from today, that are neither
/// skipped nor paid. A paused commitment contributes nothing, because a pause removes its dates from
/// the schedule itself, and an ended commitment contributes nothing.
@MainActor
enum DueReminderCandidates {
    /// How far ahead to look. UNUserNotificationCenter keeps a bounded number of pending requests, so
    /// the nearest occurrences are enough and a distant one is picked up by a later rebuild.
    static let horizonDays = 60
    static let maximumCandidates = 20

    static func gather(
        in context: ModelContext,
        from today: CivilDate,
        accountingDay: Int
    ) throws -> [DueReminderCandidate] {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)
        let last = today.addingDays(horizonDays) ?? today
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
        var candidates: [DueReminderCandidate] = []
        for record in commitments {
            guard record.kindRawValue == CommitmentKind.recurring.rawValue, !record.isEnded else { continue }
            let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
            let states = try CommitmentOccurrenceLedger.states(
                for: record,
                pauses: pauses,
                payments: payments[record.id] ?? [],
                from: period.startDate,
                count: 31
            )
            for state in states where !state.isSkipped && !state.isPaid {
                guard state.date >= today, state.date <= last else { continue }
                candidates.append(DueReminderCandidate(
                    commitmentID: record.id,
                    commitmentName: record.name,
                    date: state.date,
                    amount: state.amount
                ))
            }
        }
        return Array(
            candidates
                .sorted { ($0.date, $0.commitmentName) < ($1.date, $1.commitmentName) }
                .prefix(maximumCandidates)
        )
    }
}
