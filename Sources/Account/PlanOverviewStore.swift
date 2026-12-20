import Foundation
import SwiftData

/// FIN-18 (issue #93): the period's plan and its record on one page.
///
/// Nothing here decides a figure. Each one is read from the engine that owns it, and a figure the
/// period cannot produce carries the reason it cannot, so no screen can turn a missing input into a
/// zero (PRD-002 rule 4.4, the rule `BudgetVersusActual` already holds to).
///
/// The page is read-only. It writes nothing and adds no arithmetic of its own: where a total is
/// needed it is the one its engine already computes, so this page cannot disagree with the tests
/// that cover that engine.
enum PlanFigure: Equatable, Sendable {
    /// Counted, in every currency it touches.
    case amounts([String: Decimal])
    /// Counted, but something the period holds was left out. The reason says what was left out.
    case partial([String: Decimal], reason: String)
    /// Not counted at all, with the reason. Never a zero in its place.
    case unavailable(reason: String)

    var amountsByCurrency: [String: Decimal]? {
        switch self {
        case .amounts(let amounts), .partial(let amounts, _): return amounts
        case .unavailable: return nil
        }
    }

    /// The reason this figure is not a complete count, or nil when it is one.
    var unavailableReason: String? {
        switch self {
        case .amounts: return nil
        case .partial(_, let reason): return reason
        case .unavailable(let reason): return reason
        }
    }

    /// Whether the figure is a count of something, complete or partial.
    var isCounted: Bool { amountsByCurrency != nil }
}

/// The period's plan and its record, as one page reads them.
struct PlanOverview: Equatable, Sendable {
    /// What the period is, stated plainly: nothing in it, still running, or answered and closed.
    enum PeriodState: String, Equatable, Sendable {
        case empty
        case inProgress
        case completed
    }

    var periodStartISO: String
    var periodEndISO: String
    /// The period's own label, from the accounting calendar.
    var periodLabel: String
    var state: PeriodState

    /// The plan side (FIN-03 and FIN-05).
    var expectedIncome: PlanFigure
    var committedObligations: PlanFigure
    var allocated: PlanFigure
    /// What the plan leaves: expected income less commitments and allocations, per currency.
    var unallocated: PlanFigure
    /// What can still be put into an allocation: unallocated income plus what carried in.
    var available: PlanFigure

    /// The record side (FIN-07 and FIN-09).
    var receivedIncome: PlanFigure
    var actualSpending: PlanFigure

    /// What is next due from today, soonest first, from the same forecast the commitments overview
    /// reads. Dates and names only: the amount belongs to the commitment, not to this page.
    var upcoming: [ForecastItem]
    /// Each category's plan beside its record, with the state the comparison engine gives it.
    var categories: [CategoryPlanVersusActual]
    /// The figures this period cannot produce, each with its reason.
    var gaps: [BudgetVersusActualGap]

    /// Every currency the page touches, sorted, so a view renders each total once and converts none.
    var currencyCodes: [String] {
        var codes = Set<String>()
        for figure in [expectedIncome, committedObligations, allocated, unallocated, available, receivedIncome, actualSpending] {
            if let amounts = figure.amountsByCurrency { codes.formUnion(amounts.keys) }
        }
        for category in categories {
            codes.insert(category.currencyCode)
        }
        return codes.sorted()
    }

    /// Nothing is planned and nothing is recorded. The page says so rather than showing zeros.
    var isEmpty: Bool { state == .empty }
}

/// Reads the page from stored data. Read-only: nothing here inserts, edits or deletes a record.
@MainActor
enum PlanOverviewStore {
    /// How many upcoming items the page shows, matching the commitments overview.
    static let upcomingLimit = 3

