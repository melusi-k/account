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

    // MARK: AC: an edit can add, move and clear the link

    /// An edit that turns an existing expense into a contribution must store the link, not just
    /// validate it. Before `apply` assigned it, this passed validation and wrote nothing, so the
    /// screen said the contribution was recorded and the goal's progress stayed empty.
    @Test func anUpdateAddsTheGoalLinkAndPersistsIt() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Emergency fund"), in: context)
        let savingsCategory = try category(context, "Emergency fund")

        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount("1500")
        draft.date = try date("2026-01-10")
        draft.descriptionText = "Transfer to savings"
        draft.categoryID = savingsCategory.id
        let expense = try TransactionManagement.create(draft, accountingDay: 1, in: context)
        #expect(expense.linkedSavingsGoalID == nil)

        draft.linkedSavingsGoalID = goal.id
        try TransactionManagement.update(id: expense.id, with: draft, accountingDay: 1, in: context)

        let stored = try #require(try TransactionManagement.transaction(id: expense.id, in: context))
        #expect(stored.linkedSavingsGoalID == goal.id)
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 1500)
    }

    /// An edit that moves a contribution out of its savings category must not leave the link behind:
    /// the review reads every expense carrying a link as a saving, so a stale link reports ordinary
    /// spending as money saved.
    @Test func anUpdateThatMovesAContributionOutOfSavingsClearsTheLink() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Emergency fund"), in: context)
        let contribution = try contribute(context, goal: goal, value: "800", day: "2026-01-10")

        // The edit carries the link, so the savings rule runs and refuses a non-savings category.
        var moved = SavingsGoalManagement.contributionDraft(
            goalID: goal.id,
            amount: try amount("800"),
            date: try date("2026-01-10"),
            categoryID: try category(context, "Housing").id
        )
        moved.descriptionText = "Savings contribution"
        #expect(throws: TransactionError.savingsGoalNeedsASavingsCategory) {
            try TransactionManagement.update(id: contribution.id, with: moved, accountingDay: 1, in: context)
        }

        // An edit that does not carry the link clears it rather than leaving it pointing at a goal
        // the record no longer belongs to.
        var cleared = TransactionDraft()
        cleared.kind = .expense
        cleared.amount = try amount("800")
        cleared.date = try date("2026-01-10")
        cleared.descriptionText = "Savings contribution"
        cleared.categoryID = try category(context, "Housing").id
        try TransactionManagement.update(id: contribution.id, with: cleared, accountingDay: 1, in: context)

        let stored = try #require(try TransactionManagement.transaction(id: contribution.id, in: context))
        #expect(stored.linkedSavingsGoalID == nil)
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context).isEmpty)
    }

    /// A contribution whose amount cannot be read is money the savings section would leave out, so
    /// the review says so rather than presenting a complete figure (the shape #132 fixed for income).
    @Test func aContributionWhoseAmountCannotBeReadRaisesAGap() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(SavingsGoalDraft(name: "Emergency fund"), in: context)
        try contribute(context, goal: goal, value: "1000", day: "2026-01-10")
        let savingsCategory = try category(context, "Emergency fund")
        let january = try period(containing: "2026-01-15")

        // A row written straight into the store with an amount the reader cannot parse. Nothing in
        // the app writes this; a store damaged or written by an older build can hold one.
        context.insert(TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "not-a-number",
            currencyCode: "ZAR",
            dateISO: "2026-01-12",
            periodStartISO: january.startDate.iso8601,
            periodEndISO: january.endDate.iso8601,
            categoryID: savingsCategory.id,
            linkedSavingsGoalID: goal.id
        ))
        try context.save()

        let report = try BudgetVersusActualEngine.report(period: january, today: try date("2026-01-20"), in: context)
        #expect(report.gaps.contains { $0.subject == .unreadableSavingsContributions })

        let review = try MonthlyReviewEngine.review(period: january, today: try date("2026-01-20"), in: context)
        let savings = try #require(review.sections.first { $0.kind == .savings })
        #expect(savings.gaps.contains { $0.contains("could not be read") })
    }

    // MARK: AC-4: a refunded contribution leaves the goal as it leaves the register

    /// A refund of a contribution has to reduce the goal's figure the way it reduces the register's,
    /// or the goal keeps counting money that came back (FIN-08 nets a refund into `settledAmount`
    /// for the same reason).
    @Test func aRefundedContributionReducesTheGoalsProgress() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "20000", currencyCode: "ZAR"),
            in: context
        )
        let contribution = try contribute(context, goal: goal, value: "1000", day: "2026-01-10")
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 1000)

        var refund = TransactionDraft()
        refund.kind = .refund
        refund.amount = try amount("400")
        refund.date = try date("2026-01-12")
        refund.descriptionText = "Refund of contribution"
        refund.categoryID = contribution.categoryID
        refund.refundedTransactionID = contribution.id
        try TransactionManagement.create(refund, accountingDay: 1, in: context)

        // The goal and the register agree, in the same period.
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 600)
        let january = try period(containing: "2026-01-15")
        let actuals = try TransactionManagement.actuals(in: january, in: context)
        let categoryID = try #require(contribution.categoryID)
        #expect(actuals.byCategory[categoryID]?["ZAR"] == 600)

        // And the review reports the same figure, not the gross one.
        let review = try MonthlyReviewEngine.review(period: january, today: try date("2026-01-20"), in: context)
        let savings = try #require(review.sections.first { $0.kind == .savings })
        #expect(savings.lines.contains { $0.title == "Emergency fund" && $0.actual == 600 })
    }

    /// A refund that lands in a later period than the contribution. The goal is a running balance and
    /// nets by link, so it reads 600 throughout. The review's savings line is a per-period figure, so
    /// January must read the same 1000 its category row does, and February must carry the -400 itself.
    @Test func aRefundInALaterPeriodLeavesEachPeriodsLineMatchingItsRow() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let goal = try SavingsGoalManagement.createGoal(
            SavingsGoalDraft(name: "Emergency fund", targetAmountText: "20000", currencyCode: "ZAR"),
            in: context
        )
        let contribution = try contribute(context, goal: goal, value: "1000", day: "2026-01-10")

        var refund = TransactionDraft()
        refund.kind = .refund
        refund.amount = try amount("400")
        refund.date = try date("2026-02-12")
        refund.descriptionText = "Refund of contribution"
        refund.categoryID = contribution.categoryID
        refund.refundedTransactionID = contribution.id
        try TransactionManagement.create(refund, accountingDay: 1, in: context)

        // The goal is a running balance: the link decides, not the date.
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 600)

        let january = try period(containing: "2026-01-15")
        let february = try period(containing: "2026-02-15")
        let categoryID = try #require(contribution.categoryID)

        // January: the line and the row are the same figure, whatever happened later.
        let januaryReport = try BudgetVersusActualEngine.report(period: january, today: try date("2026-03-01"), in: context)
        let januaryRow = try #require(januaryReport.categories.first { $0.categoryID == categoryID })
        #expect(januaryRow.actual == 1000)
        let januaryReview = try MonthlyReviewEngine.review(period: january, today: try date("2026-03-01"), in: context)
        let januarySavings = try #require(januaryReview.sections.first { $0.kind == .savings })
        #expect(januarySavings.lines.contains { $0.title == "Emergency fund" && $0.actual == 1000 })

        // February: the refund is its own row and its own line.
        let februaryReport = try BudgetVersusActualEngine.report(period: february, today: try date("2026-03-01"), in: context)
        let februaryRow = try #require(februaryReport.categories.first { $0.categoryID == categoryID })
        #expect(februaryRow.actual == -400)
        let februaryReview = try MonthlyReviewEngine.review(period: february, today: try date("2026-03-01"), in: context)
        let februarySavings = try #require(februaryReview.sections.first { $0.kind == .savings })
        #expect(februarySavings.lines.contains { $0.title == "Emergency fund" && $0.actual == -400 })

        // The goal has not moved: it was 600 before February's review and it is 600 after.
        #expect(try SavingsGoalManagement.progress(forGoalID: goal.id, in: context)["ZAR"] == 600)
    }
}
