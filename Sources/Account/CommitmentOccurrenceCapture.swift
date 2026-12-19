import Foundation
import SwiftData

// #158: daily capture. A commitment says what is due; this file says what the register has already
// settled against each occurrence of it, so a person can answer "paid, part paid or skipped" from the
// row they are looking at instead of filling the register in by hand. Nothing here is stored: an
// occurrence's state is derived from the schedule and the payments the register holds, the same way
// FIN-08 derives what is outstanding.

/// One occurrence of a commitment, with what the period's payments settle against it.
struct CommitmentOccurrenceState: Equatable, Sendable, Identifiable {
    /// The day the occurrence falls on.
    let date: CivilDate
    /// True when the person removed this one occurrence from the schedule.
    let isSkipped: Bool
    /// The commitment's amount for this occurrence, nil when the commitment carries no amount.
    let amount: DecimalAmount?
    /// What the period's payments settle against this occurrence, in the commitment's currency.
    let settled: Decimal

    var id: String { date.iso8601 }

    /// What this occurrence still needs, nil when there is no amount to compare against.
    var outstanding: Decimal? {
        guard let amount else { return nil }
        let remaining = amount.decimalValue - settled
        return remaining > 0 ? remaining : 0
    }

    /// True when the payments cover the occurrence's amount. An occurrence with no amount can never
    /// be known to be paid.
    var isPaid: Bool {
        guard let amount else { return false }
        return settled >= amount.decimalValue
    }

    /// True when something was recorded but not enough to cover the occurrence.
    var isPartPaid: Bool { settled > 0 && !isPaid }

    /// True when nothing at all has been recorded against this occurrence.
    var hasNothingRecorded: Bool { settled == 0 }
}

/// Why an occurrence cannot take a payment. Each case is a fact about the record, and the caller
/// shows it rather than silently doing nothing.
enum CommitmentOccurrenceCaptureError: Error, Equatable {
    case commitmentNotFound
    case commitmentEnded
    case occurrenceNotScheduled
    case occurrenceIsSkipped
    case occurrenceAlreadyPaid
    case amountRequired
    case amountNotPositive
    case amountBeyondOutstanding
    case currencyDoesNotMatchCommitment
}

/// Allocates the period's payments to a commitment's occurrences, oldest first.
@MainActor
enum CommitmentOccurrenceLedger {
    /// The commitment's occurrences from `from`, each with what the payments settle against it.
    ///
    /// A payment settles the earliest occurrence that still has room, so a payment made a day late
    /// tops up the occurrence it was meant for instead of being lost, and a part payment leaves the
    /// rest of that occurrence outstanding. A skipped occurrence takes no money, so the payments pass
    /// over it. Payments in another currency are left out here and reported by the reconciliation,
    /// which never converts money the person recorded by hand (contract C7).
    static func states(
        for commitment: CommitmentRecord,
        pauses: [PauseIntervalValue],
        payments: [CommitmentPayment],
        from: CivilDate,
        count: Int
    ) throws -> [CommitmentOccurrenceState] {
        let occurrences = try RecurringOccurrences.upcoming(
            for: commitment, pauses: pauses, from: from, count: count
        )
        guard !occurrences.isEmpty else { return [] }

        let amount = commitmentAmount(of: commitment)
        var queue = payments
            .filter { amount == nil || $0.amount.currencyCode == amount?.currencyCode }
            .sorted { ($0.dateISO, $0.id.uuidString) < ($1.dateISO, $1.id.uuidString) }
            .map(\.settledAmount)

        var states: [CommitmentOccurrenceState] = []
        for occurrence in occurrences {
            if occurrence.isSkipped {
                states.append(CommitmentOccurrenceState(
                    date: occurrence.date,
                    isSkipped: true,
                    amount: amount,
                    settled: 0
                ))
                continue
            }
            var settled: Decimal = 0
            if let amount {
                while settled < amount.decimalValue, !queue.isEmpty {
                    let room = amount.decimalValue - settled
                    if queue[0] <= room {
                        settled += queue[0]
                        queue.removeFirst()
                    } else {
                        settled += room
                        queue[0] -= room
                    }
                }
            } else if !queue.isEmpty {
                // With no amount to compare against, a payment still shows against the occurrence it
                // was made for: the oldest one that has nothing yet.
                settled = queue.removeFirst()
            }
            states.append(CommitmentOccurrenceState(
                date: occurrence.date,
                isSkipped: false,
                amount: amount,
                settled: settled
            ))
        }
        return states
    }

    /// The single due occurrence, settled by the same linked expenses and refunds the register uses.
    /// Its due date is never moved when a late payment is logged.
    static func onceOffState(
        for commitment: CommitmentRecord,
        payments: [CommitmentPayment],
        through today: CivilDate
    ) -> CommitmentOccurrenceState? {
        guard commitment.kindRawValue == CommitmentKind.onceOff.rawValue,
              !commitment.isEnded,
              let dueISO = commitment.dueDateISO,
              let due = try? CivilDate(iso8601: dueISO), due <= today else { return nil }
        let amount = commitmentAmount(of: commitment)
        let settled = amount.map { CommitmentPayments.settledTotal(of: payments, currencyCode: $0.currencyCode) } ?? 0
        return CommitmentOccurrenceState(date: due, isSkipped: false, amount: amount, settled: settled)
    }

    /// The commitment's own amount, nil when it carries none or the stored text does not parse.
    static func commitmentAmount(of commitment: CommitmentRecord) -> DecimalAmount? {
        guard let canonical = commitment.amountCanonical,
              let code = commitment.currencyCode else { return nil }
        return try? DecimalAmount(value: canonical, currencyCode: code)
    }
}
