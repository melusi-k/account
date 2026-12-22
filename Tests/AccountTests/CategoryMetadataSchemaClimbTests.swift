import Foundation
import SwiftData
import Testing
@testable import Account

/// #262: a store written at version 12 — the version v0.2.1325 shipped — has to climb to version 13
/// with everything in it, and the categories it holds must arrive without metadata rather than with a
/// guessed token or symbol.
///
/// The store is written with version 12's own frozen copies, because that is what a version 12 build
/// wrote: the earlier versions' copies for the records it reused, and its own copies of the three
/// Category Intelligence records. Opening it with the plan the app builds today is the climb.
@MainActor
struct CategoryMetadataSchemaClimbTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeVersionTwelveStore(at storeURL: URL) throws -> (categoryID: UUID, candidateID: UUID) {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV12.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)
        let category = AccountSchemaV6.FinancialCategoryRecord(
            name: "Groceries",
            kindRawValue: FinancialCategoryKind.expense.rawValue,
            expenseNatureRawValue: FinancialCategoryExpenseNature.variable.rawValue,
            canonicalKey: "expense.variable.groceries",
            sortOrder: 10
        )
        let candidate = AccountSchemaV12.CategoryCandidateRecord(
            id: UUID(),
            transactionKindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "285.50",
            currencyCode: "ZAR",
            dateISO: "2026-12-19",
            descriptionText: "CHECKERS",
            accountID: nil,
            sourceContextJSON: nil,
            committedTransactionID: nil,
            createdAt: .now,
            updatedAt: .now
        )
        let rule = AccountSchemaV12.CategoryRuleRecord(
            id: UUID(),
            scopeRawValue: CategoryRuleScope.user.rawValue,
            accountID: nil,
            transactionKindRawValue: TransactionKind.expense.rawValue,
            matchPattern: "checkers",
            targetCategoryID: category.id,
            isEnabled: true,
            provenanceRawValue: CategoryRuleProvenance.userDefined.rawValue,
            evidenceJSON: nil,
            isSuppressed: false,
            createdAt: .now,
            updatedAt: .now
        )
        let suggestion = AccountSchemaV12.CategorySuggestionRecord(
            id: UUID(),
            candidateID: candidate.id,
            proposedCategoryID: category.id,
            proposedNewCategoryName: nil,
            evidenceJSON: nil,
            confidenceBandRawValue: "high",
            statusRawValue: CategorySuggestionStatus.pending.rawValue,
            operationID: UUID(),
            committedTransactionID: nil,
            outcomeErrorText: nil,
            createdAt: .now,
            updatedAt: .now
        )
        context.insert(category)
        context.insert(candidate)
        context.insert(rule)
        context.insert(suggestion)
        try context.save()
        return (category.id, candidate.id)
    }

    @Test("A store written at version 12 opens at version 13 with its categories and Category Intelligence records intact")
    func versionTwelveStoreClimbsToThirteen() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let written = try writeVersionTwelveStore(at: storeURL)

        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)

        let categories = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
        let groceries = try #require(categories.first { $0.id == written.categoryID })
        #expect(groceries.name == "Groceries", "the category survived the climb")
        #expect(groceries.canonicalKey == "expense.variable.groceries", "a default's canonical key survived the climb")
        // The fields arrived with the version, and a record written before them carries none of them.
        #expect(groceries.colorTokenRawValue == nil)
        #expect(groceries.symbolName == nil)
        #expect(groceries.summary == nil)
        #expect(groceries.colorToken == FinancialCategoryMetadata.defaultColorToken)

        #expect(try context.fetch(FetchDescriptor<CategoryRuleRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<CategoryCandidateRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<CategorySuggestionRecord>()).count == 1)

        // Metadata can be written in the climbed store, which is what proves the version added the
        // fields rather than only that the plan lists it.
        try FinancialCategoryManagement.setMetadata(
            id: groceries.id, colorToken: "mint", symbolName: "cart", summary: "Food", in: context
        )
        #expect(groceries.colorTokenRawValue == "mint")
        #expect(groceries.symbolName == "cart")
    }
}
