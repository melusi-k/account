import Foundation
import SwiftData

// FIN-06 (issue #80's dependency, issue #81): the commitments the user already has, counted once
// inside a period so a budget can plan against them. FIN-02 section 7 defines committed obligations
// and contract C3 defines the occurrence counting; PRD-002 rule 4.8 says commitments appear in
// planned capacity automatically and are never re-entered as budget lines. The one rule that
// governs this file: an obligation is capacity, not spending.
//
// FIN-08 (issue #83) reads the payments through the same definition this file uses, so the state an
// obligation reports and the reconciliation's outstanding figure can never disagree: `CommitmentPayments`
// is the one reader, and a payment counts net of the refunds that name it. The state is decided
// against the period's scheduled total, which is what contract C6's "outstanding = scheduled - paid"
// needs; comparing a payment with a single occurrence's amount would mark one week of a weekly
// commitment as the whole period paid.

// MARK: - Obligations

/// Where one commitment stands in one period. `due` means due and unpaid: the state names what has
/// happened to the money, never a judgement about the user.
enum CommitmentObligationState: String, Equatable, Sendable {
    /// Every occurrence in the period is still ahead of today.
    case notYetDue
    /// At least one occurrence has arrived and nothing is recorded against the commitment.
    case due
    /// Something is recorded against the commitment, less than the scheduled total.
    case partiallyPaid
    /// What is recorded covers the scheduled total.
    case paid
}

/// One commitment's contribution to a period: how many occurrences fall in it, what they add up to,
/// and what is recorded against them. `scheduledAmount` is the amount for a single occurrence, so a
/// weekly commitment reads as "5 occurrences of R200".
struct CommitmentObligation: Equatable, Identifiable {
    var commitmentID: UUID
    var name: String
    var occurrenceCount: Int
    var firstOccurrenceISO: String?
    var scheduledAmount: DecimalAmount?
    /// Money recorded against this commitment inside the period, in the commitment's own currency,
    /// net of the refunds that name those payments. Nil when the commitment carries no amount,
    /// because there is nothing to compare against.
    var paidAmount: Decimal?
    var state: CommitmentObligationState

    var id: UUID { commitmentID }

    /// What the occurrences add up to, when the commitment carries an amount.
    var totalScheduledAmount: Decimal? {
        guard let scheduledAmount else { return nil }
        return scheduledAmount.decimalValue * Decimal(occurrenceCount)
    }
}

// MARK: - Capacity

/// Counts the period's committed obligations from the commitments that already exist, under the
/// Phase 1 eligibility rules unchanged: recurrence, first due dates, activation, effective end dates
/// and dated pause history all decide which occurrences fall in the period, and this file adds no
/// rule of its own. Nothing here writes a commitment, a transaction or an allocation.
@MainActor
enum CommitmentCapacity {
    /// Every commitment with at least one occurrence in the period, in name order.
    static func obligations(
        period: AccountingPeriod,
        today: CivilDate,
        in context: ModelContext
    ) throws -> [CommitmentObligation] {
        try obligations(period: period, today: today, payments: nil, in: context)
    }

    /// The same count with the period's payments already read, so the reconciliation (FIN-08) hands
    /// in the map it needs anyway rather than the store being read twice for one answer.
    static func obligations(
        period: AccountingPeriod,
        today: CivilDate,
        payments: [UUID: [CommitmentPayment]]?,
        in context: ModelContext
    ) throws -> [CommitmentObligation] {
        let scheduled = try scheduledObligations(period: period, in: context)
        guard !scheduled.isEmpty else { return [] }
        let paymentsByCommitment: [UUID: [CommitmentPayment]]
        if let payments {
            paymentsByCommitment = payments
        } else {
            paymentsByCommitment = try CommitmentPayments.linkedPayments(in: period, in: context)
        }

        return scheduled.map { item in
            let amount = item.amount
            let settled = amount.map { currency in
                CommitmentPayments.settledTotal(
                    of: paymentsByCommitment[item.record.id] ?? [],
                    currencyCode: currency.currencyCode
                )
            }
            let paidValue = settled ?? 0
            let total = amount.map { $0.decimalValue * Decimal(item.dates.count) }
            let first = item.dates.first
            let state: CommitmentObligationState
            if let total, total > 0, paidValue >= total {
                state = .paid
            } else if paidValue > 0 {
                state = .partiallyPaid
            } else if let first, first <= today {
                state = .due
            } else {
                state = .notYetDue
            }
            return CommitmentObligation(
                commitmentID: item.record.id,
                name: item.record.name,
                occurrenceCount: item.dates.count,
                firstOccurrenceISO: first?.iso8601,
                scheduledAmount: amount,
                paidAmount: settled,
                state: state
            )
        }
    }

    /// What the period's commitments consume of the plan, per currency (FIN-02 section 7, contract
    /// C3). A commitment with no amount makes the total unavailable rather than quietly smaller:
    /// the figure is either right or it is stated as unknown.
    static func committedTotals(
        period: AccountingPeriod,
        in context: ModelContext
    ) throws -> CommittedObligationTotals {
        let scheduled = try scheduledObligations(period: period, in: context)
        guard !scheduled.isEmpty else { return .none }

        var totals: [String: Decimal] = [:]
        var missingAmount: [String] = []
        for item in scheduled {
            guard let amount = item.amount else {
                missingAmount.append(item.record.name)
                continue
            }
            totals[amount.currencyCode, default: 0] += amount.decimalValue * Decimal(item.dates.count)
        }
        guard missingAmount.isEmpty else {
            let names = missingAmount.sorted().joined(separator: ", ")
            return .unavailable(
                reason: "These commitments have no amount, so the committed total cannot be worked out: \(names)."
            )
        }
        return .amounts(totals)
    }

    // MARK: Internals

    private struct ScheduledObligation {
        let record: CommitmentRecord
        let dates: [CivilDate]
        let amount: DecimalAmount?
    }

    /// The commitments with occurrences in the period, taken from the Phase 1 eligibility engine so
    /// the count can never drift from what the monthly account itself considers eligible.
    private static func scheduledObligations(
        period: AccountingPeriod,
        in context: ModelContext
    ) throws -> [ScheduledObligation] {
        let eligible = try MonthlyAccountStore.eligibleSet(in: period, in: context)
        guard !eligible.isEmpty else { return [] }
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
        var byID: [UUID: CommitmentRecord] = [:]
        for record in commitments { byID[record.id] = record }

        var result: [ScheduledObligation] = []
        for (id, dates) in eligible {
            guard let record = byID[id] else { continue }
            result.append(ScheduledObligation(
                record: record,
                dates: dates.sorted(),
                amount: amount(of: record)
            ))
        }
        return result.sorted {
            $0.record.name.localizedStandardCompare($1.record.name) == .orderedAscending
        }
    }

    private static func amount(of record: CommitmentRecord) -> DecimalAmount? {
        guard let canonical = record.amountCanonical, let currencyCode = record.currencyCode else {
            return nil
        }
        return try? DecimalAmount(value: canonical, currencyCode: currencyCode)
    }
}
