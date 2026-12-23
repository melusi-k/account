import Foundation
import SwiftData

/// A budget's allocated totals with the row counts they rest on (#89). Both come from one read of
/// the allocations, so a stated total and its count cannot come from different reads.
struct AllocationTotals: Equatable, Sendable {
    var totals: [String: Decimal] = [:]
    var counts: [String: Int] = [:]
    /// Allocation rows whose amount could not be read. While one exists the totals leave money out
    /// and the period states no allocation rather than a figure that is quietly smaller.
    var unreadableRowCount: Int = 0
}

/// FIN-05 (issue #80): the lifecycle of a period's budget and its category allocations, and the
/// figures the plan is judged by. Every operation is atomic and leaves the store consistent; the
/// caller owns the `ModelContext`. Three rules run through all of it:
/// - One budget per accounting period (FIN-02 section 5.4, rule 4.3).
/// - An allocation is an intention: it creates no transaction, moves no money, and never counts as
///   actual spending or income.
/// - A completed period, and a completed budget, are history: nothing here edits either.
@MainActor
enum BudgetManagement {
    // MARK: Reading

    static func budgets(in context: ModelContext) throws -> [BudgetRecord] {
        try context.fetch(FetchDescriptor<BudgetRecord>(
            sortBy: [SortDescriptor(\.periodStartISO)]
        ))
    }

    static func budget(id: UUID, in context: ModelContext) throws -> BudgetRecord? {
        let target = id
        return try context.fetch(FetchDescriptor<BudgetRecord>(
            predicate: #Predicate { $0.id == target }
        )).first
    }

    /// The period's budget, if one has been opened.
    static func budget(for period: AccountingPeriod, in context: ModelContext) throws -> BudgetRecord? {
        let start = period.startDate.iso8601
        let end = period.endDate.iso8601
        return try context.fetch(FetchDescriptor<BudgetRecord>(
            predicate: #Predicate { $0.periodStartISO == start && $0.periodEndISO == end }
        )).first
    }

    static func allocations(forBudgetID budgetID: UUID, in context: ModelContext) throws -> [BudgetAllocationRecord] {
        let target = budgetID
        return try context.fetch(FetchDescriptor<BudgetAllocationRecord>(
            predicate: #Predicate { $0.budgetID == target }
        ))
    }

    /// One category's allocation in one budget, if it has one. A category with no allocation is
    /// unplanned, which is not the same as a zero plan (section 5.5).
    static func allocation(budgetID: UUID, categoryID: UUID, in context: ModelContext) throws -> BudgetAllocationRecord? {
        let budget = budgetID
        let category = categoryID
        return try context.fetch(FetchDescriptor<BudgetAllocationRecord>(
            predicate: #Predicate { $0.budgetID == budget && $0.categoryID == category }
        )).first
    }

    // MARK: Budget lifecycle

