import Foundation
import SwiftData

// #159: one notification a week, so the account is not something a person has to remember to open.
// It says three things and nothing more: what is due in the next seven days, what is behind, and how
// much of the period's income is still unallocated. Counts and figures only, no verdict and no
// wording that judges, the same rule the account keeps everywhere else. It follows the reminder rules
// the app already follows (BL-06): nothing is scheduled without the in-app preference being on, a
// weekday and time the person picked, and iOS permission; a denied permission never changes the
// stored preference. A week with nothing to say sends nothing rather than a message of zeroes.

/// Where a tap on the weekly digest goes. The body is about one of two screens, and the screen it
/// opens is the one its figures are about: the commitments list when something is behind, the budget
/// when the only outstanding figure is unallocated income.
enum WeeklyDigestDestination: String, Equatable, Sendable {
    case commitments
    case budget
}

/// What the week has to say, read from the same engines the screens read.
struct WeeklyDigestFigures: Equatable, Sendable {
    /// Occurrences due from today through the next seven days that are neither skipped nor paid.
    var dueCount: Int
    /// Occurrences whose date has passed with no recorded payment against them and not skipped.
    var behindCount: Int
    /// Income left unallocated this period, per currency. Zero amounts are left out: a figure of zero
    /// is not something to say.
    var unallocated: [String: Decimal]

    static let nothing = WeeklyDigestFigures(dueCount: 0, behindCount: 0, unallocated: [:])

    /// A week with nothing due, nothing behind and nothing unallocated says nothing at all.
    var hasSomethingToSay: Bool {
        dueCount > 0 || behindCount > 0 || !unallocated.isEmpty
    }

    var destination: WeeklyDigestDestination {
        if behindCount > 0 { return .commitments }
        return unallocated.isEmpty ? .commitments : .budget
    }
}

/// The notification the digest becomes.
struct WeeklyDigestMessage: Equatable, Sendable {
    let title: String
    let body: String
    let destination: WeeklyDigestDestination
}

enum WeeklyDigestSkipReason: Equatable, Sendable {
    case preferenceOff
    case noReminderTimeChosen
    case permissionUnavailable
    case nothingToSay
}

/// What the weekly digest should do right now.
enum WeeklyDigestDecision: Equatable, Sendable {
    case schedule(WeeklyDigestMessage, on: CivilDate)
    case skipped(WeeklyDigestSkipReason)
}

/// The deterministic rules for the weekly digest, in the same shape as the month-end and due-morning
/// rules. Every input is passed in, so the decision is testable without a notification centre, a
/// clock or a store.
enum WeeklyDigestEngine {
    /// The message for a week, in the order the issue names the three things.
    static func message(for figures: WeeklyDigestFigures) -> WeeklyDigestMessage {
        var parts: [String] = []
        if figures.dueCount > 0 {
            parts.append("\(figures.dueCount) due in the next seven days")
        }
        if figures.behindCount > 0 {
            parts.append("\(figures.behindCount) behind")
        }
        for code in figures.unallocated.keys.sorted() {
            guard let amount = figures.unallocated[code] else { continue }
            parts.append("\(money(amount, code: code)) unallocated this period")
        }
        return WeeklyDigestMessage(
            title: "This week in account",
            body: parts.joined(separator: "; ") + ".",
            destination: figures.destination
        )
    }

    static func decision(
        figures: WeeklyDigestFigures,
        preferences: ReminderPreferences,
        permission: NotificationPermissionState,
        today: CivilDate
    ) -> WeeklyDigestDecision {
        guard preferences.weeklyDigestEnabled else { return .skipped(.preferenceOff) }
        guard preferences.weeklyDigestTime != nil else { return .skipped(.noReminderTimeChosen) }
        guard permission == .granted else { return .skipped(.permissionUnavailable) }
        guard figures.hasSomethingToSay else { return .skipped(.nothingToSay) }
        return .schedule(
            message(for: figures),
            on: nextDate(onOrAfter: today, weekday: preferences.weeklyDigestWeekday)
        )
    }

    /// The first date on or after `today` that falls on `weekday` (Monday 1 ... Sunday 7).
    static func nextDate(onOrAfter today: CivilDate, weekday: Int) -> CivilDate {
        let clamped = min(max(weekday, 1), 7)
        let todayNumber = ReminderScheduleEngine.dayNumber(of: today)
        let todayWeekday = self.weekday(of: today)
        let offset = (clamped - todayWeekday + 7) % 7
        return ReminderScheduleEngine.civilDate(fromDayNumber: todayNumber + offset) ?? today
    }

    /// Monday is 1 and Sunday is 7, computed from the same day numbering the reminder rules already
    /// use, so the weekday never depends on a locale or a time zone.
    static func weekday(of date: CivilDate) -> Int {
        ((ReminderScheduleEngine.dayNumber(of: date) - 1) % 7) + 1
    }

    /// A currency amount as the notification reads it, in the canonical two-place form the register
    /// stores, so the digest states the same figure the screen would.
    private static func money(_ amount: Decimal, code: String) -> String {
        if let value = try? DecimalAmount(value: "\(amount)", currencyCode: code) {
            return "\(value.currencyCode) \(value.canonicalValue)"
        }
        return "\(code) \(amount)"
    }
}

/// Reads the week's figures from the store. The counts come from the commitment ledger, which is what
/// the commitments screen reads, and the unallocated figure from the budget summary, which is what the
/// budget screen reads: the digest never states a figure the app would not show.
@MainActor
enum WeeklyDigestReader {
    /// How far ahead "the next seven days" reaches, counting today.
    static let horizonDays = 7

    static func gather(
        in context: ModelContext,
        from today: CivilDate,
        accountingDay: Int
    ) throws -> WeeklyDigestFigures {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)
        let last = today.addingDays(horizonDays) ?? today
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())

        var due = 0
        var behind = 0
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
                if state.date < today {
                    // Only the period this account is about. An occurrence from an earlier period was
                    // answered by that period's account, and saying it is behind again would be a
                    // second verdict on a month that was already closed.
                    if state.date >= period.startDate { behind += 1 }
                } else if state.date <= last {
                    due += 1
                }
            }
        }

        var unallocated: [String: Decimal] = [:]
        if let budget = try BudgetManagement.budget(for: period, in: context),
           let summary = try? BudgetManagement.summary(budgetID: budget.id, in: context),
           let amounts = summary.unallocated {
            for (code, amount) in amounts where amount != 0 {
                unallocated[code] = amount
            }
        }

        return WeeklyDigestFigures(dueCount: due, behindCount: behind, unallocated: unallocated)
    }
}
