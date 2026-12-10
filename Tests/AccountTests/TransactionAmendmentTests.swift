import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-07 AC-5: "completed-period corrections follow explicit amendment/audit rules". These tests are
/// that rule under load: who may correct a closed period, what is written when they do, and what the
/// audit still says afterwards. A refusal on its own is not an amendment rule, so every test here
/// corrects something rather than only checking that a correction is blocked.
@MainActor
struct TransactionAmendmentTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    // MARK: Fixtures

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fin07-amend-\(UUID().uuidString)", isDirectory: true)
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
        refundedTransactionID: UUID? = nil
    ) throws -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = kind
        draft.amount = try amount(value, currency)
        draft.date = try date(iso8601)
        draft.descriptionText = text
        draft.categoryID = categoryID
        draft.note = note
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

    private func januaryWithOneExpense(
        _ context: ModelContext
    ) throws -> (expense: TransactionRecord, groceries: FinancialCategoryRecord) {
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", description: "Winter coat", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        try completeAccount(for: try period(containing: "2026-01-15"), in: context)
        return (expense, groceries)
    }

    // MARK: The correction itself

    @Test func aCorrectionChangesTheMovementAndWritesTheAudit() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)

        let amendment = try TransactionAmendmentManagement.amend(
            id: expense.id,
            with: try draft(amount: "540.00", description: "Winter coat, sale price", categoryID: groceries.id),
            reason: "Typed the wrong price",
            accountingDay: 1,
            in: context,
            now: t0
        )

        let corrected = try #require(try TransactionManagement.transaction(id: expense.id, in: context))
        #expect(corrected.amountCanonical == "540")
        #expect(corrected.descriptionText == "Winter coat, sale price")
        // The movement keeps its id, so nothing that points at it is orphaned.
        #expect(corrected.id == expense.id)

        #expect(amendment.kind == .edited)
        #expect(amendment.transactionID == expense.id)
        #expect(amendment.reason == "Typed the wrong price")
        #expect(amendment.occurredAt == t0)
        #expect(amendment.periodStartISO == "2026-01-01")
        #expect(amendment.periodEndISO == "2026-01-31")
        #expect(amendment.changedFields == ["amountCanonical", "descriptionText"])
        #expect(amendment.beforeJSON?.contains("\"600\"") == true)
        #expect(amendment.afterJSON?.contains("\"540\"") == true)

        let recorded = try TransactionAmendmentManagement.amendments(
            in: try period(containing: "2026-01-15"),
            in: context
        )
        #expect(recorded.map(\.id) == [amendment.id])
    }

    @Test func aCorrectionWithoutAReasonIsRefused() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)

        #expect(throws: TransactionAmendmentError.reasonRequired) {
            try TransactionAmendmentManagement.amend(
                id: expense.id,
                with: try draft(amount: "540.00", categoryID: groceries.id),
                reason: "   ",
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.amountCanonical == "600")
        #expect(try TransactionAmendmentManagement.amendments(forTransaction: expense.id, in: context).isEmpty)
    }

    @Test func anOpenPeriodIsEditedDirectlyRatherThanAmended() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        let expense = try TransactionManagement.create(
            try draft(amount: "600.00", categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionAmendmentError.amendmentNeedsACompletedPeriod) {
            try TransactionAmendmentManagement.amend(
                id: expense.id,
                with: try draft(amount: "540.00", categoryID: groceries.id),
                reason: "Typed the wrong price",
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionAmendmentError.amendmentNeedsACompletedPeriod) {
            try TransactionAmendmentManagement.remove(id: expense.id, reason: "Typed the wrong price", in: context)
        }
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.amountCanonical == "600")
    }

    @Test func aPlainWriteInACompletedPeriodIsStillRefused() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)

        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.update(
                id: expense.id,
                with: try draft(amount: "540.00", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.delete(id: expense.id, in: context)
        }
        #expect(throws: TransactionError.completedPeriodRequiresAmendment) {
            try TransactionManagement.create(
                try draft(amount: "50.00", description: "Late receipt", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.amountCanonical == "600")
    }

    @Test func aForgottenMovementCanBeAddedToACompletedPeriod() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")
        try completeAccount(for: try period(containing: "2026-01-15"), in: context)

        let (record, amendment) = try TransactionAmendmentManagement.record(
            try draft(amount: "90.00", date: "2026-01-20", description: "Parking", categoryID: groceries.id),
            reason: "Forgot the parking slip",
            accountingDay: 1,
            in: context,
            now: t0
        )

        #expect(record.periodStartISO == "2026-01-01")
        #expect(amendment.kind == .created)
        #expect(amendment.reason == "Forgot the parking slip")
        #expect(amendment.beforeJSON == nil)
        #expect(amendment.afterJSON?.contains("\"90\"") == true)
        #expect(try TransactionManagement.actuals(in: try period(containing: "2026-01-15"), in: context).expenses["ZAR"] == 90)
    }

    @Test func aMovementCanBeRemovedByAmendmentAndTheAuditKeepsWhatItWas() throws {
        let context = try makeContext()
        let (expense, _) = try januaryWithOneExpense(context)

        let amendments = try TransactionAmendmentManagement.remove(
            id: expense.id,
            reason: "That was a duplicate",
            in: context,
            now: t0
        )

        #expect(amendments.count == 1)
        let amendment = try #require(amendments.first)
        #expect(amendment.kind == .deleted)
        #expect(amendment.transactionID == expense.id)
        #expect(amendment.reason == "That was a duplicate")
        #expect(amendment.afterJSON == nil)
        #expect(amendment.beforeJSON?.contains("Winter coat") == true)
        #expect(try TransactionManagement.transaction(id: expense.id, in: context) == nil)
        #expect(try TransactionAmendmentManagement.amendments(forTransaction: expense.id, in: context).count == 1)
        // The audit is readable from the period even though the movement is gone.
        #expect(try TransactionAmendmentManagement.amendments(in: try period(containing: "2026-01-15"), in: context).count == 1)
    }

    @Test func aCorrectionChangesWhatTheClosedPeriodReports() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)
        let january = try period(containing: "2026-01-15")
        #expect(try TransactionManagement.actuals(in: january, in: context).expenses["ZAR"] == 600)

        try TransactionAmendmentManagement.amend(
            id: expense.id,
            with: try draft(amount: "540.00", categoryID: groceries.id),
            reason: "Typed the wrong price",
            accountingDay: 1,
            in: context,
            now: t0
        )

        // The register has no completed snapshot, so the period's actuals are calculated from the
        // movements as they stand: the correction is visible, and the audit row is why.
        #expect(try TransactionManagement.actuals(in: january, in: context).expenses["ZAR"] == 540)
        #expect(try TransactionAmendmentManagement.amendments(in: january, in: context).count == 1)
    }

    // MARK: The rules a correction cannot bend

    @Test func aCorrectionCannotMoveAnExpenseOutFromUnderItsRefunds() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)
        let refund = try TransactionAmendmentManagement.record(
            try draft(kind: .refund, amount: "150.00", date: "2026-01-25", categoryID: groceries.id, refundedTransactionID: expense.id),
            reason: "Coat was partly returned",
            accountingDay: 1,
            in: context
        ).record

        #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
            try TransactionAmendmentManagement.amend(
                id: expense.id,
                with: try draft(amount: "500.00", categoryID: groceries.id),
                reason: "Price was wrong",
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.amountCanonical == "600")
        #expect(try TransactionManagement.transaction(id: refund.id, in: context)?.linkedTransactionID == expense.id)
    }

    @Test func aCorrectionCannotTurnAnExpenseIntoARefund() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)
        _ = try TransactionAmendmentManagement.record(
            try draft(kind: .refund, amount: "150.00", date: "2026-01-25", categoryID: groceries.id, refundedTransactionID: expense.id),
            reason: "Coat was partly returned",
            accountingDay: 1,
            in: context
        )
        // A second expense in the closed period, so the refund the correction would write is one the
        // amendment path accepts on its own: same currency and category, smaller than its target.
        let other = try TransactionAmendmentManagement.record(
            try draft(amount: "700.00", date: "2026-01-28", description: "Sofa", categoryID: groceries.id),
            reason: "Sofa paid from the same account",
            accountingDay: 1,
            in: context
        ).record

        #expect(throws: TransactionError.expenseIsFixedByItsRefunds) {
            try TransactionAmendmentManagement.amend(
                id: expense.id,
                with: try draft(
                    kind: .refund,
                    amount: "600.00",
                    date: "2026-01-15",
                    categoryID: groceries.id,
                    refundedTransactionID: other.id
                ),
                reason: "Booked it as a refund",
                accountingDay: 1,
                in: context
            )
        }
        // Nothing was written: the movement is still an expense, its refunds still name it, and the
        // refused correction left no audit row behind.
        #expect(try TransactionManagement.transaction(id: expense.id, in: context)?.kindRawValue == TransactionKind.expense.rawValue)
        #expect(try TransactionManagement.refundsAgainst(id: expense.id, in: context).count == 1)
        #expect(try TransactionAmendmentManagement.amendments(forTransaction: expense.id, in: context).isEmpty)
    }

    @Test func aCorrectionCannotOverRefundAnExpense() throws {
        let context = try makeContext()
        let (expense, groceries) = try januaryWithOneExpense(context)
        _ = try TransactionAmendmentManagement.record(
            try draft(kind: .refund, amount: "500.00", date: "2026-01-25", categoryID: groceries.id, refundedTransactionID: expense.id),
            reason: "Coat was returned",
            accountingDay: 1,
            in: context
        )

        #expect(throws: TransactionError.refundExceedsTheExpense(remainingCanonical: "100", currencyCode: "ZAR")) {
            try TransactionAmendmentManagement.record(
                try draft(kind: .refund, amount: "150.00", date: "2026-01-26", categoryID: groceries.id, refundedTransactionID: expense.id),
                reason: "Second return",
                accountingDay: 1,
                in: context
            )
        }
        #expect(try TransactionManagement.transactions(in: try period(containing: "2026-01-15"), in: context).count == 2)
    }

    @Test func aTransferIsRemovedAsAPairByAmendmentAndEditedOnNeitherSide() throws {
        let context = try makeContext()
        let wallet = try FinancialAccountManagement.create(
            name: "Wallet", kind: .cash, currencyCode: "ZAR", in: context
        )
        let savings = try FinancialAccountManagement.create(
            name: "Savings", kind: .bank, currencyCode: "ZAR", in: context
        )
        var transfer = TransferDraft()
        transfer.fromAccountID = wallet.id
        transfer.toAccountID = savings.id
        transfer.amount = try amount("400.00")
        transfer.date = try date("2026-01-15")
        transfer.descriptionText = "To savings"
        let (debit, _) = try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context)
        try completeAccount(for: try period(containing: "2026-01-15"), in: context)

        var edit = TransactionDraft()
        edit.kind = .transfer
        edit.amount = try amount("450.00")
        edit.date = try date("2026-01-15")
        edit.descriptionText = "To savings"
        edit.accountID = wallet.id
        #expect(throws: TransactionError.transferSideCannotBeEdited) {
            try TransactionAmendmentManagement.amend(
                id: debit.id,
                with: edit,
                reason: "Wrong amount",
                accountingDay: 1,
                in: context
            )
        }

        let amendments = try TransactionAmendmentManagement.remove(
            id: debit.id,
            reason: "Wrong amount, recorded again",
            in: context
        )
        #expect(amendments.count == 2)
        #expect(amendments.allSatisfy { $0.kind == .deleted })
        #expect(amendments.allSatisfy { $0.reason == "Wrong amount, recorded again" })
        #expect(try TransactionManagement.transactions(in: try period(containing: "2026-01-15"), in: context).isEmpty)
    }

    // MARK: The audit survives a relaunch

    @Test func theAuditSurvivesRelaunch() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let expenseID: UUID
        let amendmentID: UUID

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let (expense, groceries) = try januaryWithOneExpense(context)
            let amendment = try TransactionAmendmentManagement.amend(
                id: expense.id,
                with: try draft(amount: "540.00", description: "Winter coat", categoryID: groceries.id),
                reason: "Typed the wrong price",
                accountingDay: 1,
                in: context,
                now: t0
            )
            expenseID = expense.id
            amendmentID = amendment.id
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let amendments = try TransactionAmendmentManagement.amendments(forTransaction: expenseID, in: context)
            #expect(amendments.map(\.id) == [amendmentID])
            let amendment = try #require(amendments.first)
            #expect(amendment.reason == "Typed the wrong price")
            #expect(amendment.changedFields == ["amountCanonical"])
            #expect(amendment.beforeJSON?.contains("\"600\"") == true)
            #expect(amendment.afterJSON?.contains("\"540\"") == true)
            #expect(try TransactionManagement.transaction(id: expenseID, in: context)?.amountCanonical == "540")
        }
    }
}
