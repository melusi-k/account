import Foundation

// FIN-12 (issue #87): what happens to a category's closing balance when its period ends.
//
// The default is reset: nothing carries, and a period boundary is a clean slate. Carrying is a
// decision the user made, taken per category, and it is always a signed figure with its source
// period attached, so no amount can appear in a new period without a rule that put it there.
//
// The engine reads. It is given the closed period's plan-versus-record and the next period, and it
// writes nothing at all: the source period's budget, its allocations and its completed snapshot are
// untouched by construction, which is what lets a completed period be planned against as often as
// the app needs without the historical record drifting.

/// What happens to one category's closing balance when its period ends.
enum RolloverRule: String, CaseIterable, Sendable {
    /// The default: the closing balance stays in its own period and nothing carries.
    case reset
    /// The closing balance carries into the next period as a recorded event, whatever its sign.
    case carry
}

/// A closing balance on its way into the next period. The amount is signed: a positive balance is
/// money planned and not spent, a negative one is spending beyond the plan. Neither is clamped, and
/// neither is turned into a zero.
struct RolloverCarry: Equatable, Identifiable, Sendable {
    var categoryID: UUID
    var categoryName: String
    var currencyCode: String
    /// Planned less actual for the closed period, in the category's own currency.
    var amount: Decimal
    var fromPeriodStartISO: String
    var toPeriodStartISO: String

    var id: String { "\(categoryID.uuidString)-\(currencyCode)" }
}

/// A category line that carries nothing, with the reason. A skip is stated rather than silent: the
/// rule that applied is the evidence that no amount was quietly dropped on the way across.
struct RolloverSkip: Equatable, Identifiable, Sendable {
    enum Reason: String, Sendable {
        /// The default rule applied: nothing carries.
        case resetRule
        /// The source budget is not completed, so its figures are still moving and nothing carries.
        case periodNotCompleted
        /// Nothing was planned for the category and nothing was carried into it, so there is no
        /// balance to compare a record against.
        case noAllocation
        /// Planned and actual agree exactly: there is nothing to carry, and a zero event would be noise.
        case zeroBalance
    }

    var categoryID: UUID
    var categoryName: String
    var currencyCode: String
    var reason: Reason

    var id: String { "\(categoryID.uuidString)-\(currencyCode)" }
}

/// What FIN-12 says about one period boundary: every amount that crosses, and every line that does
/// not with the rule that kept it in place.
struct RolloverPlan: Equatable, Sendable {
    var fromPeriodStartISO: String
    var fromPeriodEndISO: String
    var toPeriodStartISO: String
    var toPeriodEndISO: String
    var carries: [RolloverCarry]
    var skips: [RolloverSkip]

    /// A plan that carries nothing changes nothing about the next period.
    var carriesNothing: Bool { carries.isEmpty }

    /// What a category line carries, or nil when it carries nothing.
    func carry(categoryID: UUID, currencyCode: String) -> RolloverCarry? {
        carries.first { $0.categoryID == categoryID && $0.currencyCode == currencyCode }
    }
}

enum RolloverError: Error, Equatable {
    /// The next period does not begin the day after the source period ends.
    case periodsAreNotConsecutive
    /// The report does not describe the period it was handed as.
    case reportDoesNotMatchPeriod
}

enum BudgetRolloverEngine {
    /// The rollover plan for one period boundary.
    ///
    /// - Parameters:
    ///   - report: the closed period's plan against its record.
    ///   - sourcePeriod: the period that report describes. Checked against the report's own dates.
    ///   - nextPeriod: the period the balances would carry into.
    ///   - accountingDay: the calendar anchor, so "the next period" is the app's own definition
    ///     rather than a month guessed here.
    ///   - defaultRule: the rule for every category the user has not decided for.
    ///   - rules: the user's per-category decisions, which override the default in both directions.
    static func plan(
        from report: BudgetVersusActual,
        sourcePeriod: AccountingPeriod,
        to nextPeriod: AccountingPeriod,
        accountingDay: Int,
        defaultRule: RolloverRule = .reset,
        rules: [UUID: RolloverRule] = [:]
    ) throws -> RolloverPlan {
        guard report.periodStartISO == sourcePeriod.startDate.iso8601,
              report.periodEndISO == sourcePeriod.endDate.iso8601
        else {
            throw RolloverError.reportDoesNotMatchPeriod
        }
        // The boundary is the app's, not this file's: a plan may only move a balance one period
        // forward, along the calendar the rest of the app uses.
        let following = try AccountingCalendarEngine.nextPeriod(
            after: sourcePeriod,
            accountingDay: accountingDay
        )
        guard following == nextPeriod else {
            throw RolloverError.periodsAreNotConsecutive
        }

        var carries: [RolloverCarry] = []
        var skips: [RolloverSkip] = []

        for line in report.categories.sorted(by: lineOrder) {
            // A completed budget is history and its figures are final. An open one is still moving,
            // and carrying a balance out of a period that has not closed would put a number into the
            // next period that can still change underneath it.
            guard report.isBudgetCompleted else {
                skips.append(RolloverSkip(
                    categoryID: line.categoryID,
                    categoryName: line.name,
                    currencyCode: line.currencyCode,
                    reason: .periodNotCompleted
                ))
                continue
            }

            let rule = rules[line.categoryID] ?? defaultRule
            guard rule == .carry else {
                skips.append(RolloverSkip(
                    categoryID: line.categoryID,
                    categoryName: line.name,
                    currencyCode: line.currencyCode,
                    reason: .resetRule
                ))
                continue
            }

            // The closing balance is the plan-versus-record's own figure, not a second copy of its
            // arithmetic: it is the opening balance plus the allocation less the record, so a balance
            // that carried in keeps travelling and this follows whatever that figure does.
            //
            // No plan is not a plan of zero: a category with recorded spending, no allocation and
            // nothing carried in has no balance to carry, and inventing one would turn a saving or an
            // unplanned expense into a rollover the user never agreed to. A balance that was itself
            // carried in is a different case: it exists, so it keeps travelling.
            guard let closing = line.closing else {
                skips.append(RolloverSkip(
                    categoryID: line.categoryID,
                    categoryName: line.name,
                    currencyCode: line.currencyCode,
                    reason: .noAllocation
                ))
                continue
            }

            guard closing != 0 else {
                skips.append(RolloverSkip(
                    categoryID: line.categoryID,
                    categoryName: line.name,
                    currencyCode: line.currencyCode,
                    reason: .zeroBalance
                ))
                continue
            }

            carries.append(RolloverCarry(
                categoryID: line.categoryID,
                categoryName: line.name,
                currencyCode: line.currencyCode,
                amount: closing,
                fromPeriodStartISO: sourcePeriod.startDate.iso8601,
                toPeriodStartISO: nextPeriod.startDate.iso8601
            ))
        }

        return RolloverPlan(
            fromPeriodStartISO: sourcePeriod.startDate.iso8601,
            fromPeriodEndISO: sourcePeriod.endDate.iso8601,
            toPeriodStartISO: nextPeriod.startDate.iso8601,
            toPeriodEndISO: nextPeriod.endDate.iso8601,
            carries: carries,
            skips: skips
        )
    }

    /// A stable order: by category name, then currency, so two runs of the same period read the same
    /// way and a screen never reorders itself between launches.
    private static func lineOrder(_ left: CategoryPlanVersusActual, _ right: CategoryPlanVersusActual) -> Bool {
        if left.name != right.name { return left.name < right.name }
        if left.currencyCode != right.currencyCode { return left.currencyCode < right.currencyCode }
        return left.categoryID.uuidString < right.categoryID.uuidString
    }
}
