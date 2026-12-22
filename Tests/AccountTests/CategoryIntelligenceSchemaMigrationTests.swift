import Foundation
import SwiftData
import Testing
@testable import Account

/// #262: the V11 to V12 climb has to be survivable on a device that already holds data.
///
/// A store is written at version 11 - the version every build since the FIN-17 import fields writes -
/// and then opened with the plan the app builds today. Nothing here needs a device: the store is a
/// file. The test asserts what a person would notice if the climb went wrong: their movements, their
/// categories, their accounts and their import batches are all still there, and the new records can be
/// written afterwards.
@MainActor
struct CategoryIntelligenceSchemaMigrationTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a version 11 store with a category, an account, an import batch and two movements.
    ///
    /// The records are version 11's own frozen types, not the live classes: a version 11 container
    /// holds the frozen record set, and a store written with the live classes would be a store no
    /// shipped build ever wrote.
    private func writeVersionElevenStore(at storeURL: URL) throws -> (accountID: UUID, categoryID: UUID, batchID: UUID, movementIDs: [UUID]) {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV11.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)
        let category = AccountSchemaV6.FinancialCategoryRecord(
            name: "Groceries",
            kindRawValue: FinancialCategoryKind.expense.rawValue,
            expenseNatureRawValue: FinancialCategoryExpenseNature.variable.rawValue,
            sortOrder: 10
        )
        let account = AccountSchemaV6.FinancialAccountRecord(
            name: "Everyday",
            kindRawValue: FinancialAccountKind.bank.rawValue,
            currencyCode: "ZAR"
        )
        let batch = AccountSchemaV11.ImportBatchRecord(
            fileSHA256: "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0",
            fileByteCount: 1024,
            parserVersion: "1",
            rowCount: 8,
            importedRowCount: 2,
            accountID: account.id
        )
        let expense = AccountSchemaV11.TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "285.50",
            currencyCode: "ZAR",
            dateISO: "2026-12-19",
            periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31",
            accountID: account.id,
            categoryID: category.id,
            descriptionText: "Groceries",
            importBatchID: batch.id,
            sourceRecordNumber: 7
        )
        let income = AccountSchemaV11.TransactionRecord(
            kindRawValue: TransactionKind.income.rawValue,
            amountCanonical: "12400",
            currencyCode: "ZAR",
            dateISO: "2026-12-17",
            periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31",
            accountID: account.id,
            descriptionText: "Salary"
        )
        context.insert(category)
        context.insert(account)
        context.insert(batch)
        context.insert(expense)
        context.insert(income)
        try context.save()
        return (account.id, category.id, batch.id, [expense.id, income.id])
    }

    @Test("A store written at version 11 opens at version 12 with its records intact")
    func versionElevenStoreClimbsToTwelve() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let written = try writeVersionElevenStore(at: storeURL)

        // The same file, opened the way the app opens it today.
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)

        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == 2)
        let movements = try context.fetch(FetchDescriptor<TransactionRecord>())
        let imported = try #require(movements.first { $0.importBatchID != nil })
        #expect(imported.importBatchID == written.batchID, "the import batch link survived the climb")
        #expect(imported.sourceRecordNumber == 7, "the source row number survived the climb")
        #expect(imported.amountCanonical == "285.50", "the stored amount is kept as written, not re-formatted")
        #expect(imported.categoryID == written.categoryID)
        #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<FinancialAccountRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<ImportBatchRecord>()).count == 1)

        // The new records can be written in the climbed store, which is what proves the stage added
        // them rather than only that the plan lists them.
        let rule = try CategoryRuleRecord(
            scope: .user,
            transactionKindRawValue: TransactionKind.expense.rawValue,
            matchPattern: "checkers",
            targetCategoryID: written.categoryID,
            provenance: .userDefined
        )
        context.insert(rule)
        let candidate = CategoryCandidateRecord(
            transactionKindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "199.99",
            currencyCode: "ZAR",
            dateISO: "2026-12-20",
            descriptionText: "Checkers",
            accountID: written.accountID
        )
        context.insert(candidate)
        context.insert(CategorySuggestionRecord(
            candidateID: candidate.id,
            proposedCategoryID: written.categoryID,
            confidenceBandRawValue: "high"
        ))
        try context.save()

        #expect(try context.fetch(FetchDescriptor<CategoryRuleRecord>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<CategorySuggestionRecord>()).count == 1)
    }

    @Test("A rule cannot claim a scope it cannot read back")
    func ruleScopeIsValidatedAtCreation() throws {
        #expect(throws: CategoryIntelligenceError.accountRequiredForAccountScope) {
            _ = try CategoryRuleRecord(
                scope: .account,
                accountID: nil,
                transactionKindRawValue: TransactionKind.expense.rawValue,
                matchPattern: "checkers",
                targetCategoryID: UUID(),
                provenance: .userDefined
            )
        }
        #expect(throws: CategoryIntelligenceError.accountNotAllowedForUserScope) {
            _ = try CategoryRuleRecord(
                scope: .user,
                accountID: UUID(),
                transactionKindRawValue: TransactionKind.expense.rawValue,
                matchPattern: "checkers",
                targetCategoryID: UUID(),
                provenance: .userDefined
            )
        }
        #expect(throws: CategoryIntelligenceError.patternRequired) {
            _ = try CategoryRuleRecord(
                scope: .user,
                transactionKindRawValue: TransactionKind.expense.rawValue,
                matchPattern: "   ",
                targetCategoryID: UUID(),
                provenance: .userDefined
            )
        }
    }
}
