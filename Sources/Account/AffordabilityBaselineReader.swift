import Foundation
import SwiftData

// #88 (FIN-13): what the period already looks like, read from the records the app owns.
//
// This is the baseline the scenario is compared against, and it is read, never computed twice: the
// planned income comes from FIN-03's expectations through the budget-versus-actual report, and the
// committed total from FIN-06's capacity engine through the same report. A figure that the report
// itself says is incomplete is passed as unknown rather than as a smaller number, because a scenario
// built on a total that silently leaves something out would answer a different question than the one
// the person asked.

@MainActor
enum AffordabilityBaselineReader {
    /// The period's baseline in one currency. Nil figures mean unknown, never zero.
    static func baseline(
        period: AccountingPeriod,
        today: CivilDate,
        currencyCode: String,
        in context: ModelContext
    ) throws -> AffordabilityBaseline {
        let report = try BudgetVersusActualEngine.report(period: period, today: today, in: context)

        // An incomplete planned total is an undercount, so it is stated as unknown instead.
        let plannedIncome = report.plannedIncomeIsComplete ? report.plannedIncome[currencyCode] : nil
        let committed = report.committedObligations?[currencyCode]
        let unallocated: Decimal? = {
            guard let plannedIncome, let committed else { return nil }
            return plannedIncome - committed
        }()

        return AffordabilityBaseline(
            currencyCode: currencyCode,
            plannedIncome: plannedIncome,
            committed: committed,
            unallocated: unallocated
        )
    }
}
