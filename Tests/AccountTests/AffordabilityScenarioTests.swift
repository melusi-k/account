import Foundation
import Testing
@testable import Account

/// #88 (FIN-13) — a proposed commitment's effect on the period, without saving anything.
///
/// These tests hold the three rules the file states: it is hypothetical, it counts payments with the
/// app's own recurrence rules rather than a second implementation, and an unknown figure is stated as
/// unavailable instead of being treated as zero.
struct AffordabilityScenarioTests {
    private func period(_ start: (Int, Int, Int), _ end: (Int, Int, Int)) throws -> AccountingPeriod {
        try AccountingPeriod(
            startDate: CivilDate(year: start.0, month: start.1, day: start.2),
            endDate: CivilDate(year: end.0, month: end.1, day: end.2)
        )
    }

    private func amount(_ value: String, _ code: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: code)
    }

    @Test func aMonthlyProposalCountsOnePaymentInAMonth() throws {
        let scenario = AffordabilityScenario(
            name: "Gym",
            amount: try amount("450.00"),
            frequency: .monthly,
            firstDue: try CivilDate(year: 2026, month: 12, day: 5)
        )
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: 20000,
            committed: 12000,
            unallocated: 8000
        )

        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period((2026, 12, 1), (2026, 12, 31))
        )

        #expect(comparison.occurrencesInPeriod == 1)
        #expect(comparison.proposedCost == 450)
        #expect(comparison.proposedCommitted == 12450)
        #expect(comparison.proposedUnallocated == 7550)
        #expect(comparison.isHypothetical)
    }

    @Test func aWeeklyProposalCountsEveryOccurrenceInThePeriod() throws {
        let scenario = AffordabilityScenario(
            name: "Cleaner",
            amount: try amount("300.00"),
            frequency: .weekly,
            firstDue: try CivilDate(year: 2026, month: 12, day: 2)
        )
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: 20000,
            committed: 0,
            unallocated: 20000
        )

        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period((2026, 12, 1), (2026, 12, 31))
        )

        // 2, 9, 16, 23 and 30 December: five weekly payments.
        #expect(comparison.occurrencesInPeriod == 5)
        #expect(comparison.proposedCost == 1500)
        #expect(comparison.proposedUnallocated == 18500)
    }

    @Test func aProposalThatDoesNotFallDueChangesNothingAndSaysSo() throws {
        let scenario = AffordabilityScenario(
            name: "Annual insurance",
            amount: try amount("2400.00"),
            frequency: .yearly,
            firstDue: try CivilDate(year: 2026, month: 3, day: 1)
        )
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: 20000,
            committed: 12000,
            unallocated: 8000
        )

        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period((2026, 12, 1), (2026, 12, 31))
        )

        #expect(comparison.occurrencesInPeriod == 0)
        #expect(comparison.proposedCost == 0)
        #expect(comparison.isComplete == false)
        #expect(comparison.limitations.contains { $0.contains("does not fall due") })
    }

    @Test func anUnknownCommittedTotalIsUnavailableRatherThanZero() throws {
        let scenario = AffordabilityScenario(
            name: "Gym",
            amount: try amount("450.00"),
            frequency: .monthly,
            firstDue: try CivilDate(year: 2026, month: 12, day: 5)
        )
        // A commitment with no amount makes the committed total unknown.
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: 20000,
            committed: nil,
            unallocated: nil
        )

        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period((2026, 12, 1), (2026, 12, 31))
        )

        #expect(comparison.proposedCommitted == nil)
        #expect(comparison.proposedUnallocated == nil)
        #expect(comparison.isComplete == false)
        #expect(comparison.limitations.contains { $0.contains("committed total is unknown") })
    }

    @Test func anUnknownIncomeStillSubtractsFromWhatIsLeft() throws {
        let scenario = AffordabilityScenario(
            name: "Gym",
            amount: try amount("450.00"),
            frequency: .monthly,
            firstDue: try CivilDate(year: 2026, month: 12, day: 5)
        )
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: nil,
            committed: 12000,
            unallocated: 8000
        )

        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period((2026, 12, 1), (2026, 12, 31))
        )

        // The unallocated figure is still known, so the proposal reduces it.
        #expect(comparison.proposedUnallocated == 7550)
        #expect(comparison.proposedCommitted == 12450)
    }

    @Test func aDifferentCurrencyIsRefusedRatherThanConverted() throws {
        let scenario = AffordabilityScenario(
            name: "Gym",
            amount: try amount("30.00", "USD"),
            frequency: .monthly,
            firstDue: try CivilDate(year: 2026, month: 12, day: 5)
        )
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: 20000,
            committed: 12000,
            unallocated: 8000
        )

        #expect(throws: AffordabilityScenarioError.currencyMismatch(scenario: "USD", baseline: "ZAR")) {
            _ = try AffordabilityScenarioEngine.compare(
                scenario: scenario,
                baseline: baseline,
                period: try period((2026, 12, 1), (2026, 12, 31))
            )
        }
    }

    @Test func theLinesCallTheScenarioHypothetical() throws {
        let scenario = AffordabilityScenario(
            name: "Gym",
            amount: try amount("450.00"),
            frequency: .monthly,
            firstDue: try CivilDate(year: 2026, month: 12, day: 5)
        )
        let baseline = AffordabilityBaseline(
            currencyCode: "ZAR",
            plannedIncome: 20000,
            committed: 12000,
            unallocated: 8000
        )

        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period((2026, 12, 1), (2026, 12, 31))
        )

        #expect(comparison.lines.first?.contains("Hypothetical") == true)
        #expect(comparison.lines.contains { $0.contains("Left with this added") })
        #expect(comparison.lines.joined().contains("%") == false)
    }
}
