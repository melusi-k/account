import Foundation
import SwiftData
import Testing
@testable import Account

/// #88 (FIN-13): the baseline the scenario is compared against, and the two promises the screen makes.
///
/// The engine's own tests cover the arithmetic. What is proved here is that the baseline is read from
/// the records rather than computed a second way, that a total the app itself calls incomplete is
/// stated as unknown rather than as a smaller number, and that nothing about the comparison judges
/// the person or saves anything.
@MainActor
struct AffordabilityScenarioScreenTests {
    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(_ iso8601: String = "2026-01-20") throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: 1)
    }

    private func category(_ context: ModelContext) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: context)
        )
    }

    @discardableResult
    private func expectedIncome(_ context: ModelContext, _ value: String?, on day: String) throws -> ExpectedIncomeEventRecord {
        try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date(day),
            amount: try value.map { try amount($0) },
            note: nil,
            accountingDay: 1,
            in: context
        )
    }

    @discardableResult
    private func commitment(_ context: ModelContext, amountText: String?) throws -> CommitmentRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = starter.id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date("2026-01-05")
        draft.recurringActivationDate = try date("2026-01-05")
        draft.recurringFrequency = .monthly
        draft.amountText = amountText ?? ""
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    @Test("The baseline comes from the period's own plan and commitments")
    func theBaselineIsReadFromTheRecords() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context, "32000", on: "2026-01-05")
        try commitment(context, amountText: "9500.00")

        let baseline = try AffordabilityBaselineReader.baseline(
            period: try period(),
            today: try date("2026-01-20"),
            currencyCode: "ZAR",
            in: context
        )

        #expect(baseline.plannedIncome == 32000)
        #expect(baseline.committed == 9500)
        #expect(baseline.unallocated == 22500)
    }

    @Test("A planned total the app calls incomplete is stated as unknown, not as a smaller number")
    func anIncompletePlanIsUnknown() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context, "32000", on: "2026-01-05")
        // An expectation with no amount makes the planned total an undercount.
        try expectedIncome(context, nil, on: "2026-01-20")

        let baseline = try AffordabilityBaselineReader.baseline(
            period: try period(),
            today: try date("2026-01-20"),
            currencyCode: "ZAR",
            in: context
        )

        #expect(baseline.plannedIncome == nil)
        #expect(baseline.unallocated == nil)
    }

    @Test("A commitment with no amount makes the committed total unknown, not smaller")
    func anIncompleteCommittedTotalIsUnknown() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context, "32000", on: "2026-01-05")
        try commitment(context, amountText: nil)

        let baseline = try AffordabilityBaselineReader.baseline(
            period: try period(),
            today: try date("2026-01-20"),
            currencyCode: "ZAR",
            in: context
        )

        #expect(baseline.committed == nil)
        #expect(baseline.unallocated == nil)
    }

    @Test("The comparison never judges the person or gives advice")
    func theComparisonDoesNotJudge() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context, "32000", on: "2026-01-05")
        try commitment(context, amountText: "9500.00")

        let baseline = try AffordabilityBaselineReader.baseline(
            period: try period(),
            today: try date("2026-01-20"),
            currencyCode: "ZAR",
            in: context
        )
        let scenario = AffordabilityScenario(
            name: "Car",
            amount: try amount("4000.00"),
            frequency: .monthly,
            firstDue: try date("2026-01-10")
        )
        let comparison = try AffordabilityScenarioEngine.compare(
            scenario: scenario,
            baseline: baseline,
            period: try period()
        )

        let forbidden = ["can afford", "cannot afford", "affordable", "unaffordable", "too expensive", "you should", "you must", "safe to"]
        for sentence in comparison.lines + comparison.limitations {
            let lowered = sentence.lowercased()
            for phrase in forbidden {
                #expect(!lowered.contains(phrase), "The comparison says \(phrase): \(sentence)")
            }
        }
        #expect(comparison.isHypothetical)
    }

    @Test("Comparing a scenario saves nothing")
    func comparingSavesNothing() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context, "32000", on: "2026-01-05")
        try commitment(context, amountText: "9500.00")
        let commitmentsBefore = try context.fetchCount(FetchDescriptor<CommitmentRecord>())
        let movementsBefore = try context.fetchCount(FetchDescriptor<TransactionRecord>())

        let baseline = try AffordabilityBaselineReader.baseline(
            period: try period(),
            today: try date("2026-01-20"),
            currencyCode: "ZAR",
            in: context
        )
        _ = try AffordabilityScenarioEngine.compare(
            scenario: AffordabilityScenario(
                name: "Car",
                amount: try amount("4000.00"),
                frequency: .monthly,
                firstDue: try date("2026-01-10")
            ),
            baseline: baseline,
            period: try period()
        )

        #expect(try context.fetchCount(FetchDescriptor<CommitmentRecord>()) == commitmentsBefore)
        #expect(try context.fetchCount(FetchDescriptor<TransactionRecord>()) == movementsBefore)
    }

    @Test("A scenario in another currency is refused rather than converted")
    func anotherCurrencyIsRefused() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try expectedIncome(context, "32000", on: "2026-01-05")

        let baseline = try AffordabilityBaselineReader.baseline(
            period: try period(),
            today: try date("2026-01-20"),
            currencyCode: "ZAR",
            in: context
        )
        let scenario = AffordabilityScenario(
            name: "Subscription",
            amount: try amount("20.00", "USD"),
            frequency: .monthly,
            firstDue: try date("2026-01-10")
        )

        #expect(throws: AffordabilityScenarioError.self) {
            try AffordabilityScenarioEngine.compare(
                scenario: scenario,
                baseline: baseline,
                period: try period()
            )
        }
    }
}
