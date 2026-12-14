import Foundation
import SwiftData

// FIN-09 (issue #84): budget versus actual. What the period planned, what the register recorded,
// what is left and what cannot honestly be said. FIN-02 section 7 defines planned, actual and
// outstanding; PRD-002 rules 4.3 to 4.7 define the arithmetic and the separation; FIN-08 owns the
// reconciliation this reads for commitments. The rule that governs this file: a plan is an
// intention and an actual is a record, and the two are never added together, substituted for one
// another, or made to look like each other.

// MARK: - Rows

/// How one category's plan and record compare in one currency. The state names what is known, so a
/// screen never has to infer it from a nil.
enum CategoryComparisonState: String, Equatable, Sendable {
    /// A planned amount and recorded movements.
    case plannedAndRecorded
    /// A planned amount and nothing recorded in the period.
    case plannedWithoutRecord
    /// Recorded movements with no planned amount.
    case recordedWithoutPlan
    /// A savings category with recorded contributions and no planned amount (FIN-11). The money is
    /// real and the row is kept, so the rows still add up to the register, but it is a saving rather
    /// than a plan missed: no screen may read it as overspending, and it cannot make a kept month
    /// look missed.
    case savedWithoutPlan
    /// A balance carried in from the period before (FIN-12) and nothing planned for the category.
    /// The opening balance is real money, so the row is kept even though there is no allocation to
    /// compare it against.
    case carriedInWithoutPlan
}

/// One category's plan and record for one period, in one currency. `planned` is nil when nothing is
/// planned for the category; `actual` is what the register holds, which is a real zero when nothing
/// is recorded, and `hasRecordedMovements` says which of the two it is. The two figures are never
/// merged into one. `opening` is the balance carried in from the period before (FIN-12): a record of
/// what happened, kept beside the plan rather than folded into it, so the allocation stays the only
/// figure the user sets for this period.
struct CategoryPlanVersusActual: Equatable, Identifiable, Sendable {
    var categoryID: UUID
    var name: String
    var currencyCode: String
    /// The balance carried into this period from the one before, nil when nothing carried.
    var opening: Decimal?
    /// The allocation for this category in this currency, nil when none is recorded.
    var planned: Decimal?
    /// What the register recorded, net of refunds. Zero when nothing is recorded.
    var actual: Decimal
    /// Whether the register holds any movement for this category in this currency.
    var hasRecordedMovements: Bool
    var state: CategoryComparisonState

    /// The balance left when the period closes: the opening balance plus the allocation less what the
    /// register recorded. Nil when there is neither a carried balance nor a plan, because a closing
    /// figure with nothing behind it is not a number (rule 4.4).
    var closing: Decimal? {
        guard opening != nil || planned != nil else { return nil }
        return (opening ?? 0) + (planned ?? 0) - actual
    }

    /// What the record is beyond the opening balance and the plan together, nil when it is not beyond
    /// them. A carried surplus is money this period may spend on the category, so going past it is
    /// what "over" means: going past the allocation alone is not over plan while the surplus lasts.
    var overPlan: Decimal? {
        guard let balance = closing, balance < 0 else { return nil }
        return -balance
    }

    var id: String { "\(categoryID.uuidString)-\(currencyCode)" }
}

/// A figure this period cannot produce, with the reason. A screen shows the reason; it never shows a
/// zero in place of a missing input (rule 4.4).
struct BudgetVersusActualGap: Equatable, Identifiable, Sendable {
    enum Subject: String, Sendable, CaseIterable {
        case budget
        case plannedIncome
        case receivedIncomeWithoutExpectation
        case unreadableReceivedIncome
        /// An expense row whose amount cannot be read, so the spending figures leave it out (FIN-09).
        case unreadableSpending
        case expectedIncomeWithoutAmount
        case committedObligations
        case paidAndOutstandingCommitments
        case unreconciledPayments
        case paymentsWithoutCommitmentLine
        /// A savings contribution whose amount cannot be read (FIN-11).
        case unreadableSavingsContributions
    }

