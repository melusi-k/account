import Foundation
import SwiftData

// FIN-05 (issue #80): the period's plan. A budget belongs to exactly one accounting period and
// holds one planned amount per financial category. FIN-02 sections 5.4 and 5.5 define the records;
// PRD-002 rules 4.3 (budgets and allocation rules) and 4.4 (unallocated money) define the
// behaviour. The one rule that governs this file: an allocation is an intention, never money.

// MARK: - Records

/// One budget per accounting period (FIN-02 section 5.4). The period pair is the identity: at most
/// one budget exists for a period, and the pair comes from the accounting calendar at open time.
/// A completed budget and its allocations are immutable; corrections go through the amendment flow.
@Model
final class BudgetRecord {
    @Attribute(.unique) var id: UUID
    var periodStartISO: String
    var periodEndISO: String
    var statusRawValue: String
    var completedAt: Date?
    var completedSnapshotID: UUID?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        periodStartISO: String,
        periodEndISO: String,
        statusRawValue: String = BudgetStatus.open.rawValue,
        completedAt: Date? = nil,
        completedSnapshotID: UUID? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.statusRawValue = statusRawValue
        self.completedAt = completedAt
        self.completedSnapshotID = completedSnapshotID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var status: BudgetStatus? { BudgetStatus(rawValue: statusRawValue) }

    var isCompleted: Bool { statusRawValue == BudgetStatus.completed.rawValue }

    var periodStart: CivilDate? { try? CivilDate(iso8601: periodStartISO) }

    var periodEnd: CivilDate? { try? CivilDate(iso8601: periodEndISO) }

    var period: AccountingPeriod? {
        guard let periodStart, let periodEnd else { return nil }
        return try? AccountingPeriod(startDate: periodStart, endDate: periodEnd)
    }
}

/// One planned amount for one category in one budget (FIN-02 section 5.5). An allocation creates
/// no transaction and moves no money: it records what the user intends to spend or save in that
/// category this period.
@Model
final class BudgetAllocationRecord {
    @Attribute(.unique) var id: UUID
    var budgetID: UUID
    var categoryID: UUID
    var amountCanonical: String
    var currencyCode: String
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        budgetID: UUID,
        categoryID: UUID,
        amountCanonical: String,
        currencyCode: String,
        note: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.budgetID = budgetID
        self.categoryID = categoryID
        self.amountCanonical = amountCanonical
        self.currencyCode = currencyCode
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var amount: DecimalAmount? {
        try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode)
    }
}

// MARK: - Kinds

enum BudgetStatus: String, CaseIterable, Sendable {
    case open
    case completed
}

// MARK: - Committed obligations

/// What the period's committed obligations are, as far as FIN-05 can honestly say. Counting them is
/// FIN-06's work (rule 4.8: eligible commitments consume capacity automatically under the Phase 1
/// eligibility rules). Until it lands, a period with eligible commitments reports that the figure is
/// unavailable with the reason stated, and a period with none reports a real zero. No amount is
/// ever guessed from a commitment's stored figure.
enum CommittedObligationTotals: Equatable, Sendable {
    /// Nothing is due in the period: a real zero, not a missing input.
    case none
    /// Counted, per currency.
    case amounts([String: Decimal])
    /// There are commitments in the period but their amounts are not integrated yet.
    case unavailable(reason: String)

    var amountsByCurrency: [String: Decimal]? {
        switch self {
        case .none: return [:]
        case .amounts(let totals): return totals
        case .unavailable: return nil
        }
    }

    var unavailableReason: String? {
        switch self {
        case .unavailable(let reason): return reason
        case .none, .amounts: return nil
        }
    }
}

// MARK: - Summary

/// What one budget looks like now: the expectations it plans against, what is allocated, and what
/// is left. Every figure is per currency: nothing is converted here (rule C7 owns conversion).
struct BudgetSummary: Equatable {
    var budgetID: UUID
    var periodStartISO: String
    var periodEndISO: String
    var isCompleted: Bool
    /// Expected income for the period, per currency (FIN-02 section 7).
    var expectedIncome: [String: Decimal]
    /// Committed obligations, per currency, when they are known.
    var committedObligations: [String: Decimal]?
    /// Why the committed obligations are not known, when they are not.
    var committedObligationsUnavailableReason: String?
    /// Total allocations, per currency (section 7: "Allocated").
    var allocated: [String: Decimal]
    /// Balances carried into this period from the one before, per currency (FIN-12). They are not
    /// income and are not folded into `unallocated`: a carried surplus is money the period may spend
    /// on a category, not money it expects to receive.
    var carriedIn: [String: Decimal]
    /// Income left after commitments and allocations, per currency. Nil when it cannot be computed,
    /// and then the reason is stated: it is never shown as zero (rule 4.4). This figure is income
    /// only; what a person can actually still allocate is `available`.
    var unallocated: [String: Decimal]?
    var unallocatedUnavailableReason: String?
    /// What this period can still put into an allocation: unallocated income plus the balances carried
    /// in from the period before (FIN-12), per currency. Nil when the income side cannot be counted,
    /// and then the reason is stated. A period with no expected income and a carried balance shows
    /// that balance here rather than reporting that nothing is recorded.
    var available: [String: Decimal]?
    var availableUnavailableReason: String?

    /// Every currency the plan touches, sorted, so a view can render each total once.
    var currencyCodes: [String] {
        var codes = Set(expectedIncome.keys)
        codes.formUnion(allocated.keys)
        codes.formUnion(carriedIn.keys)
        if let committedObligations {
            codes.formUnion(committedObligations.keys)
        }
        return codes.sorted()
    }