    static func overview(
        today: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> PlanOverview {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let account = try MonthlyAccountStore.overview(for: period, in: context)
        let report = try BudgetVersusActualEngine.report(period: period, today: today, in: context)
        let expectedIncome = try BudgetManagement.expectedIncomeTotals(period: period, in: context)
        let actuals = try TransactionManagement.actuals(in: period, in: context)
        let forecast = try ForecastStore.forecast(today: today, accountingDay: accountingDay, in: context)
        let budget = try BudgetManagement.budget(for: period, in: context)
        let summary = try budget.map { try BudgetManagement.summary(budgetID: $0.id, in: context) }

        let commitments = try BudgetManagement.committedObligations(period: period, in: context)
        let committedObligations: PlanFigure
        switch commitments {
        case .none:
            committedObligations = .amounts([:])
        case .amounts(let amounts):
            committedObligations = .amounts(amounts)
        case .unavailable(let reason):
            committedObligations = .unavailable(reason: reason)
        }

        // A period with no plan allocates nothing, and that is a real zero rather than a missing
        // figure. What it leaves unallocated is not counted: the summary that works it out needs a
        // plan to work it against, and this page will not invent the arithmetic in its place.
        let allocated: PlanFigure = .amounts(summary?.allocated ?? [:])
        let noPlanReason = "No plan is open for this period, so there is nothing to work the income against."
        let unallocated: PlanFigure = summary.map(Self.unallocatedFigure) ?? .unavailable(reason: noPlanReason)
        let available: PlanFigure = summary.map(Self.availableFigure) ?? .unavailable(reason: noPlanReason)

        let receivedIncome: PlanFigure = report.receivedIncomeIsComplete
            ? .amounts(report.receivedIncome)
            : .partial(
                report.receivedIncome,
                reason: "Some rows the register holds could not be counted, so this total leaves out money that was recorded."
            )
        let actualSpending: PlanFigure = report.spendingIsComplete
            ? .amounts(actuals.expenses)
            : .partial(
                actuals.expenses,
                reason: "Some expense rows could not be counted, so this total leaves out money that was recorded."
            )

        // A commitment due in the period is something the page shows, so a period holding one is
        // not called empty. Without this, a period whose only content was a scheduled commitment
        // said "nothing is planned or recorded" while its own Coming up section listed it.
        let hasScheduledCommitments = forecast.contains { !$0.items.isEmpty }
        let hasAnything = report.hasBudget
            || !expectedIncome.isEmpty
            || !report.receivedIncome.isEmpty
            || actuals.expenseCount > 0
            || !report.categories.isEmpty
            || hasScheduledCommitments

        let state: PlanOverview.PeriodState
        if account.availability == .completed {
            state = .completed
        } else if hasAnything {
            state = .inProgress
        } else {
            state = .empty
        }

        return PlanOverview(
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            periodLabel: account.label,
            state: state,
            expectedIncome: .amounts(expectedIncome),
            committedObligations: committedObligations,
            allocated: allocated,
            unallocated: unallocated,
            available: available,
            receivedIncome: receivedIncome,
            actualSpending: actualSpending,
            upcoming: OverviewEngine.nextDue(from: forecast, limit: upcomingLimit),
            categories: report.categories,
            gaps: report.gaps
        )
    }

    /// The summary's unallocated figure as the page states it: a count, or the reason it cannot be
    /// counted. Never a zero in place of a missing input.
    private static func unallocatedFigure(_ summary: BudgetSummary) -> PlanFigure {
        guard let amounts = summary.unallocated else {
            return .unavailable(
                reason: summary.unallocatedUnavailableReason
                    ?? "This period's unallocated income cannot be worked out."
            )
        }
        return .amounts(amounts)
    }

    /// The summary's available figure, stated the same way.
    private static func availableFigure(_ summary: BudgetSummary) -> PlanFigure {
        guard let amounts = summary.available else {
            return .unavailable(
                reason: summary.availableUnavailableReason
                    ?? "What this period can still allocate cannot be worked out."
            )
        }
        return .amounts(amounts)
    }
}