    var subject: Subject
    var reason: String

    var id: String { subject.rawValue }
}

// MARK: - Report

/// One period's plan against its record. Every figure is per currency and nothing is converted
/// (contract C7). Planned income and received income, and planned allocation and actual spending,
/// stay in separate fields on purpose: the difference is what the user is shown, never a net figure
/// that hides which side moved.
struct BudgetVersusActual: Equatable, Sendable {
    var periodStartISO: String
    var periodEndISO: String
    var hasBudget: Bool
    /// Whether the period's budget has been completed. Named for what it holds: the account's own
    /// completion is a different fact and is not what this reports.
    var isBudgetCompleted: Bool
    /// Expected income for the period (FIN-03), per currency.
    var plannedIncome: [String: Decimal]
    /// Whether every expectation was counted. False when an expected income event carries no amount,
    /// because then the planned total leaves out something the period expects.
    var plannedIncomeIsComplete: Bool
    /// Income the register recorded in the period, per currency.
    var receivedIncome: [String: Decimal]
    /// Whether every receipt the period holds was counted. False when the reader had to skip a row
    /// whose amount string or kind does not parse, because then the received income total leaves out
    /// money the register recorded while still looking finished.
    var receivedIncomeIsComplete: Bool
    /// Whether every expense row the period holds was counted. False when the reader had to skip an
    /// expense row whose amount does not parse, because then the spending totals leave out money the
    /// register recorded while still looking finished.
    var spendingIsComplete: Bool
    /// Received less planned, per currency. Present only where an expectation exists, because a
    /// difference against no expectation is not a number.
    var incomeDifference: [String: Decimal]
    /// What the period's commitments consume of the plan (FIN-06), nil when it cannot be counted.
    var committedObligations: [String: Decimal]?
    /// What the register recorded against commitments (FIN-08), per currency.
    var paidAgainstCommitments: [String: Decimal]
    /// Whether every recorded payment was counted. False when FIN-08 reported a payment it could not
    /// count, because then the paid total leaves out money the user recorded.
    var paidAgainstCommitmentsIsComplete: Bool
    /// What is still outstanding on commitments (FIN-08), nil when it cannot be counted.
    var outstandingCommitments: [String: Decimal]?
    /// Whether the outstanding total is complete. False when a commitment has no amount to compare
    /// against, or when a recorded payment could not be counted against it.
    var outstandingCommitmentsIsComplete: Bool
    var categories: [CategoryPlanVersusActual]
    var gaps: [BudgetVersusActualGap]

    /// Whether every figure the period should produce was produced.
    var isComplete: Bool { gaps.isEmpty }
}

// MARK: - Engine