    /// A negative unallocated amount is a shortfall: a fact about the plan, stated in neutral
    /// words, never an error and never silently clamped (rule 4.4, contract C1).
    var isShortfall: Bool {
        guard let unallocated else { return false }
        return unallocated.values.contains { $0 < 0 }
    }

    /// Whether more is planned for the period than it has to allocate: expected income plus what
    /// carried in, less commitments and allocations, has gone negative. Stated plainly, never
    /// clamped, and never hidden behind a positive income figure.
    var isOverspent: Bool {
        guard let available else { return false }
        return available.values.contains { $0 < 0 }
    }
}

// MARK: - Errors

enum BudgetError: Error, Equatable {
    case budgetNotFound
    case allocationNotFound
    case categoryNotFound
    case completedBudgetIsImmutable
    case completedPeriodRequiresAmendment
    case amountNotPositive
    case invalidAmountText
    case ambiguousAmountSeparator
    case currencyNotInPlan(expected: [String], given: String)
    case invalidAccountingDay
}

// MARK: - Rules

enum BudgetRules {
    /// PRD-002 rule 4.1: a budget belongs to the period the accounting calendar gives its start.
    static func period(containing date: CivilDate, accountingDay: Int) throws -> AccountingPeriod {
        guard (1...31).contains(accountingDay) else { throw BudgetError.invalidAccountingDay }
        return try AccountingCalendarEngine.period(containing: date, accountingDay: accountingDay)
    }

    /// A planned amount is a positive figure. Zero is not a plan: a category with no allocation is
    /// unplanned, which is a different statement (rule 4.3, section 5.5).
    static func validateAmount(_ amount: DecimalAmount) throws -> DecimalAmount {
        guard amount.decimalValue > 0 else { throw BudgetError.amountNotPositive }
        return amount
    }

    /// The currency assumption of a plan. An allocation may not quietly introduce a currency the
    /// period does not already plan in: when expected income is recorded in exactly one currency,
    /// that is the plan's currency; when several are recorded, each is allowed; when none is
    /// recorded yet, the first allocation sets the assumption and later ones must match it.
    static func validateCurrency(
        _ currencyCode: String,
        expectedCurrencies: Set<String>,
        allocatedCurrencies: Set<String>
    ) throws {
        if expectedCurrencies.count == 1, let only = expectedCurrencies.first {
            guard currencyCode == only else {
                throw BudgetError.currencyNotInPlan(expected: [only], given: currencyCode)
            }
            return
        }
        if expectedCurrencies.count > 1 {
            guard expectedCurrencies.contains(currencyCode) else {
                throw BudgetError.currencyNotInPlan(expected: expectedCurrencies.sorted(), given: currencyCode)
            }
            return
        }
        // No expected income recorded: the first allocation establishes the assumption.
        if let established = allocatedCurrencies.first, !allocatedCurrencies.contains(currencyCode) {
            throw BudgetError.currencyNotInPlan(expected: allocatedCurrencies.sorted(), given: currencyCode)
        }
        if !allocatedCurrencies.isEmpty, !allocatedCurrencies.contains(currencyCode) {
            throw BudgetError.currencyNotInPlan(expected: allocatedCurrencies.sorted(), given: currencyCode)
        }
    }
}

// FIN-12 (issue #87): a carried balance is a recorded event, never a silent adjustment. The default
// rule carries nothing; when a category does carry, the amount is signed, keeps its own currency,
// and names both periods, so the money is traceable to where it came from. An event points at the
// period that closed and the period that opened; it never rewrites the completed period it reads.

/// One category's closing balance carried from one period into the next (FIN-12, rule 4.5,
/// FIN-D04, domain model section 5.9). The default reset behaviour writes no records here.
@Model
final class RolloverEventRecord {
    @Attribute(.unique) var id: UUID
    var categoryID: UUID
    var fromPeriodStartISO: String
    var toPeriodStartISO: String
    /// Signed: positive is money planned and not spent, negative is spending beyond the plan.
    var amountCanonical: String
    var currencyCode: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        categoryID: UUID,
        fromPeriodStartISO: String,
        toPeriodStartISO: String,
        amountCanonical: String,
        currencyCode: String,
        createdAt: Date = .now
    ) {
        self.id = id
        self.categoryID = categoryID
        self.fromPeriodStartISO = fromPeriodStartISO
        self.toPeriodStartISO = toPeriodStartISO
        self.amountCanonical = amountCanonical
        self.currencyCode = currencyCode
        self.createdAt = createdAt
    }

    /// The carried amount, nil when the stored value cannot be read. An unreadable amount is never
    /// silently treated as zero: a rollover the user cannot read is a rollover they should be told
    /// about, not one that quietly disappears.
    var amount: DecimalAmount? {
        try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode)
    }
}

/// One category's rollover choice (FIN-12, issue #87): reset, the default, or carry the closing
/// balance forward. A category with no record here is on the default, so reset writes nothing and an
/// empty table means nothing carries. The rule lives in the store, not in a setting, so a backup
/// carries it and a restore cannot quietly turn a carrying category back into a resetting one.
@Model
final class RolloverRuleRecord {
    @Attribute(.unique) var id: UUID
    /// One rule per category.
    @Attribute(.unique) var categoryID: UUID
    /// A `RolloverRule` raw value.
    var ruleRawValue: String
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        categoryID: UUID,
        rule: RolloverRule,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.categoryID = categoryID
        self.ruleRawValue = rule.rawValue
        self.updatedAt = updatedAt
    }

    /// The rule, nil when the stored value is not one this build knows. An unknown rule is never read
    /// as reset: a category the user set to carry must not silently stop carrying.
    var rule: RolloverRule? {
        RolloverRule(rawValue: ruleRawValue)
    }
}
