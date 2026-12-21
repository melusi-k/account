import Foundation
import SwiftData
import SwiftUI

/// #285 — the due line at the top of Commitments, and the read model behind it.
///
/// The weekly digest (#159) already knows what is due in the next seven days and what is behind. This
/// is the same read model, extracted so both surfaces read one set of rules rather than two: the same
/// occurrence ledger, the same seven-local-day boundary, the same rule that an occurrence from an
/// earlier accounting period is not called behind again, and the same rule that an occurrence with no
/// amount is never shown as zero.
///
/// What it adds is which occurrence comes first and what it is called, so the screen can say one line.
/// It schedules nothing and notifies nothing; that stays the digest's job.

/// One occurrence the week still owes an answer for.
struct DueOccurrence: Equatable, Identifiable, Sendable {
    let commitmentID: UUID
    let name: String
    let date: CivilDate
    /// What this occurrence still needs, not what the commitment was for: a part-paid bill shows the
    /// remainder. Nil when the commitment carries no amount, and the line then omits the figure rather
    /// than showing a zero the person never entered.
    let outstanding: DecimalAmount?
    /// True when the date has passed with nothing recorded against it and it was not skipped. Only the
    /// weekly digest asks for these; the Commitments line is upcoming only.
    let isBehind: Bool

    /// Stable across a refresh: the commitment and the day it falls on, which is what makes two
    /// instalments of one bill two rows rather than one row drawn twice.
    var id: String { "\(commitmentID.uuidString)-\(date.iso8601)" }
}

/// What the Commitments line says. Nil when the week has nothing to show, so the line disappears
/// instead of reading "0 due".
struct DueThisWeekSummary: Equatable, Sendable {
    /// The first occurrence in the window: the one the line names and the list opens on.
    let next: DueOccurrence
    /// How many occurrences the window holds, counting the first.
    let dueCount: Int

    /// The occurrences after the first one. The line counts occurrences, so two instalments of one
    /// bill read as two, not as one commitment.
    var moreCount: Int { max(0, dueCount - 1) }

    /// The single line. The nearest occurrence leads, because the surface is upcoming only: overdue
    /// stays in the behind experience and is never named here. The count follows only when the window
    /// holds more than one occurrence.
    var line: String {
        var parts: [String] = []
        parts.append("Next: \(next.name)")
        if let amount = next.outstanding {
            parts.append("\(amount.currencyCode) \(amount.canonicalValue)")
        }
        parts.append(Self.shortDate(next.date))
        if moreCount > 0 {
            parts.append("and \(moreCount) more")
        }
        return parts.joined(separator: " · ")
    }

    /// "24 Dec" — the day the occurrence falls on, without a year the person does not need.
    static func shortDate(_ date: CivilDate) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let month = months.indices.contains(date.month - 1) ? months[date.month - 1] : "\(date.month)"
        return "\(date.day) \(month)"
    }
}

enum DueThisWeekReader {
    /// The same horizon the weekly digest uses, so the line and the notification agree. It lives here,
    /// outside the main actor, so both readers can name it without an isolation hop.
    static let horizonDays = 7

    /// The last date in the window. The window counts today, so seven dates end six days from now:
    /// `today + 7` would be an eighth date, which is the off-by-one this constant exists to prevent.
    static let lastDayOffset = horizonDays - 1

