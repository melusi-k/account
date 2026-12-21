import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-07 (issue #82): the register of money that actually moved. Every acceptance criterion in the
/// issue has a test here, in the same order, and each one is written so it fails if the rule it
/// names stops holding rather than if a message changes.
@MainActor
struct TransactionTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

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

    private func makeContext() throws -> ModelContext {
        try makeContainer().mainContext
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fin07-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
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

    private func draft(
        kind: TransactionKind = .expense,
        amount value: String = "100.00",
        currency: String = "ZAR",
        date iso8601: String = "2026-01-10",
        description text: String = "Groceries",
        categoryID: UUID? = nil,
        note: String = "",
        linkedExpectedEventID: UUID? = nil,
        linkedCommitmentID: UUID? = nil,
        refundedTransactionID: UUID? = nil
    ) throws -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = kind
        draft.amount = try amount(value, currency)
        draft.date = try date(iso8601)
        draft.descriptionText = text
        draft.categoryID = categoryID
        draft.note = note
        draft.linkedExpectedEventID = linkedExpectedEventID
        draft.linkedCommitmentID = linkedCommitmentID
        draft.refundedTransactionID = refundedTransactionID
        return draft
    }

    /// Completes the period's monthly account, which is what makes the period history.
    private func completeAccount(for period: AccountingPeriod, in context: ModelContext) throws {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var commitment = CommitmentDraft()
        commitment.name = "Annual insurance"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = period.startDate
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)
        #expect(try IncomeManagement.isCompleted(period, in: context))
    }

    // MARK: AC-1: manual capture without bank connectivity

    @Test func aMovementIsRecordedByHandWithNothingElseAttached() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")

        let expense = try TransactionManagement.create(
            try draft(amount: "412.50", description: "Weekend shop", categoryID: groceries.id, note: "card"),
            accountingDay: 1,
            in: context
        )
        let income = try TransactionManagement.create(
            try draft(kind: .income, amount: "32000.00", description: "Salary", categoryID: nil),
            accountingDay: 1,
            in: context
        )

        // Nothing but what the user typed: no account, no imported statement, no conversion record.
        #expect(expense.accountID == nil)
        #expect(income.accountID == nil)
        #expect(expense.conversionEvidenceJSON == nil)
        #expect(expense.descriptionText == "Weekend shop")
        #expect(expense.note == "card")
        #expect(expense.amount?.canonicalValue == "412.5")
        #expect(expense.amount?.currencyCode == "ZAR")
        #expect(try TransactionManagement.transactions(in: context).count == 2)
    }

    // MARK: AC-2: required fields and currency validated

    @Test func everyRequiredFieldIsNamedRatherThanDefaulted() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")

        #expect(throws: TransactionError.descriptionRequired) {
            try TransactionManagement.create(
                try draft(description: "   ", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }

        var noAmount = try draft(categoryID: groceries.id)
        noAmount.amount = nil
        #expect(throws: TransactionError.amountRequired) {
            try TransactionManagement.create(noAmount, accountingDay: 1, in: context)
        }

        #expect(throws: TransactionError.amountNotPositive) {
            try TransactionManagement.create(
                try draft(amount: "0", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }

        var noDate = try draft(categoryID: groceries.id)
        noDate.date = nil
        #expect(throws: TransactionError.dateRequired) {
            try TransactionManagement.create(noDate, accountingDay: 1, in: context)
        }

        #expect(throws: TransactionError.categoryRequired(kind: .expense)) {
            try TransactionManagement.create(try draft(categoryID: nil), accountingDay: 1, in: context)
        }

        // #361: income may carry a category, so an expense-kind category on income is refused on the
        // kind rather than on presence. This used to be `categoryNotAllowed`, which said income could
        // never be categorised at all.
        #expect(throws: FinancialCategoryError.invalidUse(use: .incomeTransaction, kind: "expense")) {
            try TransactionManagement.create(
                try draft(kind: .income, categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }

        // Entered text that is not an amount is refused before it reaches the store.
        #expect(throws: TransactionError.invalidAmountText) {
            try TransactionCopy.amount(from: "not an amount", currencyCode: "ZAR")
        }
        #expect(try TransactionCopy.amount(from: "412.50", currencyCode: "ZAR")?.canonicalValue == "412.5")
        #expect(try TransactionCopy.amount(from: "  ", currencyCode: "ZAR") == nil)

        // The accounting day is what makes a period, so a nonsense one is refused, not guessed.
        #expect(throws: TransactionError.invalidAccountingDay) {
            try TransactionManagement.create(
                try draft(categoryID: groceries.id),
                accountingDay: 32,
                in: context
            )
        }

        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    @Test func anArchivedCategoryCannotTakeANewMovement() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        try FinancialCategoryManagement.archive(id: groceries.id, in: context)

        #expect(throws: FinancialCategoryError.categoryArchived) {
            try TransactionManagement.create(
                try draft(categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.categoryNotFound) {
            try TransactionManagement.create(
                try draft(categoryID: UUID()),
                accountingDay: 1,
                in: context
            )
        }
    }

    // MARK: AC-3: the movement belongs to the period its date falls in

    @Test func thePeriodComesFromTheMovementsOwnDate() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")

        // Accounting day 25: the period that holds 24 January runs 25 December to 24 January.
        let early = try TransactionManagement.create(
            try draft(date: "2026-01-24", categoryID: groceries.id),
            accountingDay: 25,
            in: context
        )
        let expectedEarly = try period(containing: "2026-01-24", accountingDay: 25)
        #expect(early.periodStartISO == expectedEarly.startDate.iso8601)
        #expect(early.periodEndISO == expectedEarly.endDate.iso8601)
        #expect(early.periodStartISO <= "2026-01-24" && "2026-01-24" <= early.periodEndISO)
        #expect(!(early.periodStartISO <= "2026-01-25" && "2026-01-25" <= early.periodEndISO))

        // One day later is the next period, which is the whole point of an accounting day.
        let later = try TransactionManagement.create(
            try draft(date: "2026-01-25", categoryID: groceries.id),
            accountingDay: 25,
            in: context
        )
        #expect(later.periodStartISO != early.periodStartISO)
        #expect(later.periodStartISO == "2026-01-25")

        let holding = try TransactionManagement.transactions(
            in: expectedEarly,
            in: context
        )
        #expect(holding.map(\.id) == [early.id])
    }

    @Test func aRedatedMovementMovesToItsNewPeriod() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let record = try TransactionManagement.create(
            try draft(date: "2026-01-10", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        #expect(record.periodStartISO == "2026-01-01")

        try TransactionManagement.update(
            id: record.id,
            with: try draft(date: "2026-02-10", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let updated = try #require(try TransactionManagement.transaction(id: record.id, in: context))
        #expect(updated.periodStartISO == "2026-02-01")
        #expect(try TransactionManagement.transactions(in: period(containing: "2026-01-15"), in: context).isEmpty)
        #expect(try TransactionManagement.transactions(in: period(containing: "2026-02-15"), in: context).count == 1)
    }

    // MARK: AC-4: edits and deletions move the open period's actuals

    @Test func editsAndDeletionsMoveTheActuals() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let january = try period(containing: "2026-01-15")

        let expense = try TransactionManagement.create(
            try draft(amount: "4000.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .income, amount: "32000.00", description: "Salary"),
            accountingDay: 1,
            in: context
        )

        var actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses["ZAR"] == 4000)
        #expect(actuals.income["ZAR"] == 32000)
        #expect(actuals.byCategory[groceries.id]?["ZAR"] == 4000)
        #expect(try TransactionManagement.categoryActual(categoryID: groceries.id, in: january, in: context)["ZAR"] == 4000)

        try TransactionManagement.update(
            id: expense.id,
            with: try draft(amount: "4500.00", description: "January groceries", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses["ZAR"] == 4500)
        #expect(actuals.byCategory[groceries.id]?["ZAR"] == 4500)
        #expect(actuals.expenseCount == 1)

        try TransactionManagement.delete(id: expense.id, in: context)
        actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses.isEmpty)
        #expect(actuals.byCategory.isEmpty)
        #expect(actuals.income["ZAR"] == 32000, "removing the expense leaves the income alone")
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 1)
    }

    @Test func aRefundReducesTheExpenseItNamesAndIsNeverIncome() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let january = try period(containing: "2026-01-15")

        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", description: "Winter coat", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let refund = try TransactionManagement.create(
            try draft(
                kind: .refund,
                amount: "150.00",
                description: "Coat returned",
                categoryID: groceries.id,
                refundedTransactionID: expense.id
            ),
            accountingDay: 1,
            in: context
        )

        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.expenses["ZAR"] == 450)
        #expect(actuals.income.isEmpty)
        #expect(actuals.byCategory[groceries.id]?["ZAR"] == 450)
        #expect(actuals.refundCount == 1)
        #expect(refund.linkedTransactionID == expense.id)
    }

    @Test func aRefundMustNameAnExpenseItCanOffset() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let transport = try category(context, "Transport")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let income = try TransactionManagement.create(
            try draft(kind: .income, amount: "600.00", description: "Refund of deposit"),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.refundNeedsTheExpenseItOffsets) {
            try TransactionManagement.create(
                try draft(kind: .refund, amount: "50.00", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.refundTargetMustBeAnExpense) {
            try TransactionManagement.create(
                try draft(kind: .refund, amount: "50.00", categoryID: groceries.id, refundedTransactionID: income.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.refundMustMatchTheExpense) {
            try TransactionManagement.create(
                try draft(kind: .refund, amount: "50.00", categoryID: transport.id, refundedTransactionID: expense.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.refundMustMatchTheExpense) {
            try TransactionManagement.create(
                try draft(
                    kind: .refund,
                    amount: "50.00",
                    currency: "USD",
                    categoryID: groceries.id,
                    refundedTransactionID: expense.id
                ),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.transactionNotFound) {
            try TransactionManagement.create(
                try draft(kind: .refund, amount: "50.00", categoryID: groceries.id, refundedTransactionID: UUID()),
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func anExpenseCannotLeaveWhileARefundPointsAtIt() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let refund = try TransactionManagement.create(
            try draft(kind: .refund, amount: "150.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.expenseHasRefunds) {
            try TransactionManagement.delete(id: expense.id, in: context)
        }
        try TransactionManagement.delete(id: refund.id, in: context)
        try TransactionManagement.delete(id: expense.id, in: context)
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    /// FIN-19 replaced the blanket refusal: a transfer is recorded as a pair, so a single-sided
    /// draft is still refused, now because one side of a pair cannot stand alone.
    @Test func aSingleSidedTransferDraftIsRefused() throws {
        let context = try makeContext()
        #expect(throws: TransactionError.transferMustBeRecordedAsAPair) {
            try TransactionManagement.create(
                try draft(kind: .transfer, amount: "1000.00", description: "To savings"),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
    }

    // MARK: AC-5: a completed period is history

    @Test func aClosedPeriodRefusesCorrectionsAndNewMovements() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let january = try period(containing: "2026-01-15")
        let record = try TransactionManagement.create(
            try draft(amount: "4000.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        try completeAccount(for: january, in: context)

        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.update(
                id: record.id,
                with: try draft(amount: "4500.00", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.delete(id: record.id, in: context)
        }
        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.create(
                try draft(amount: "10.00", description: "Late coffee", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }

        // The closed period still reads exactly as it was completed.
        let kept = try #require(try TransactionManagement.transaction(id: record.id, in: context))
        #expect(kept.amountCanonical == "4000")
        #expect(try TransactionManagement.actuals(in: january, in: context).expenses["ZAR"] == 4000)

        // February is still open, so the register keeps working.
        _ = try TransactionManagement.create(
            try draft(amount: "12.00", date: "2026-02-03", description: "Coffee", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
    }

    // MARK: AC-6: data survives relaunch and failure recovery

    @Test func movementsSurviveRelaunch() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let expenseID: UUID
        let refundID: UUID
        let coffeeID: UUID

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let groceries = try category(context, "Groceries")
            let expense = try TransactionManagement.create(
                try draft(amount: "600.00", description: "Winter coat", categoryID: groceries.id, note: "kept the slip"),
                accountingDay: 1,
                in: context
            )
            let refund = try TransactionManagement.create(
                try draft(kind: .refund, amount: "150.00", description: "Coat returned", categoryID: groceries.id, refundedTransactionID: expense.id),
                accountingDay: 1,
                in: context
            )
            let coffee = try TransactionManagement.create(
                try draft(amount: "40.00", description: "Coffee", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
            expenseID = expense.id
            refundID = refund.id
            coffeeID = coffee.id
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let expense = try #require(try TransactionManagement.transaction(id: expenseID, in: context))
            let refund = try #require(try TransactionManagement.transaction(id: refundID, in: context))
            #expect(expense.descriptionText == "Winter coat")
            #expect(expense.note == "kept the slip")
            #expect(expense.periodStartISO == "2026-01-01")
            #expect(refund.linkedTransactionID == expenseID)

            let actuals = try TransactionManagement.actuals(in: period(containing: "2026-01-15"), in: context)
            #expect(actuals.expenses["ZAR"] == 490)
            #expect(actuals.refundCount == 1)

            // An amount edited after the relaunch is what the next relaunch reads. The movement
            // edited here has no refunds, because an expense that has them is fixed in its amount,
            // currency and category by the rule this file asserts in full further down.
            try TransactionManagement.update(
                id: coffeeID,
                with: try draft(amount: "65.00", description: "Coffee", categoryID: expense.categoryID),
                accountingDay: 1,
                in: context
            )
            // The freeze holds across a relaunch too, and a refused edit writes nothing.
            #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
                try TransactionManagement.update(
                    id: expenseID,
                    with: try draft(amount: "650.00", description: "Winter coat", categoryID: expense.categoryID),
                    accountingDay: 1,
                    in: context
                )
            }
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let expense = try #require(try TransactionManagement.transaction(id: expenseID, in: context))
            let coffee = try #require(try TransactionManagement.transaction(id: coffeeID, in: context))
            #expect(coffee.amountCanonical == "65")
            #expect(expense.amountCanonical == "600")
            #expect(expense.descriptionText == "Winter coat")
            let actuals = try TransactionManagement.actuals(in: period(containing: "2026-01-15"), in: context)
            #expect(actuals.expenses["ZAR"] == 515)
        }
    }

    // MARK: Duplicates are flagged, never merged (PRD-002 rule 4.7)

    @Test func aLikelyDuplicateIsFlaggedAndKeptOnlyWhenConfirmed() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let first = try TransactionManagement.create(
            try draft(amount: "412.50", description: "Weekend shop", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.possibleDuplicate(existingIDs: [first.id])) {
            try TransactionManagement.create(
                try draft(amount: "412.50", description: "Weekend shop", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).count == 1)

        // Confirmed, both exist: the register never decides on the user's behalf that one is noise.
        _ = try TransactionManagement.create(
            try draft(amount: "412.50", description: "Weekend shop", categoryID: groceries.id),
            confirmDuplicate: true,
            accountingDay: 1,
            in: context
        )
        #expect(try TransactionManagement.transactions(in: context).count == 2)
        #expect(try TransactionManagement.possibleDuplicates(
            for: try draft(amount: "412.50", categoryID: groceries.id),
            in: context
        ).count == 2)
    }

    @Test func anEditIsNotADuplicateOfItself() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let record = try TransactionManagement.create(
            try draft(amount: "412.50", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        try TransactionManagement.update(
            id: record.id,
            with: try draft(amount: "412.50", description: "Weekend shop, corrected", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let updated = try #require(try TransactionManagement.transaction(id: record.id, in: context))
        #expect(updated.descriptionText == "Weekend shop, corrected")
    }

    // MARK: Links say what the movement answers

    @Test func linksAreCheckedAndKeptOnTheSideTheyBelongTo() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expected = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-01-05"),
            amount: try amount("32000.00"),
            note: nil,
            accountingDay: 1,
            in: context
        )

        let income = try TransactionManagement.create(
            try draft(kind: .income, amount: "32000.00", description: "Salary", linkedExpectedEventID: expected.id),
            accountingDay: 1,
            in: context
        )
        #expect(income.linkedExpectedEventID == expected.id)

        #expect(throws: TransactionError.linkedExpectationNotFound) {
            try TransactionManagement.create(
                try draft(kind: .income, amount: "1.00", description: "Odd", linkedExpectedEventID: UUID()),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.incomeLinkOnlyOnIncome) {
            try TransactionManagement.create(
                try draft(categoryID: groceries.id, linkedExpectedEventID: expected.id),
                accountingDay: 1,
                in: context
            )
        }

        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var commitment = CommitmentDraft()
        commitment.name = "Rent"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = try date("2026-01-01")
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        let created = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let payment = try TransactionManagement.create(
            try draft(amount: "4000.00", description: "January rent", categoryID: groceries.id, linkedCommitmentID: created.id),
            accountingDay: 1,
            in: context
        )
        #expect(payment.linkedCommitmentID == created.id)

        #expect(throws: TransactionError.commitmentLinkOnlyOnAnExpense) {
            try TransactionManagement.create(
                try draft(kind: .income, amount: "5.00", description: "Odd", linkedCommitmentID: created.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.linkedCommitmentNotFound) {
            try TransactionManagement.create(
                try draft(amount: "5.00", description: "Odd", categoryID: groceries.id, linkedCommitmentID: UUID()),
                accountingDay: 1,
                in: context
            )
        }
    }

    // MARK: The register's filters

    @Test func theRegisterFiltersByPeriodKindCategoryAndText() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let transport = try category(context, "Transport")

        _ = try TransactionManagement.create(
            try draft(amount: "400.00", description: "Groceries run", categoryID: groceries.id, note: "Saturday"),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(amount: "150.00", description: "Taxi home", categoryID: transport.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .income, amount: "32000.00", description: "Salary"),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(amount: "900.00", date: "2026-02-10", description: "February groceries", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        let january = try period(containing: "2026-01-15")
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 3)
        #expect(try TransactionManagement.transactions(in: january, kind: .expense, in: context).count == 2)
        #expect(try TransactionManagement.transactions(in: january, kind: .income, in: context).count == 1)
        #expect(try TransactionManagement.transactions(in: january, kind: .expense, categoryID: transport.id, in: context).count == 1)
        #expect(try TransactionManagement.transactions(in: january, searchText: "saturday", in: context).count == 1)
        #expect(try TransactionManagement.transactions(in: january, searchText: "GROCERIES", in: context).count == 1)
        #expect(try TransactionManagement.transactions(in: january, searchText: "nothing here", in: context).isEmpty)
    }
    // MARK: Refund integrity: the pair may not be over-refunded, and a refunded expense is fixed

    @Test func refundsMayNotAddUpToMoreThanTheExpense() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .refund, amount: "500.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.refundExceedsTheExpense(remainingCanonical: "100", currencyCode: "ZAR")) {
            try TransactionManagement.create(
                try draft(kind: .refund, amount: "200.00", categoryID: groceries.id, refundedTransactionID: expense.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: context).count == 2)
    }

    @Test func refundsThatAddUpToExactlyTheExpenseAreAllowed() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .refund, amount: "250.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .refund, amount: "350.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )

        let actuals = try TransactionManagement.actuals(in: try period(containing: "2026-01-15"), in: context)
        #expect(actuals.expenses["ZAR"] == 0)
        #expect(try TransactionManagement.refundedTotal(of: expense.id, in: context) == 600)
    }

    @Test func aRefundEditCannotPushTheTotalPastTheExpense() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let refund = try TransactionManagement.create(
            try draft(kind: .refund, amount: "400.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )

        // The refund being edited is not counted against itself, so what it is measured against is
        // the whole expense: editing it past that is what the rule refuses.
        #expect(throws: TransactionError.refundExceedsTheExpense(remainingCanonical: "600", currencyCode: "ZAR")) {
            try TransactionManagement.update(
                id: refund.id,
                with: try draft(kind: .refund, amount: "700.00", categoryID: groceries.id, refundedTransactionID: expense.id),
                accountingDay: 1,
                in: context
            )
        }
        // Its own amount is not counted against itself, so a refund can also be corrected downward.
        try TransactionManagement.update(
            id: refund.id,
            with: try draft(kind: .refund, amount: "300.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )
        #expect(try TransactionManagement.transaction(id: refund.id, in: context)?.amountCanonical == "300")
    }

    @Test func anExpenseWithRefundsCannotChangeItsAmountCurrencyOrCategory() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let transport = try category(context, "Transport")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .refund, amount: "150.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
            try TransactionManagement.update(
                id: expense.id,
                with: try draft(amount: "500.00", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
            try TransactionManagement.update(
                id: expense.id,
                with: try draft(amount: "600.00", categoryID: transport.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
            try TransactionManagement.update(
                id: expense.id,
                with: try draft(amount: "600.00", currency: "USD", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.amountCanonical == "600")
    }

    @Test func anExpenseWithRefundsCannotBecomeARefund() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .refund, amount: "150.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )
        // The refund this change would write is one creation accepts on its own: same currency and
        // category as the expense it names, smaller than that expense, dated inside an open period.
        // What refuses the change is the freeze, not the rules a refund has to satisfy.
        let other = try TransactionManagement.create(
            try draft(amount: "700.00", date: "2026-01-12", description: "Sofa", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
            try TransactionManagement.update(
                id: expense.id,
                with: try draft(
                    kind: .refund,
                    amount: "600.00",
                    categoryID: groceries.id,
                    refundedTransactionID: other.id
                ),
                accountingDay: 1,
                in: context
            )
        }
        // The expense is still an expense, and the refunds still name one.
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.kindRawValue == TransactionKind.expense.rawValue)
        #expect(try TransactionManagement.refundsAgainst(id: expense.id, in: context).count == 1)
    }

    @Test func anExpenseWithRefundsKeepsItsWordsEditable() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", description: "Winter coat", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        _ = try TransactionManagement.create(
            try draft(kind: .refund, amount: "150.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )

        try TransactionManagement.update(
            id: expense.id,
            with: try draft(amount: "600.00", description: "Winter coat, blue", categoryID: groceries.id, note: "kept the slip"),
            accountingDay: 1,
            in: context
        )
        let edited = try #require(try TransactionManagement.transaction(id: expense.id, in: context))
        #expect(edited.descriptionText == "Winter coat, blue")
        #expect(edited.note == "kept the slip")
    }

    @Test func anExpenseCanBeEditedAgainOnceItsRefundsAreGone() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let refund = try TransactionManagement.create(
            try draft(kind: .refund, amount: "150.00", categoryID: groceries.id, refundedTransactionID: expense.id),
            accountingDay: 1,
            in: context
        )
        try TransactionManagement.delete(id: refund.id, in: context)

        try TransactionManagement.update(
            id: expense.id,
            with: try draft(amount: "550.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.amountCanonical == "550")
    }

    // MARK: Period filtering: the register reads history, not only today

    @Test func theRegisterReadsAPeriodThatIsNotTheCurrentOne() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let january = try period(containing: "2026-01-15")
        let february = try period(containing: "2026-02-15")
        let januaryMovement = try TransactionManagement.create(
            try draft(amount: "120.00", date: "2026-01-15", description: "January shop", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        let februaryMovement = try TransactionManagement.create(
            try draft(amount: "80.00", date: "2026-02-15", description: "February shop", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        #expect(try TransactionManagement.transactions(in: january, in: context).map(\.id) == [januaryMovement.id])
        #expect(try TransactionManagement.transactions(in: february, in: context).map(\.id) == [februaryMovement.id])
        #expect(try TransactionManagement.actuals(in: january, in: context).expenses["ZAR"] == 120)
    }

    @Test func aCompletedPeriodStaysReadableAfterItCloses() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let january = try period(containing: "2026-01-15")
        let movement = try TransactionManagement.create(
            try draft(amount: "120.00", date: "2026-01-15", description: "January shop", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        try completeAccount(for: january, in: context)

        #expect(try TransactionManagement.transactions(in: january, in: context).map(\.id) == [movement.id])
        #expect(try TransactionManagement.actuals(in: january, in: context).expenses["ZAR"] == 120)
    }
}
