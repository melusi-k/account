import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-10 (issue #85): the monthly accountability review. One test per acceptance criterion, in the
/// issue's order, each written to fail if the rule it names stops holding.
@MainActor
struct MonthlyReviewTests {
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

    private func period(containing iso8601: String, accountingDay: Int = 1) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: accountingDay)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func starterCategory(_ context: ModelContext) throws -> CategoryRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String,
        firstDue: String,
        amountText: String = "9500.00"
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = try starterCategory(context).id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date(firstDue)
        draft.recurringActivationDate = try date(firstDue)
        draft.recurringFrequency = .monthly
        draft.amountText = amountText
        draft.currencyCode = "ZAR"
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    @discardableResult
    private func payment(
        _ context: ModelContext,
        toward commitment: CommitmentRecord? = nil,
        amount value: String,
        date iso8601: String,
        categoryLabel: String = "Housing",
        accountingDay: Int = 1
    ) throws -> TransactionRecord {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount(value)
        draft.date = try date(iso8601)
        draft.descriptionText = "Payment"
        draft.categoryID = try category(context, categoryLabel).id
        draft.linkedCommitmentID = commitment?.id
        return try TransactionManagement.create(draft, accountingDay: accountingDay, in: context)
    }

    @discardableResult
    private func expectedIncome(
        _ context: ModelContext,
        amount value: String = "32000",
        on day: String = "2026-01-05",
        accountingDay: Int = 1
    ) throws -> ExpectedIncomeEventRecord {
        try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date(day),
            amount: try amount(value),
            note: nil,
            accountingDay: accountingDay,
            in: context
        )
    }

    private func allocate(
        _ context: ModelContext,
        budgetID: UUID,
        label: String,
        value: String
    ) throws {
        try BudgetManagement.setAllocation(
            budgetID: budgetID,
            categoryID: try category(context, label).id,
            amount: try amount(value),
            in: context
        )
    }

    @discardableResult
    private func savingsGoal(_ context: ModelContext, name: String, target: String? = nil) throws -> SavingsGoalRecord {
        var draft = SavingsGoalDraft(name: name)
        if let target {
            draft.targetAmountText = target
            draft.currencyCode = "ZAR"
        }
        return try SavingsGoalManagement.createGoal(draft, in: context)
    }

    @discardableResult
    private func contribution(
        _ context: ModelContext,
        to goal: SavingsGoalRecord,
        value: String,
        day: String
    ) throws -> TransactionRecord {
        let draft = SavingsGoalManagement.contributionDraft(
            goalID: goal.id,
            amount: try amount(value),
            date: try date(day),
            categoryID: try category(context, "Emergency fund").id
        )
        return try TransactionManagement.create(draft, accountingDay: 1, in: context)
    }

    private func review(
        _ context: ModelContext,
        in period: AccountingPeriod,
        today: String = "2026-01-15"
    ) throws -> MonthlyReview {
        try MonthlyReviewEngine.review(period: period, today: try date(today), in: context)
    }

    private func section(_ review: MonthlyReview, _ kind: ReviewSectionKind) throws -> ReviewSection {
        try #require(review.sections.first { $0.kind == kind })
    }

    private func line(_ review: MonthlyReview, key: String) throws -> ReviewLine {
        try #require(review.lines.first { $0.key == key })
    }

    // MARK: AC-1: the review follows the configured accounting period

    @Test func theReviewFollowsTheConfiguredAccountingPeriod() throws {
        let context = try makeContainer().mainContext
        // An accounting day of 25 puts 1 February inside the period that starts on 25 January.
        let configured = try period(containing: "2026-02-01", accountingDay: 25)
        try payment(context, amount: "300", date: "2026-02-01", categoryLabel: "Groceries", accountingDay: 25)
        // A movement outside it, which the review must not pick up.
        try payment(context, amount: "999", date: "2026-01-20", categoryLabel: "Groceries", accountingDay: 25)

        let monthlyReview = try review(context, in: configured, today: "2026-02-10")

        #expect(monthlyReview.periodStartISO == "2026-01-25")
        #expect(monthlyReview.periodEndISO == "2026-02-24")
        let categories = try section(monthlyReview, .categories)
        let groceries = try line(monthlyReview, key: try #require(categories.lines.first).key)
        #expect(groceries.actual == Decimal(300), "only the movement inside the configured period counts")
    }

    // MARK: AC-2: every displayed result traces to source records

    @Test func everyLineTracesToTheRecordsBehindIt() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "12000")
        let expectation = try expectedIncome(context)
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01")
        let paymentRow = try payment(context, toward: rent, amount: "2000", date: "2026-01-03")

        let monthlyReview = try review(context, in: january)
        let report = try BudgetVersusActualEngine.report(period: january, today: try date("2026-01-15"), in: context)

        let incomeLine = try line(monthlyReview, key: "income|ZAR")
        #expect(incomeLine.planned == report.plannedIncome["ZAR"], "the line shows the layer's own figure")
        #expect(incomeLine.actual == (report.receivedIncome["ZAR"] ?? 0))
        #expect(incomeLine.sourceIDs.contains(expectation.id), "the line names the expectation it read")

        let commitmentLine = try line(monthlyReview, key: "commitment|\(rent.id.uuidString)")
        #expect(commitmentLine.planned == Decimal(9500))
        #expect(commitmentLine.actual == Decimal(2000))
        #expect(commitmentLine.sourceIDs.contains(rent.id))
        #expect(commitmentLine.sourceIDs.contains(paymentRow.id), "the line names the payment it counted")

        let housing = try #require(try section(monthlyReview, .categories).lines.first)
        let housingCategoryID = try category(context, "Housing").id
        #expect(housing.planned == Decimal(12000))
        #expect(housing.actual == Decimal(2000))
        #expect(housing.sourceIDs == [housingCategoryID])
        #expect(housing.key == "category|\(housingCategoryID.uuidString)|ZAR")
    }

    // MARK: AC-3: a variance can be explained or left unexplained

    @Test func anExplanationIsTheUsersAndAnUnexplainedLineStaysUnexplained() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try expectedIncome(context)
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01")
        try payment(context, toward: rent, amount: "2000", date: "2026-01-03")

        try MonthlyReviewManagement.setExplanation(
            "Short because the car needed tyres",
            forLineKey: "commitment|\(rent.id.uuidString)",
            period: january,
            in: context
        )

        let explained = try review(context, in: january)
        let explainedLine = try line(explained, key: "commitment|\(rent.id.uuidString)")
        let untouchedLine = try line(explained, key: "income|ZAR")
        #expect(explainedLine.explanation == "Short because the car needed tyres")
        #expect(untouchedLine.explanation == nil, "an untouched line carries no text")

        try MonthlyReviewManagement.setExplanation(
            "   ",
            forLineKey: "commitment|\(rent.id.uuidString)",
            period: january,
            in: context
        )
        let cleared = try review(context, in: january)
        let clearedLine = try line(cleared, key: "commitment|\(rent.id.uuidString)")
        #expect(clearedLine.explanation == nil)
    }

    // MARK: AC-4: no answer or reason is inferred

    @Test func nothingIsInferredWhenTheUserSaysNothing() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try expectedIncome(context)
        try commitment(context, name: "Rent", firstDue: "2026-01-01")

        let monthlyReview = try review(context, in: january)

        #expect(!monthlyReview.lines.isEmpty)
        #expect(monthlyReview.lines.allSatisfy { $0.explanation == nil }, "nothing is filled in on the user's behalf")

        let savings = try section(monthlyReview, .savings)
        #expect(savings.state == .notConfigured, "an unconfigured section says so instead of showing a zero")
        #expect(savings.lines.isEmpty)
        #expect(savings.note == "No savings goals are configured, so there are no contributions to review.")
    }

    // MARK: AC-5: completion creates an immutable historical snapshot

    @Test func completionFreezesTheReviewAndRefusesLaterChanges() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01")
        let account = try #require(try MonthlyAccountStore.begin(period: january, in: context))
        for entry in try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context) {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        try MonthlyReviewManagement.setExplanation(
            "Paid on the third",
            forLineKey: "commitment|\(rent.id.uuidString)",
            period: january,
            in: context
        )

        let snapshot = try AccountHistoryStore.complete(
            accountID: account.id,
            in: context,
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let frozenValue = try MonthlyReviewManagement.frozenReview(snapshotID: snapshot.id, in: context)
        let frozen = try #require(frozenValue)
        let frozenLine = try #require(frozen.sections.first { $0.kind == "commitments" }?.lines.first)
        #expect(frozenLine.explanation == "Paid on the third", "the review is frozen with the snapshot")
        #expect(frozen.formatVersion == MonthlyReviewPayloadV1.currentFormatVersion)

        #expect(throws: MonthlyReviewError.completedPeriodIsFrozen) {
            try MonthlyReviewManagement.setExplanation(
                "Rewritten afterwards",
                forLineKey: "commitment|\(rent.id.uuidString)",
                period: january,
                in: context
            )
        }
        let rereadValue = try MonthlyReviewManagement.frozenReview(snapshotID: snapshot.id, in: context)
        let reread = try #require(rereadValue)
        #expect(reread == frozen, "a completed period's review never changes")
    }

    // MARK: AC-6: existing commitment accounting remains available and unchanged

    @Test func theReviewWritesNothingAndCommitmentAccountingIsUnchanged() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try allocate(context, budgetID: budget.id, label: "Housing", value: "12000")
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01")
        try payment(context, toward: rent, amount: "2000", date: "2026-01-03")

        func rowCounts() throws -> [Int] {
            [
                try context.fetch(FetchDescriptor<TransactionRecord>()).count,
                try context.fetch(FetchDescriptor<CommitmentRecord>()).count,
                try context.fetch(FetchDescriptor<BudgetRecord>()).count,
                try context.fetch(FetchDescriptor<BudgetAllocationRecord>()).count,
                try context.fetch(FetchDescriptor<ReviewExplanationRecord>()).count,
                try context.fetch(FetchDescriptor<CompletedReviewRecord>()).count
            ]
        }

        let before = try rowCounts()
        _ = try review(context, in: january)
        let after = try rowCounts()
        #expect(before == after, "reading the review writes nothing")

        let reconciliation = try #require(try CommitmentReconciliationEngine.reconciliation(
            commitmentID: rent.id,
            period: january,
            today: try date("2026-01-15"),
            in: context
        ))
        #expect(reconciliation.paidTotal == Decimal(2000))
        #expect(reconciliation.outstanding == Decimal(7500), "the commitment's own accounting is what it was")
        #expect(reconciliation.state == .partiallyPaid)
    }

    // MARK: - The screen's state handling (#85's review screen)

    /// The review screen's four states: no period, nothing to review, a stated review, and a
    /// completed period whose review is history and cannot be explained here.
    @Test func theScreenStatesTheReviewAndRefusesToEditACompletedOne() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")

        let empty = MonthlyReviewScreenModel(review: try review(context, in: january), isFrozen: false)
        #expect(empty.state == .nothingToShow, "a period with no lines says so instead of showing empty sections")
        #expect(empty.canEditExplanations)

        try expectedIncome(context)
        try commitment(context, name: "Rent", firstDue: "2026-01-01")
        let stated = MonthlyReviewScreenModel(review: try review(context, in: january), isFrozen: false)
        #expect(stated.state == .stated)
        #expect(stated.sections.contains { $0.kind == .savings && $0.state == .notConfigured },
                "an unconfigured section reaches the screen as it is, not as a zero")
        #expect(stated.canEditExplanations)

        let frozen = MonthlyReviewScreenModel(review: try review(context, in: january), isFrozen: true)
        #expect(!frozen.canEditExplanations, "a completed period's review is history")

        let unavailable = MonthlyReviewScreenModel(review: nil, isFrozen: false)
        #expect(unavailable.state == .periodUnavailable)
        #expect(!unavailable.canEditExplanations)

        let unreadable = MonthlyReviewScreenModel(loadFailure: "The store could not be read.")
        #expect(unreadable.state == .readFailed("The store could not be read."),
                "the reason the read gave is the one the screen shows")
        #expect(unreadable.state != .periodUnavailable,
                "a review that cannot be read is not an accounting day that cannot be read")
    }

    /// A line's state is said in plain words, an explanation is shown as the person wrote it, and a
    /// state the screen does not know is stated rather than guessed at.
    @Test func theScreenSaysEachLineInPlainWordsAndKeepsTheExplanationAsWritten() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        try expectedIncome(context)
        let rent = try commitment(context, name: "Rent", firstDue: "2026-01-01")
        try payment(context, toward: rent, amount: "2000", date: "2026-01-03")
        try MonthlyReviewManagement.setExplanation(
            "Short because the car needed tyres",
            forLineKey: "commitment|\(rent.id.uuidString)",
            period: january,
            in: context
        )

        let model = MonthlyReviewScreenModel(review: try review(context, in: january), isFrozen: false)
        let line = try #require(model.review?.lines.first { $0.key == "commitment|\(rent.id.uuidString)" })

        #expect(MonthlyReviewCopy.lineStateLabel(line.state) == "Partly paid.")
        #expect(line.explanation == "Short because the car needed tyres", "the screen shows the person's own words")
    }

    /// A savings line is a real line with a real state, so it is said in words like every other
    /// line: one goal with a contribution this period, one without. The default label is never the
    /// thing that passes here.
    @Test func eachSavingsLineSaysWhatHappenedToItInWords() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let holiday = try savingsGoal(context, name: "Holiday", target: "5000")
        try savingsGoal(context, name: "New laptop", target: "12000")
        try contribution(context, to: holiday, value: "500", day: "2026-01-10")

        let model = MonthlyReviewScreenModel(review: try review(context, in: january), isFrozen: false)
        let savings = try #require(model.sections.first { $0.kind == .savings })
        #expect(savings.state == .stated, "a store with goals has a savings section to state")
        let contributed = try #require(savings.lines.first { $0.title == "Holiday" })
        let untouched = try #require(savings.lines.first { $0.title == "New laptop" })

        #expect(contributed.state == "contributed")
        #expect(untouched.state == "noContribution")
        #expect(MonthlyReviewCopy.lineStateLabel(contributed.state) == "Contributed this period.")
        #expect(MonthlyReviewCopy.lineStateLabel(untouched.state) == "Nothing contributed this period.")
        #expect(!MonthlyReviewCopy.lineStateLabel(untouched.state).contains("noContribution"),
                "the engine's own token is never what a person reads")
        #expect(contributed.actual == Decimal(500))
        #expect(untouched.actual == Decimal(0))
    }
}
