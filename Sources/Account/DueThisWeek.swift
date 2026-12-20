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
struct DueOccurrence: Equatable, Sendable {
    let commitmentID: UUID
    let name: String
    let date: CivilDate
    /// Nil when the commitment carries no amount. The line then omits the figure rather than showing
    /// a zero the person never entered.
    let amount: DecimalAmount?
    /// True when the date has passed with nothing recorded against it and it was not skipped.
    let isBehind: Bool
}

/// What the Commitments line says. Nil when the week has nothing to show, so the line disappears
/// instead of reading "0 due".
struct DueThisWeekSummary: Equatable, Sendable {
    let next: DueOccurrence
    let dueCount: Int
    let behindCount: Int

    /// The single line. A behind occurrence leads, because that is the one still owed an answer;
    /// otherwise the nearest upcoming one does. The count follows only when there is more than one.
    var line: String {
        var parts: [String] = []
        parts.append(next.isBehind ? "Overdue: \(next.name)" : "Next: \(next.name)")
        if let amount = next.amount {
            parts.append("\(amount.currencyCode) \(amount.canonicalValue)")
        }
        parts.append(Self.shortDate(next.date))
        if behindCount > 1 || dueCount > 1 {
            var counts: [String] = []
            if behindCount > 0 { counts.append("\(behindCount) behind") }
            if dueCount > 0 { counts.append("\(dueCount) due this week") }
            parts.append(counts.joined(separator: ", "))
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

    /// Every occurrence from `today` through the next seven local days that is neither paid nor
    /// skipped, plus the ones already behind in this accounting period.
    @MainActor
    static func occurrences(
        in context: ModelContext,
        from today: CivilDate,
        accountingDay: Int
    ) throws -> [DueOccurrence] {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)
        let last = today.addingDays(horizonDays) ?? today
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())

        var found: [DueOccurrence] = []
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
                let isBehind = state.date < today
                if isBehind {
                    // An occurrence from an earlier period was answered by that period's account, so
                    // calling it behind again would be a second verdict on a closed month.
                    guard state.date >= period.startDate else { continue }
                } else {
                    guard state.date <= last else { continue }
                }
                found.append(DueOccurrence(
                    commitmentID: record.id,
                    name: record.name,
                    date: state.date,
                    amount: state.amount,
                    isBehind: isBehind
                ))
            }
        }
        return found
    }

    /// The line for a week, or nil when there is nothing to say. A behind occurrence leads; otherwise
    /// the nearest date does. Ties break by name, then by commitment id, so the line is deterministic.
    static func summary(from occurrences: [DueOccurrence]) -> DueThisWeekSummary? {
        guard !occurrences.isEmpty else { return nil }
        let ordered = occurrences.sorted { lhs, rhs in
            if lhs.isBehind != rhs.isBehind { return lhs.isBehind }
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.commitmentID.uuidString < rhs.commitmentID.uuidString
        }
        guard let next = ordered.first else { return nil }
        return DueThisWeekSummary(
            next: next,
            dueCount: occurrences.filter { !$0.isBehind }.count,
            behindCount: occurrences.filter(\.isBehind).count
        )
    }
}

/// #285 — the one line at the top of Commitments. It is a row, not a banner: it scrolls away with the
/// list, it never covers a commitment, and tapping it opens the commitment it names.
struct DueThisWeekLine: View {
    let summary: DueThisWeekSummary

    var body: some View {
        NavigationLink(destination: CommitmentDetailView(commitmentID: summary.next.commitmentID)) {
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
