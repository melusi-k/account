import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-11 (issue #86): savings goals and the contributions toward them. One test per acceptance
/// criterion, each written to fail if the rule it names stops holding. The rule underneath all of
/// them: a goal is an intention and a contribution is a record, and progress is read from the records
/// rather than stored beside them.
@MainActor
struct SavingsGoalTests {
    // MARK: Fixtures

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

    private func period(containing iso8601: String) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: 1)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    @discardableResult
    private func contribute(
        _ context: ModelContext,
        goal: SavingsGoalRecord,
        value: String,
        day: String,
        categoryLabel: String = "Emergency fund"
    ) throws -> TransactionRecord {
        let draft = SavingsGoalManagement.contributionDraft(
            goalID: goal.id,
            amount: try amount(value),
            date: try date(day),
            categoryID: try category(context, categoryLabel).id
        )
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    // MARK: AC: goals are optional, including one with no target and no date

    @Test func aGoalNeedsNothingButAName() throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let open = try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Rainy day"), in: context)
        #expect(open.targetAmount == nil)
        #expect(open.targetDateISO == nil)
        #expect(try SavingsGoalManagement.goals(in: context).map(\.id) == [open.id])

        let dated = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(
                name: "New laptop",
                targetAmountText: "18000",
                currencyCode: "ZAR",
                targetDate: try date("2026-12-01")
            ),
            in: context
        )
        #expect(dated.targetAmount?.canonicalValue == "18000")
        #expect(dated.currencyCode == "ZAR")
        #expect(dated.targetDateISO == "2026-12-01")
    }

    @Test func aGoalWithoutANameIsRefused() throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        #expect(throws: SavingsGoalError.nameRequired) {
            try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "   "), in: context)
        }
        #expect(try SavingsGoalManagement.goals(in: context).isEmpty)
    }

    @Test func aTargetWithNoCurrencyIsRefusedRatherThanGuessed() throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        #expect(throws: SavingsGoalError.targetNeedsACurrency) {
            try SavingsGoalManagement.createGoal(
                SavingsGoalDraft(name: "Holiday", targetAmountText: "9000"),
                in: context
            )
        }
    }

    // MARK: AC: a contribution writes a real transaction, and nothing moves without one

    @Test func aContributionIsARegisterRowAndProgressFollowsIt() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "20000", currencyCode: "ZAR"),
            in: context
        )

        // Nothing contributed: no progress, and no stored zero pretending otherwise.
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context).isEmpty)

        let contribution = try contribute(context, goal: goal, value: "5000", day: "2026-01-10")
        #expect(contribution.kindRawValue == TransactionKind.expense.rawValue)
        #expect(contribution.linkedSavingsGoalID == goal.id)
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 5000)

        // The register holds it: one expense in the period, in the savings category.
        let january = try period(containing: "2026-01-15")
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses["ZAR"] == 5000)
        #expect(actuals.byCategory[try category(context, "Emergency fund").id]?["ZAR"] == 5000)
    }

    @Test func progressIsTheSumOfTheLinkedContributions() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "20000", currencyCode: "ZAR"),
            in: context
        )
        let other = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Holiday", targetAmountText: "9000", currencyCode: "ZAR"),
            in: context
        )

        try contribute(context, goal: goal, value: "5000", day: "2026-01-10")
        try contribute(context, goal: goal, value: "2500", day: "2026-02-10")
        try contribute(context, goal: other, value: "1000", day: "2026-01-11")

        // Each goal counts only what names it, and the figure is the records' sum.
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 7500)
        #expect(try SavingsGoalManagement.progress(forGoalID: other.id, in: context)["ZAR"] == 1000)
        #expect(try SavingsGoalManagement.contributions(forGoalID: goal.id, in: context).count == 2)
    }

    @Test func aContributionOutsideASavingsCategoryIsRefused() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Emergency fund"), in: context)

        // Housing is an expense category, not a savings one: naming a goal on it would be a
        // contribution the savings section could not honestly report.
        #expect(throws: TransactionError.savingsGoalNeedsASavingsCategory) {
            try contribute(context, goal: goal, value: "5000", day: "2026-01-10", categoryLabel: "Housing")
        }
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context).isEmpty)
    }

    // MARK: AC: a completed goal and its contributions stay inspectable

    @Test func archivingAGoalKeepsItsContributionsReadable() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "5000", currencyCode: "ZAR"),
            in: context
        )
        try contribute(context, goal: goal, value: "5000", day: "2026-01-10")

        // The target is met, which is what a completed goal is: nothing is written to say so.
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 5000)

        try SavingsGoalManagement.archiveGoal(id: goal.id, in: context)
        #expect(try SavingsGoalManagement.goals(in: context).isEmpty)
        #expect(try SavingsGoalManagement.goals(in: context, includeArchived: true).count == 1)
        #expect(try SavingsGoalManagement.contributions(forGoalID: goal.id, in: context).count == 1)
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 5000)
    }

    // MARK: AC: a completed period is untouched

    @Test func aContributionIntoACompletedPeriodIsRefused() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Emergency fund"), in: context)
        let january = try period(containing: "2026-01-15")
        try contribute(context, goal: goal, value: "1000", day: "2026-01-10")

        context.insert(CompletedAccountSnapshotRecord(
            periodStartDateISO: january.startDate.iso8601,
            periodEndDateISO: january.endDate.iso8601,
            versionNumber: 1,
            sourceWorkingAccountID: UUID()
        ))
        try context.save()

        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try contribute(context, goal: goal, value: "500", day: "2026-01-20")
        }
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 1000)
    }
}