    /// Opens the period's budget, or returns the one that is already open. One budget per period is
    /// the invariant, so opening twice is not an error: it is the same plan.
    @discardableResult
    static func openBudget(
        period: AccountingPeriod,
        in context: ModelContext,
        now: Date = .now
    ) throws -> BudgetRecord {
        if let existing = try budget(for: period, in: context) { return existing }
        guard try !IncomeManagement.isCompleted(period, in: context) else {
            throw BudgetError.completedPeriodRequiresAmendment
        }
        let record = BudgetRecord(
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Completes the budget: from here its allocations are frozen (FIN-10 writes the review
    /// snapshot and passes its identifier in). A budget is completed once.
    static func markCompleted(
        id: UUID,
        completedAt: Date = .now,
        completedSnapshotID: UUID? = nil,
        in context: ModelContext
    ) throws {
        guard let record = try budget(id: id, in: context) else { throw BudgetError.budgetNotFound }
        guard !record.isCompleted else { throw BudgetError.completedBudgetIsImmutable }
        try context.transaction {
            record.statusRawValue = BudgetStatus.completed.rawValue
            record.completedAt = completedAt
            record.completedSnapshotID = completedSnapshotID
            record.updatedAt = completedAt
        }
    }

    /// Removes an open budget and its allocations. A completed budget is history and stays.
    static func deleteBudget(id: UUID, in context: ModelContext) throws {
        guard let record = try budget(id: id, in: context) else { throw BudgetError.budgetNotFound }
        guard !record.isCompleted else { throw BudgetError.completedBudgetIsImmutable }
        if let period = record.period {
            guard try !IncomeManagement.isCompleted(period, in: context) else {
                throw BudgetError.completedPeriodRequiresAmendment
            }
        }
        let children = try allocations(forBudgetID: id, in: context)
        try context.transaction {
            for child in children { context.delete(child) }
            context.delete(record)
        }
    }

    // MARK: Allocations

    /// Sets the planned amount for one category in one budget: inserts it, or updates the amount,
    /// currency and note of the allocation that is already there. Open-period edits are the user's
    /// current intent, so they apply in place; a completed budget refuses them.
    @discardableResult
    static func setAllocation(
        budgetID: UUID,
        categoryID: UUID,
        amount: DecimalAmount,
        note: String? = nil,
        in context: ModelContext,
        now: Date = .now
    ) throws -> BudgetAllocationRecord {
        guard let budget = try budget(id: budgetID, in: context) else { throw BudgetError.budgetNotFound }
        guard let period = budget.period else { throw BudgetError.budgetNotFound }
        guard !budget.isCompleted else { throw BudgetError.completedBudgetIsImmutable }
        guard try !IncomeManagement.isCompleted(period, in: context) else {
            throw BudgetError.completedPeriodRequiresAmendment
        }
        let validated = try BudgetRules.validateAmount(amount)

        guard let category = try FinancialCategoryManagement.record(id: categoryID, in: context) else {
            throw BudgetError.categoryNotFound
        }
        // The category must exist, must not be archived, and must permit a budget line.
        try FinancialCategoryRules.validate(category, for: .budgetAllocation)

        let expectedCurrencies = Set(try expectedIncomeTotals(period: period, in: context).keys)
        let existing = try allocation(budgetID: budgetID, categoryID: categoryID, in: context)
        let allocatedCurrencies = Set(
            try allocations(forBudgetID: budgetID, in: context)
                .filter { $0.id != existing?.id }
                .map(\.currencyCode)
        )
        try BudgetRules.validateCurrency(
            validated.currencyCode,
            expectedCurrencies: expectedCurrencies,
            allocatedCurrencies: allocatedCurrencies
        )

        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedNote = (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote

        if let existing {
            try context.transaction {
                existing.amountCanonical = validated.canonicalValue
                existing.currencyCode = validated.currencyCode
                existing.note = storedNote
                existing.updatedAt = now
            }
            return existing
        }
        let record = BudgetAllocationRecord(
            budgetID: budgetID,
            categoryID: categoryID,
            amountCanonical: validated.canonicalValue,
            currencyCode: validated.currencyCode,
            note: storedNote,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Removes one planned amount. The category becomes unplanned, which is a fact about the plan,
    /// not a zero: nothing else changes.
    static func removeAllocation(id: UUID, in context: ModelContext, now: Date = .now) throws {
        let target = id
        guard let record = try context.fetch(FetchDescriptor<BudgetAllocationRecord>(
            predicate: #Predicate { $0.id == target }
        )).first else { throw BudgetError.allocationNotFound }
        guard let budget = try budget(id: record.budgetID, in: context) else { throw BudgetError.budgetNotFound }
        guard !budget.isCompleted else { throw BudgetError.completedBudgetIsImmutable }
        if let period = budget.period {
            guard try !IncomeManagement.isCompleted(period, in: context) else {
                throw BudgetError.completedPeriodRequiresAmendment
            }
        }
        try context.transaction {
            context.delete(record)
        }
    }

    // MARK: Figures

    /// Expected income for the period, per currency. FIN-03 owns the expectation records; this is
    /// the same figure the income screen shows, read rather than recomputed.
    static func expectedIncomeTotals(period: AccountingPeriod, in context: ModelContext) throws -> [String: Decimal] {
        try IncomeManagement.expectedTotals(in: context, period: period)
    }

    /// Balances carried into the period, per currency (FIN-12). Read from the confirmed events, the
    /// same records the rollover screen reads, so the plan and that screen cannot disagree.
    static func carriedInTotals(period: AccountingPeriod, in context: ModelContext) throws -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for event in try RolloverManagement.events(intoPeriodStarting: period.startDate.iso8601, in: context) {
            guard let amount = event.amount?.decimalValue else { continue }
            totals[event.currencyCode, default: 0] += amount
        }
        return totals
    }

    /// Total allocations for the budget, per currency (section 7: "Allocated").
    static func allocatedTotals(budgetID: UUID, in context: ModelContext) throws -> [String: Decimal] {
        try allocatedTotalsWithCounts(budgetID: budgetID, in: context).totals
    }

    /// The allocated totals and how many allocation rows each one rests on, from one read of the
    /// budget's allocations, so a stated allocation and its count can never disagree (#89). A row
    /// whose amount cannot be read is counted rather than dropped in silence: while one exists the
    /// totals leave money out and are not a total.
    static func allocatedTotalsWithCounts(
        budgetID: UUID,
        in context: ModelContext
    ) throws -> AllocationTotals {
        var result = AllocationTotals()
        for allocation in try allocations(forBudgetID: budgetID, in: context) {
            guard let amount = allocation.amount else {
                result.unreadableRowCount += 1
                continue
            }
            result.totals[amount.currencyCode, default: 0] += amount.decimalValue
            result.counts[amount.currencyCode, default: 0] += 1
        }
        return result
    }

    /// What the period's commitments consume of the plan (rule 4.8, contract C3). FIN-06 counts
    /// them from the commitments that already exist, under the Phase 1 eligibility rules, so the
    /// user never re-enters one as a budget line. A commitment with no amount makes the figure
    /// unavailable rather than quietly smaller.
    static func committedObligations(
        period: AccountingPeriod,
        in context: ModelContext
    ) throws -> CommittedObligationTotals {
        try CommitmentCapacity.committedTotals(period: period, in: context)
    }

    /// The plan's figures: expected income, committed obligations, allocations and the unallocated
    /// remainder, each per currency. Unallocated is unavailable, with the reason stated, when there
    /// is no expected income for the period or when the committed obligations are not known; it is
    /// never shown as zero (rule 4.4, contract C2).
    static func summary(budgetID: UUID, in context: ModelContext) throws -> BudgetSummary {
        guard let budget = try budget(id: budgetID, in: context) else { throw BudgetError.budgetNotFound }
        guard let period = budget.period else { throw BudgetError.budgetNotFound }

        let expected = try expectedIncomeTotals(period: period, in: context)
        let allocated = try allocatedTotals(budgetID: budgetID, in: context)
        let committed = try committedObligations(period: period, in: context)
        let carriedIn = try carriedInTotals(period: period, in: context)

        var unallocated: [String: Decimal]?
        var unallocatedReason: String?
        var available: [String: Decimal]?
        var availableReason: String?
        if let committedAmounts = committed.amountsByCurrency {
            if expected.isEmpty {
                // Unallocated is an income figure, and with no income expected there is no figure to
                // state. What can still be allocated is a different question, and it has an answer:
                // nothing expected, less what is committed and planned, plus what carried in.
                unallocated = nil
                unallocatedReason = "No expected income is recorded for this period."
            } else {
                var totals: [String: Decimal] = [:]
                var codes = Set(expected.keys)
                codes.formUnion(allocated.keys)
                codes.formUnion(committedAmounts.keys)
                for code in codes {
                    totals[code] = (expected[code] ?? 0) - (committedAmounts[code] ?? 0) - (allocated[code] ?? 0)
                }
                unallocated = totals
            }
            // Available is what the period has to allocate: expected income (zero when none is
            // recorded) less commitments and allocations, plus the balances carried in. Missing
            // income counts as zero rather than skipping the subtraction, so a period with 1000
            // carried in and 5000 already planned shows -4000 and says it is overspent, instead of
            // showing a positive 1000 and hiding the overspend.
            var availableTotals: [String: Decimal] = [:]
            var availableCodes = Set(expected.keys)
            availableCodes.formUnion(allocated.keys)
            availableCodes.formUnion(committedAmounts.keys)
            availableCodes.formUnion(carriedIn.keys)
            for code in availableCodes {
                availableTotals[code] = (expected[code] ?? 0)
                    - (committedAmounts[code] ?? 0)
                    - (allocated[code] ?? 0)
                    + (carriedIn[code] ?? 0)
            }
            if availableTotals.isEmpty {
                available = nil
                availableReason = "No expected income is recorded for this period, nothing is allocated and nothing was carried into it."
            } else {
                available = availableTotals
                availableReason = nil
            }
        } else {
            unallocated = nil
            unallocatedReason = committed.unavailableReason
            available = nil
            availableReason = committed.unavailableReason
        }

        return BudgetSummary(
            budgetID: budget.id,
            periodStartISO: budget.periodStartISO,
            periodEndISO: budget.periodEndISO,
            isCompleted: budget.isCompleted,
            expectedIncome: expected,
            committedObligations: committed.amountsByCurrency,
            committedObligationsUnavailableReason: committed.unavailableReason,
            allocated: allocated,
            carriedIn: carriedIn,
            unallocated: unallocated,
            unallocatedUnavailableReason: unallocatedReason,
            available: available,
            availableUnavailableReason: availableReason
        )
    }
}
