import Foundation
import SwiftData

// FIN-08 (issue #83): reconciliation. What the register recorded against a commitment, what that
// leaves outstanding, and what could not be counted. FIN-02 section 7 defines "Outstanding",
// contract C6 the arithmetic (outstanding = scheduled - paid, planned capacity unaffected) and
// contract C5 the credit-card treatment; PRD-002 rule 4.7 is the single-counting rule. The lines
// this file holds:
// - A payment settles the obligation it names, whatever day of the period it carries: the link, not
//   the date, settles it (contract C6).
// - A refund of a payment puts that money back, so it reduces what the payment settled.
// - A payment in another currency is reported, never converted and never dropped (section 6.2).
// - Nothing here writes a record, and no figure is stored: every one is computed from what is there.

// MARK: - Payments

/// One expense the user recorded against a commitment, with the refunds that name it already
/// subtracted. `settledAmount` is what the payment still covers.
struct CommitmentPayment: Equatable, Identifiable, Sendable {
    var id: UUID
    var dateISO: String
    var periodStartISO: String
    var amount: DecimalAmount
    /// The refunds that name this payment, in its own currency, added up.
    var refundedAmount: Decimal

    /// What the payment settles after its refunds: the amount, less what came back.
    var settledAmount: Decimal { amount.decimalValue - refundedAmount }
}

/// Why a payment was not counted against an obligation. A gap is stated with its reason; it is never
/// a silent drop from a total (FIN-02 section 6.2).
enum CommitmentReconciliationGap: String, Equatable, Sendable {
    /// The payment is in a different currency from the commitment's amount. No rate is invented for
    /// money the user recorded by hand (FIN-02 section 2.4 and contract C7).
    case recordedInAnotherCurrency
    /// The commitment carries no amount, so there is nothing to reconcile the payment against.
    case commitmentHasNoAmount

    /// What the user is told. Neutral wording: a gap is a fact about the record, not a mistake.
    var reason: String {
        switch self {
        case .recordedInAnotherCurrency:
            return "Recorded in another currency, so it is not counted against this commitment's amount."
        case .commitmentHasNoAmount:
            return "This commitment has no amount, so there is nothing to count the payment against."
        }
    }
}

/// A payment that could not be counted, with the reason it could not be.
struct UnreconciledPayment: Equatable, Identifiable, Sendable {
    var id: UUID
    var dateISO: String
    var amount: DecimalAmount
    var reason: CommitmentReconciliationGap
}

// MARK: - Reader

/// Reads the period's payments. One definition of "what is paid", shared by the capacity count
/// (FIN-06) and the reconciliation, so the two can never disagree about a commitment's state.
@MainActor
enum CommitmentPayments {
    /// Every expense in the period that names a commitment, grouped by commitment and oldest first,
    /// with the refunds that offset each one subtracted. A refund is matched to the payment it names
    /// whatever period the refund itself falls in: the link decides, not the date.
    static func linkedPayments(
        in period: AccountingPeriod,
        in context: ModelContext
    ) throws -> [UUID: [CommitmentPayment]] {
        let start = period.startDate.iso8601
        let rows = try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.periodStartISO == start }
        ))
        return try groupLinkedExpenses(rows, in: context)
    }

    /// A once-off commitment has only one occurrence. The register date stays the day the
    /// payment was logged, but the commitment link settles that one occurrence across periods.
    static func linkedPaymentsThrough(
        _ date: CivilDate,
        in context: ModelContext
    ) throws -> [UUID: [CommitmentPayment]] {
        let last = date.iso8601
        let expenseKind = TransactionKind.expense.rawValue
        let rows = try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.kindRawValue == expenseKind && $0.dateISO <= last }
        ))
        return try groupLinkedExpenses(rows, refundThrough: last, in: context)
    }

    private static func groupLinkedExpenses(
        _ rows: [TransactionRecord],
        refundThrough: String? = nil,
        in context: ModelContext
    ) throws -> [UUID: [CommitmentPayment]] {
        let refundKind = TransactionKind.refund.rawValue
        let refunds = try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.kindRawValue == refundKind }
        ))
        var refundedByPayment: [UUID: Decimal] = [:]
        for refund in refunds {
            if let refundThrough, refund.dateISO > refundThrough { continue }
            guard let target = refund.linkedTransactionID, let amount = refund.amount else { continue }
            refundedByPayment[target, default: 0] += amount.decimalValue
        }

        var grouped: [UUID: [CommitmentPayment]] = [:]
        for row in rows {
            guard row.kindRawValue == TransactionKind.expense.rawValue,
                  let commitmentID = row.linkedCommitmentID,
                  let amount = row.amount else { continue }
            grouped[commitmentID, default: []].append(CommitmentPayment(
                id: row.id,
                dateISO: row.dateISO,
                periodStartISO: row.periodStartISO,
                amount: amount,
                refundedAmount: refundedByPayment[row.id] ?? 0
            ))
        }
        for key in grouped.keys {
            grouped[key]?.sort {
                ($0.dateISO, $0.id.uuidString) < ($1.dateISO, $1.id.uuidString)
            }
        }
        return grouped
    }

    /// What the payments in one currency settle, added up.
    static func settledTotal(of payments: [CommitmentPayment], currencyCode: String) -> Decimal {
        payments
            .filter { $0.amount.currencyCode == currencyCode }
            .reduce(Decimal(0)) { $0 + $1.settledAmount }
    }
}