    /// Every occurrence the window still owes an answer for, once-off commitments included.
    ///
    /// The surface is upcoming only. `includingBehind` is for the weekly digest, which reports what is
    /// behind as its own figure and must keep doing so; nothing else should pass it, because an overdue
    /// occurrence belongs to the behind experience rather than to a line that says what is next.
    @MainActor
    static func occurrences(
        in context: ModelContext,
        from today: CivilDate,
        accountingDay: Int,
        includingBehind: Bool = false
    ) throws -> [DueOccurrence] {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)
        let last = today.addingDays(lastDayOffset) ?? today
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())

        var found: [DueOccurrence] = []
        for record in commitments where !record.isEnded {
            let recordPayments = payments[record.id] ?? []

            // A once-off commitment has exactly one occurrence: its due date. The recurring ledger
            // returns nothing for it, which is why the line used to ignore once-off commitments
            // entirely.
            if record.kindRawValue == CommitmentKind.onceOff.rawValue {
                // The record stores the once-off date as ISO text; there is no parsed property on it.
                guard let iso = record.dueDateISO, let due = try? CivilDate(iso8601: iso) else { continue }
                let isBehind = due < today
                if isBehind {
                    guard includingBehind, due >= period.startDate else { continue }
                } else {
                    guard due <= last else { continue }
                }
                let amount = CommitmentOccurrenceLedger.commitmentAmount(of: record)
                let settled = recordPayments
                    .filter { amount == nil || $0.amount.currencyCode == amount?.currencyCode }
                    .reduce(Decimal(0)) { $0 + $1.settledAmount }
                if let amount, settled >= amount.decimalValue { continue }
                found.append(DueOccurrence(
                    commitmentID: record.id,
                    name: record.name,
                    date: due,
                    outstanding: outstanding(amount, settled: settled),
                    isBehind: isBehind
                ))
                continue
            }

            guard record.kindRawValue == CommitmentKind.recurring.rawValue else { continue }
            let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
            let states = try CommitmentOccurrenceLedger.states(
                for: record,
                pauses: pauses,
                payments: recordPayments,
                from: period.startDate,
                count: 31
            )
            for state in states where !state.isSkipped && !state.isPaid {
                let isBehind = state.date < today
                if isBehind {
                    // An occurrence from an earlier period was answered by that period's account, so
                    // calling it behind again would be a second verdict on a closed month.
                    guard includingBehind, state.date >= period.startDate else { continue }
                } else {
                    guard state.date <= last else { continue }
                }
                found.append(DueOccurrence(
                    commitmentID: record.id,
                    name: record.name,
                    date: state.date,
                    outstanding: outstanding(state.amount, settled: state.settled),
                    isBehind: isBehind
                ))
            }
        }
        return found
    }

    /// What an occurrence still needs, as an amount in the commitment's own currency. Nil when the
    /// commitment carries no amount: an unknown amount is omitted, never shown as zero.
    static func outstanding(_ amount: DecimalAmount?, settled: Decimal) -> DecimalAmount? {
        guard let amount else { return nil }
        let remaining = amount.decimalValue - settled
        guard remaining > 0 else { return nil }
        return try? DecimalAmount(
            value: NSDecimalNumber(decimal: remaining).stringValue,
            currencyCode: amount.currencyCode
        )
    }

    /// The line for a week, or nil when there is nothing to say.
    ///
    /// Order is due date ascending, then the larger outstanding amount first when the two amounts are
    /// in the same currency, then name, then commitment id. Two amounts in different currencies are not
    /// compared here: without a conversion in hand the alphabetical order is the deterministic answer,
    /// and a guessed ordering would put one bill above another for no reason the person could see.
    static func summary(from occurrences: [DueOccurrence]) -> DueThisWeekSummary? {
        let ordered = orderedUpcoming(occurrences)
        guard let next = ordered.first else { return nil }
        return DueThisWeekSummary(next: next, dueCount: ordered.count)
    }

    /// The occurrences the line counts and the list shows, in the one order both use.
    static func orderedUpcoming(_ occurrences: [DueOccurrence]) -> [DueOccurrence] {
        let upcoming = occurrences.filter { !$0.isBehind }
        return upcoming.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            if let left = lhs.outstanding, let right = rhs.outstanding,
               left.currencyCode == right.currencyCode,
               left.decimalValue != right.decimalValue {
                return left.decimalValue > right.decimalValue
            }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.commitmentID.uuidString < rhs.commitmentID.uuidString
        }
    }
}

/// #285 — the one line at the top of Commitments. It is a row, not a banner: it scrolls away with the
/// list, it never covers a commitment, and tapping it opens the list of everything the window holds.
struct DueThisWeekLine: View {
    let summary: DueThisWeekSummary
    let occurrences: [DueOccurrence]

    var body: some View {
        NavigationLink(destination: DueThisWeekListView(occurrences: occurrences)) {
            HStack(spacing: 10) {
                Image(systemName: summary.next.isBehind ? "exclamationmark.circle" : "calendar")
                    .foregroundStyle(summary.next.isBehind ? Color.orange : Color.secondary)
                    .accessibilityHidden(true)
                Text(summary.line)
                    .font(.subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("DueThisWeekLine")
    }
}

/// #285 — every occurrence the window holds, in the order the line uses. One row per occurrence, so two
/// instalments of one bill are two rows, and a part-paid one shows what it still needs rather than what
/// the commitment was for.
struct DueThisWeekListView: View {
    let occurrences: [DueOccurrence]

    var body: some View {
        List {
            ForEach(DueThisWeekReader.orderedUpcoming(occurrences)) { occurrence in
                NavigationLink(destination: CommitmentDetailView(commitmentID: occurrence.commitmentID)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(occurrence.name)
                        HStack(spacing: 6) {
                            Text(DueThisWeekSummary.shortDate(occurrence.date))
                            if let amount = occurrence.outstanding {
                                Text("\(amount.currencyCode) \(amount.canonicalValue)")
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Due this week")
        .accessibilityIdentifier("DueThisWeekList")
    }
}
