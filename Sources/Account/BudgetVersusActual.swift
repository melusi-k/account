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
}

/// One category's plan and record for one period, in one currency. `planned` is nil when nothing is
/// planned for the category; `actual` is what the register holds, which is a real zero when nothing
/// is recorded, and `hasRecordedMovements` says which of the two it is. The two figures are never
/// merged into one.
struct CategoryPlanVersusActual: Equatable, Identifiable, Sendable {
    var categoryID: UUID
    var name: String
    var currencyCode: String
    /// The allocation for this category in this currency, nil when none is recorded.
    var planned: Decimal?
    /// What the register recorded, net of refunds. Zero when nothing is recorded.
    var actual: Decimal
    /// Whether the register holds any movement for this category in this currency.
    var hasRecordedMovements: Bool
    /// Planned less actual, nil when there is no plan to compare against.
    var remaining: Decimal?
    /// What the record is beyond the plan, nil when it is not beyond it or there is no plan.
    var overPlan: Decimal?
    var state: CategoryComparisonState

    var id: String { "\(categoryID.uuidString)-\(currencyCode)" }
}

/// A figure this period cannot produce, with the reason. A screen shows the reason; it never shows a
/// zero in place of a missing input (rule 4.4).
struct BudgetVersusActualGap: Equatable, Identifiable, Sendable {
    enum Subject: String, Sendable {
        case budget
        case plannedIncome
        case receivedIncomeWithoutExpectation
        case committedObligations
        case paidAndOutstandingCommitments
        case unreconciledPayments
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
    /// Income the register recorded in the period, per currency.
    var receivedIncome: [String: Decimal]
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

        // Commitments: what the plan counts, what the register paid, what is left.
        let committedTotals = try BudgetManagement.committedObligations(period: period, in: context)
        if let reason = committedTotals.unavailableReason {
            gaps.append(BudgetVersusActualGap(subject: .committedObligations, reason: reason))
        }

        var paidAgainstCommitments: [String: Decimal] = [:]
        var outstandingCommitments: [String: Decimal] = [:]
        var uncountedCommitments: [String] = []
        var unreconciledPayments: [String] = []
        for line in try CommitmentReconciliationEngine.reconciliations(period: period, today: today, in: context) {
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
        if !unreconciledPayments.isEmpty {
            gaps.append(BudgetVersusActualGap(
                subject: .unreconciledPayments,
                reason: "These recorded payments could not be counted against a commitment, so the paid and outstanding totals leave them out: \(unreconciledPayments.sorted().joined(separator: "; "))."
            ))
        }

        // Categories: the union of what is planned and what is recorded.
        var plannedByCategory: [UUID: [String: Decimal]] = [:]
        if let budget {
            for allocation in try BudgetManagement.allocations(forBudgetID: budget.id, in: context) {
                guard let amount = allocation.amount else { continue }
                plannedByCategory[allocation.categoryID, default: [:]][amount.currencyCode, default: 0] += amount.decimalValue
            }
        }

        var categoryIDs = Set(plannedByCategory.keys)
        categoryIDs.formUnion(actuals.byCategory.keys)

        var rows: [CategoryPlanVersusActual] = []
        for categoryID in categoryIDs {
            let plannedRow = plannedByCategory[categoryID] ?? [:]
            let recordedRow = actuals.byCategory[categoryID] ?? [:]
            var codes = Set(plannedRow.keys)
            codes.formUnion(recordedRow.keys)
            let name = try FinancialCategoryManagement.record(id: categoryID, in: context)?.name
                ?? "Category no longer available"

            for code in codes.sorted() {
                let planned = plannedRow[code]
                let recorded = recordedRow[code]
                let actual = recorded ?? 0
                let state: CategoryComparisonState
                if planned == nil {
                    state = .recordedWithoutPlan
                } else if recorded == nil {
                    state = .plannedWithoutRecord
                } else {
                    state = .plannedAndRecorded
                }
                rows.append(CategoryPlanVersusActual(
                    categoryID: categoryID,
                    name: name,
                    currencyCode: code,
                    planned: planned,
                    actual: actual,
                    hasRecordedMovements: recorded != nil,
                    remaining: planned.map { $0 - actual },
                    overPlan: planned.map { max(Decimal(0), actual - $0) },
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
            receivedIncome: actuals.income,
            incomeDifference: incomeDifference,
            committedObligations: committedTotals.amountsByCurrency,
            paidAgainstCommitments: paidAgainstCommitments,
            paidAgainstCommitmentsIsComplete: unreconciledPayments.isEmpty,
            outstandingCommitments: uncountedCommitments.isEmpty ? outstandingCommitments : nil,
            outstandingCommitmentsIsComplete: unreconciledPayments.isEmpty && uncountedCommitments.isEmpty,
            categories: rows,
            gaps: gaps
        )
    }
}