// MARK: - Reconciliation

/// One commitment's reconciliation for one period: what the period scheduled, what the register
/// recorded against it, and what is left outstanding. Derived, never stored.
struct CommitmentReconciliation: Equatable, Identifiable {
    var commitmentID: UUID
    var name: String
    /// The commitment's currency, when it carries an amount.
    var currencyCode: String?
    var occurrenceCount: Int
    /// The amount for a single occurrence, as the user recorded it.
    var scheduledAmount: DecimalAmount?
    /// What the period's occurrences add up to. Nil when the commitment has no amount.
    var scheduledTotal: Decimal?
    /// The payments counted against it, oldest first, each net of its refunds.
    var payments: [CommitmentPayment]
    /// What those payments settle, in the commitment's currency.
    var paidTotal: Decimal
    /// What is left: scheduled less paid, never below zero. Nil when there is nothing to compare
    /// against, because that is unknown rather than zero (rule 4.4's discipline).
    var outstanding: Decimal?
    /// Paid beyond the scheduled total, stated as a fact rather than as an error.
    var overpaid: Decimal
    var state: CommitmentObligationState
    /// Payments that could not be counted, each with its reason.
    var unreconciled: [UnreconciledPayment]

    var id: UUID { commitmentID }

    /// Whether every recorded payment found something to count against.
    var isFullyReconciled: Bool { unreconciled.isEmpty }
}

@MainActor
enum CommitmentReconciliationEngine {
    /// Every commitment with an occurrence in the period, reconciled against what the register holds.
    static func reconciliations(
        period: AccountingPeriod,
        today: CivilDate,
        in context: ModelContext
    ) throws -> [CommitmentReconciliation] {
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)
        let obligations = try CommitmentCapacity.obligations(
            period: period,
            today: today,
            payments: payments,
            in: context
        )
        return obligations.map { obligation in
            let linked = payments[obligation.commitmentID] ?? []
            let currencyCode = obligation.scheduledAmount?.currencyCode
            let counted = currencyCode.map { code in
                linked.filter { $0.amount.currencyCode == code }
            } ?? []
            let notCounted = linked.filter { payment in
                guard let currencyCode else { return true }
                return payment.amount.currencyCode != currencyCode
            }
            let paidTotal = counted.reduce(Decimal(0)) { $0 + $1.settledAmount }
            let scheduledTotal = obligation.totalScheduledAmount
            let outstanding = scheduledTotal.map { max(Decimal(0), $0 - paidTotal) }
            let overpaid = scheduledTotal.map { max(Decimal(0), paidTotal - $0) } ?? 0
            let reason: CommitmentReconciliationGap = currencyCode == nil
                ? .commitmentHasNoAmount
                : .recordedInAnotherCurrency
            return CommitmentReconciliation(
                commitmentID: obligation.commitmentID,
                name: obligation.name,
                currencyCode: currencyCode,
                occurrenceCount: obligation.occurrenceCount,
                scheduledAmount: obligation.scheduledAmount,
                scheduledTotal: scheduledTotal,
                payments: counted,
                paidTotal: paidTotal,
                outstanding: outstanding,
                overpaid: overpaid,
                state: obligation.state,
                unreconciled: notCounted.map {
                    UnreconciledPayment(id: $0.id, dateISO: $0.dateISO, amount: $0.amount, reason: reason)
                }
            )
        }
    }

    /// One commitment's reconciliation for the period, when it has an occurrence in it.
    static func reconciliation(
        commitmentID: UUID,
        period: AccountingPeriod,
        today: CivilDate,
        in context: ModelContext
    ) throws -> CommitmentReconciliation? {
        try reconciliations(period: period, today: today, in: context)
            .first { $0.commitmentID == commitmentID }
    }
}