@MainActor
enum BudgetVersusActualEngine {
    /// The period's plan against its record. Reads FIN-03's expectations, FIN-05's allocations,
    /// FIN-06's committed obligations, FIN-07's actuals and FIN-08's reconciliation, and writes
    /// nothing.
    static func report(
        period: AccountingPeriod,
        today: CivilDate,
        in context: ModelContext
    ) throws -> BudgetVersusActual {
        let budget = try BudgetManagement.budget(for: period, in: context)
        let plannedIncome = try BudgetManagement.expectedIncomeTotals(period: period, in: context)
        let actuals = try TransactionManagement.actuals(in: period, in: context)
        var gaps: [BudgetVersusActualGap] = []

        if budget == nil {
            gaps.append(BudgetVersusActualGap(
                subject: .budget,
                reason: "No budget is open for this period, so no allocation is planned."
            ))
        }
        if plannedIncome.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .plannedIncome,
                reason: "No expected income is recorded for this period, so received income has nothing to compare against."
            ))
        }

        // Income: a difference is only a number where an expectation exists. Receipts with no
        // expectation are a gap in their own right, per currency, not a silent omission.
        var incomeDifference: [String: Decimal] = [:]
        for (code, planned) in plannedIncome {
            incomeDifference[code] = (actuals.income[code] ?? 0) - planned
        }
        let receiptsWithoutExpectation = actuals.income.keys.filter { plannedIncome[$0] == nil }.sorted()
        if !receiptsWithoutExpectation.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .receivedIncomeWithoutExpectation,
                reason: "Income was recorded with no expected income for this period, so there is nothing to compare it against: \(receiptsWithoutExpectation.joined(separator: ", "))."
            ))
        }

        // A receipt the reader could not read is money the register holds and the total does not.
        // Counted and named here, so the total is never presented as complete when it is not.
        var unreadableIncomeParts: [String] = []
        if actuals.unreadableIncomeRowCount > 0 {
            let rows = actuals.unreadableIncomeRowCount == 1 ? "row" : "rows"
            unreadableIncomeParts.append("\(actuals.unreadableIncomeRowCount) income \(rows) whose amount could not be read")
        }
        if actuals.unreadableKindRowCount > 0 {
            let rows = actuals.unreadableKindRowCount == 1 ? "row" : "rows"
            unreadableIncomeParts.append("\(actuals.unreadableKindRowCount) \(rows) whose kind could not be read")
        }
        if !unreadableIncomeParts.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .unreadableReceivedIncome,
                reason: "Received income leaves out \(unreadableIncomeParts.joined(separator: " and ")), so the total counts only the rows that could be read."
            ))
        }

        // An expense row the reader could not read is money the register recorded and the spending
        // totals do not hold. Counted and named here, so the totals are never presented as complete
        // when they are not (FIN-09).
        if actuals.unreadableExpenseRowCount > 0 {
            let rows = actuals.unreadableExpenseRowCount == 1 ? "row" : "rows"
            gaps.append(BudgetVersusActualGap(
                subject: .unreadableSpending,
                reason: "Spending leaves out \(actuals.unreadableExpenseRowCount) expense \(rows) whose amount could not be read, so the total counts only the rows that could be read."
            ))
        }

        // An expectation with no amount is skipped by the income reader, so a currency can carry an
        // expectation and no figure. That is stated rather than presented as a complete picture.
        var expectationsWithoutAmount: [String] = []
        for event in try IncomeManagement.events(in: context, period: period) where event.expectedAmount == nil {
            if let sourceID = event.sourceID,
               let source = try IncomeManagement.source(id: sourceID, in: context) {
                expectationsWithoutAmount.append(source.name)
            } else {
                expectationsWithoutAmount.append("the expectation dated \(event.expectedDateISO)")
            }
        }
        if !expectationsWithoutAmount.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .expectedIncomeWithoutAmount,
                reason: "An expected income event with no amount cannot be counted, so the planned income total leaves it out: \(expectationsWithoutAmount.sorted().joined(separator: ", "))."
            ))
        }

        // Commitments: what the plan counts, what the register paid, what is left.
        let committedTotals = try BudgetManagement.committedObligations(period: period, in: context)
        if let reason = committedTotals.unavailableReason {
            gaps.append(BudgetVersusActualGap(subject: .committedObligations, reason: reason))
        }

        var paidAgainstCommitments: [String: Decimal] = [:]
        var outstandingCommitments: [String: Decimal] = [:]
        var uncountedCommitments: [String] = []
        var unreconciledPayments: [String] = []
        let reconciliations = try CommitmentReconciliationEngine.reconciliations(period: period, today: today, in: context)
        for line in reconciliations {
            for payment in line.unreconciled {
                unreconciledPayments.append("\(line.name): \(payment.reason.reason)")
            }
            guard let code = line.currencyCode, line.outstanding != nil else {
                uncountedCommitments.append(line.name)
                continue
            }
            if line.paidTotal != 0 {
                paidAgainstCommitments[code, default: 0] += line.paidTotal
            }
            outstandingCommitments[code, default: 0] += line.outstanding ?? 0
        }
        if !uncountedCommitments.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .paidAndOutstandingCommitments,
                reason: "These commitments have no amount, so what is paid and what is outstanding cannot be totalled: \(uncountedCommitments.sorted().joined(separator: ", "))."
            ))
        }
        // A payment that names a commitment with no line in this period is money the report would
        // otherwise leave out in silence: paid early, paid on a paused commitment, or naming a
        // commitment that no longer exists. FIN-08's reconciliation returns nothing for a commitment
        // outside the period, so this reads the period's payments itself. Detection only: no total is
        // recomputed here.
        let reconciledCommitmentIDs = Set(reconciliations.map(\.commitmentID))
        var orphanPayments: [String] = []
        var orphanPaymentsWithoutRecord = 0
        let periodLinkedPayments = try CommitmentPayments.linkedPayments(in: period, in: context)
        for (commitmentID, payments) in periodLinkedPayments where !reconciledCommitmentIDs.contains(commitmentID) {
            guard let name = try commitmentName(commitmentID, in: context) else {
                orphanPaymentsWithoutRecord += payments.count
                continue
            }
            for payment in payments {
                orphanPayments.append(
                    "\(name), \(payment.amount.canonicalValue) \(payment.amount.currencyCode) on \(payment.dateISO)"
                )
            }
        }
        var paymentsWithoutLine = orphanPayments.sorted()
        if orphanPaymentsWithoutRecord == 1 {
            paymentsWithoutLine.append("1 payment toward a commitment that no longer exists")
        } else if orphanPaymentsWithoutRecord > 1 {
            paymentsWithoutLine.append("\(orphanPaymentsWithoutRecord) payments toward commitments that no longer exist")
        }
        if !paymentsWithoutLine.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .paymentsWithoutCommitmentLine,
                reason: "These recorded payments name a commitment with no line in this period, so the paid and outstanding totals leave them out: \(paymentsWithoutLine.joined(separator: "; "))."
            ))
        }
        if !unreconciledPayments.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .unreconciledPayments,
                reason: "These recorded payments could not be counted against a commitment, so the paid and outstanding totals leave them out: \(unreconciledPayments.sorted().joined(separator: "; "))."
            ))
        }

        // A contribution the reader cannot price is money the savings section would otherwise leave
        // out while still presenting itself as complete. Counted and named, the way an unreadable
        // receipt is (FIN-11).
        var unreadableSavingsContributions = 0
        for row in try TransactionManagement.transactions(in: period, in: context) {
            guard row.kindRawValue == TransactionKind.expense.rawValue,
                  row.amount == nil,
                  let categoryID = row.categoryID,
                  try FinancialCategoryManagement.record(id: categoryID, in: context)?.kind == .savings
            else { continue }
            unreadableSavingsContributions += 1
        }
        if unreadableSavingsContributions > 0 {
            let rows = unreadableSavingsContributions == 1 ? "contribution" : "contributions"
            gaps.append(BudgetVersusActualGap(
                subject: .unreadableSavingsContributions,
                reason: "The savings figures leave out \(unreadableSavingsContributions) \(rows) whose amount could not be read, so they count only what could be read."
            ))
        }

        // Categories: the union of what is planned, what is recorded and what was carried in.
        var plannedByCategory: [UUID: [String: Decimal]] = [:]
        if let budget {
            for allocation in try BudgetManagement.allocations(forBudgetID: budget.id, in: context) {
                guard let amount = allocation.amount else { continue }
                plannedByCategory[allocation.categoryID, default: [:]][amount.currencyCode, default: 0] += amount.decimalValue
            }
        }

        // FIN-12: a balance the person confirmed into this period is its opening balance. It is read
        // here, beside the allocation, so the budget, the comparison and every review built on them
        // show the figure the rollover screen shows instead of a second, quieter version of it.
        var carriedInByCategory: [UUID: [String: Decimal]] = [:]
        for event in try RolloverManagement.events(intoPeriodStarting: period.startDate.iso8601, in: context) {
            guard let amount = event.amount?.decimalValue else { continue }
            carriedInByCategory[event.categoryID, default: [:]][event.currencyCode, default: 0] += amount
        }

        var categoryIDs = Set(plannedByCategory.keys)
        categoryIDs.formUnion(actuals.byCategory.keys)
        categoryIDs.formUnion(carriedInByCategory.keys)

        var rows: [CategoryPlanVersusActual] = []
        for categoryID in categoryIDs {
            let plannedRow = plannedByCategory[categoryID] ?? [:]
            let recordedRow = actuals.byCategory[categoryID] ?? [:]
            let carriedInRow = carriedInByCategory[categoryID] ?? [:]
            var codes = Set(plannedRow.keys)
            codes.formUnion(recordedRow.keys)
            codes.formUnion(carriedInRow.keys)
            let name = try FinancialCategoryManagement.record(id: categoryID, in: context)?.name
                ?? "Category no longer available"

            for code in codes.sorted() {
                let planned = plannedRow[code]
                let recorded = recordedRow[code]
                let carriedIn = carriedInRow[code]
                let actual = recorded ?? 0
                let state: CategoryComparisonState
                if planned == nil {
                    // A savings category is a saving, not a plan missed. The row stays in the
                    // comparison so the rows keep adding up to the register; only the state changes,
                    // which is what stops a contribution marking the month as overspent (FIN-11).
                    let kind = try FinancialCategoryManagement.record(id: categoryID, in: context)?.kind
                    if kind == .savings {
                        state = .savedWithoutPlan
                    } else if carriedIn != nil {
                        // A carried balance with nothing planned: the opening balance is real, and
                        // the row is what keeps it visible instead of dropping it from the comparison.
                        state = .carriedInWithoutPlan
                    } else {
                        state = .recordedWithoutPlan
                    }
                } else if recorded == nil {
                    state = .plannedWithoutRecord
                } else {
                    state = .plannedAndRecorded
                }
                rows.append(CategoryPlanVersusActual(
                    categoryID: categoryID,
                    name: name,
                    currencyCode: code,
                    opening: carriedIn,
                    planned: planned,
                    actual: actual,
                    hasRecordedMovements: recorded != nil,
                    state: state
                ))
            }
        }
        rows.sort { ($0.name, $0.currencyCode) < ($1.name, $1.currencyCode) }

        return BudgetVersusActual(
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            hasBudget: budget != nil,
            isBudgetCompleted: budget?.isCompleted ?? false,
            plannedIncome: plannedIncome,
            plannedIncomeIsComplete: expectationsWithoutAmount.isEmpty,
            receivedIncome: actuals.income,
            receivedIncomeIsComplete: unreadableIncomeParts.isEmpty,
            spendingIsComplete: actuals.unreadableExpenseRowCount == 0,
            incomeDifference: incomeDifference,
            committedObligations: committedTotals.amountsByCurrency,
            paidAgainstCommitments: paidAgainstCommitments,
            paidAgainstCommitmentsIsComplete: unreconciledPayments.isEmpty && paymentsWithoutLine.isEmpty,
            outstandingCommitments: uncountedCommitments.isEmpty ? outstandingCommitments : nil,
            outstandingCommitmentsIsComplete: unreconciledPayments.isEmpty
                && paymentsWithoutLine.isEmpty
                && uncountedCommitments.isEmpty,
            categories: rows,
            gaps: gaps
        )
    }

    /// The name a payment's commitment is known by, nil when the record is gone. Reading the name is
    /// all this does: the commitment's own state is FIN-06's and FIN-08's to report.
    private static func commitmentName(_ id: UUID, in context: ModelContext) throws -> String? {
        let target = id
        let descriptor = FetchDescriptor<CommitmentRecord>(
            predicate: #Predicate { $0.id == target }
        )
        return try context.fetch(descriptor).first?.name
    }
}
