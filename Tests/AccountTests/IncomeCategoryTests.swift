import Foundation
import SwiftData
import Testing
@testable import Account

/// #361: the kind/category matrix at the canonical write boundary.
///
/// Every pair the boundary can be handed is exercised here, accepted or rejected, so the matrix is
/// pinned rather than described. The two halves are separate on purpose: `validateCategory` decides
/// whether a category must be present, and `categoryUse(for:categoryKind:)` decides which use the
/// movement makes of the one it was given.
@MainActor
struct IncomeCategoryTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func draft(
        kind: TransactionKind,
        amount value: String = "100.00",
        description text: String = "Movement",
        categoryID: UUID? = nil
    ) throws -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = kind
        draft.amount = try DecimalAmount(value: value, currencyCode: "ZAR")
        draft.date = try CivilDate(iso8601: "2026-01-10")
        draft.descriptionText = text
        draft.categoryID = categoryID
        return draft
    }

    // MARK: Accepted pairs

    @Test func anIncomeMovementMayCarryAnIncomeCategory() throws {
        let context = try makeContext()
        let salary = try category(context, "Salary")

        let income = try TransactionManagement.create(
            try draft(kind: .income, amount: "32000.00", description: "Salary", categoryID: salary.id),
            accountingDay: 1,
            in: context
        )

        #expect(income.categoryID == salary.id)
    }

    @Test func anIncomeMovementStillNeedsNoCategory() throws {
        let context = try makeContext()

        let income = try TransactionManagement.create(
            try draft(kind: .income, amount: "1500.00", description: "Refund from a friend"),
            accountingDay: 1,
            in: context
        )

        #expect(income.categoryID == nil)
    }

    @Test func anExpenseMayStillCarryASavingsCategory() throws {
        let context = try makeContext()
        let emergencyFund = try category(context, "Emergency fund")

        // FIN-11: a contribution to a savings goal is recorded as an expense carrying a savings
        // category, and that category's permitted use is its own.
        let contribution = try TransactionManagement.create(
            try draft(kind: .expense, description: "Monthly contribution", categoryID: emergencyFund.id),
            accountingDay: 1,
            in: context
        )

        #expect(contribution.categoryID == emergencyFund.id)
    }

    // MARK: Rejected pairs

    @Test func anIncomeMovementCannotCarryAnExpenseCategory() throws {
        let context = try makeContext()
        let groceries = try category(context, "Groceries")

        #expect(throws: FinancialCategoryError.invalidUse(use: .incomeTransaction, kind: "expense")) {
            _ = try TransactionManagement.create(
                try draft(kind: .income, description: "Not groceries", categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func anExpenseCannotCarryAnIncomeCategory() throws {
        let context = try makeContext()
        let salary = try category(context, "Salary")

        #expect(throws: FinancialCategoryError.invalidUse(use: .expenseTransaction, kind: "income")) {
            _ = try TransactionManagement.create(
                try draft(kind: .expense, description: "Not a salary", categoryID: salary.id),
                accountingDay: 1,
                in: context
            )
        }
    }

    @Test func aTransferCannotCarryAnyCategory() throws {
        // Asserted on the rule itself rather than through the write path: a transfer is recorded as a
        // pair, and the pair check runs before the category check, so the write path would answer
        // `transferMustBeRecordedAsAPair` here and this rule would never be exercised.
        #expect(throws: TransactionError.categoryNotAllowed(kind: .transfer)) {
            try TransactionRules.validateCategory(UUID(), kind: .transfer)
        }
        #expect(throws: Never.self) {
            try TransactionRules.validateCategory(nil, kind: .transfer)
        }
    }

    @Test func anExpenseStillNeedsACategory() throws {
        let context = try makeContext()

        #expect(throws: TransactionError.categoryRequired(kind: .expense)) {
            _ = try TransactionManagement.create(
                try draft(kind: .expense, description: "No category"),
                accountingDay: 1,
                in: context
            )
        }
    }

    // MARK: The use is chosen from the movement's kind

    @Test func theUseComesFromTheMovementNotTheCategory() {
        #expect(TransactionRules.categoryUse(for: .income, categoryKind: .income) == .incomeTransaction)
        #expect(TransactionRules.categoryUse(for: .expense, categoryKind: .expense) == .expenseTransaction)
        #expect(TransactionRules.categoryUse(for: .refund, categoryKind: .expense) == .expenseTransaction)
        #expect(TransactionRules.categoryUse(for: .expense, categoryKind: .savings) == .savingsContribution)
        #expect(TransactionRules.categoryUse(for: .transfer, categoryKind: .income) == .transfer)
    }
}
