import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-04 (issue #79): the financial category record, its defaults and every management
/// operation, mapped to the issue's five acceptance criteria plus the V1 to V2 migration.
@MainActor
struct FinancialCategoryTests {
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

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fin04-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func seeded(_ container: ModelContainer) throws -> ModelContext {
        let context = container.mainContext
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return context
    }

    private func category(_ context: ModelContext, key: String) throws -> FinancialCategoryRecord {
        try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == key })
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    @discardableResult
    private func onceOff(_ container: ModelContainer, name: String, due: String) throws -> CommitmentRecord {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = starter.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try date(due)
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }

    @discardableResult
    private func completedJanuaryAccount(_ container: ModelContainer) throws -> CompletedAccountSnapshotRecord {
        let context = container.mainContext
        let period = try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        return try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)
    }

    // MARK: Defaults

    @Test func defaultsAreSeededOnce() throws {
        let container = try makeContainer()
        let context = try seeded(container)
        #expect(try FinancialCategoryManagement.all(in: context).count == FinancialCategoryDefaults.all.count)

        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        #expect(try FinancialCategoryManagement.all(in: context).count == FinancialCategoryDefaults.all.count)

        // Every default carries a stable identifier and a canonical key.
        for item in FinancialCategoryDefaults.all {
            let record = try category(context, key: item.key)
            #expect(record.id == FinancialCategoryDefaults.id(forKey: item.key))
            #expect(record.name == item.name)
            #expect(record.kindRawValue == item.kind.rawValue)
            #expect(record.isArchived == false)
        }
    }

    @Test func archivedDefaultIsNotSeededAgain() throws {
        let container = try makeContainer()
        let context = try seeded(container)
        let housing = try category(context, key: "housing")
        let housingID = housing.id
        try FinancialCategoryManagement.archive(id: housingID, in: context)

        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)

        let matches = try FinancialCategoryManagement.all(in: context).filter { $0.canonicalKey == "housing" }
        #expect(matches.count == 1)
        #expect(matches[0].isArchived)
        #expect(try FinancialCategoryManagement.all(in: context).count == FinancialCategoryDefaults.all.count)
    }

    // MARK: AC-1 category type is validated

    @Test func categoryTypeIsValidated() throws {
        for kind in FinancialCategoryKind.allCases {
            for use in FinancialCategoryUse.allCases {
                if FinancialCategoryRules.permittedUses(for: kind).contains(use) {
                    try FinancialCategoryRules.validate(kind: kind, for: use)
                } else {
                    #expect(throws: FinancialCategoryError.invalidUse(use: use, kind: kind.rawValue)) {
                        try FinancialCategoryRules.validate(kind: kind, for: use)
                    }
                }
            }
        }

        // A transfer never carries a category (FIN-02 section 5.4), whatever its kind.
        for kind in FinancialCategoryKind.allCases {
            #expect(throws: FinancialCategoryError.invalidUse(use: .transfer, kind: kind.rawValue)) {
                try FinancialCategoryRules.validate(kind: kind, for: .transfer)
            }
        }

        // A stored kind this version does not know is rejected, not guessed at.
        #expect(throws: FinancialCategoryError.unknownKind("investment")) {
            try FinancialCategoryRules.validate(kindRawValue: "investment", for: .budgetAllocation)
        }
    }

    // MARK: AC-2 custom categories persist across relaunch

    @Test func customCategoriesPersistAcrossRelaunch() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let createdID: UUID

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
            let record = try FinancialCategoryManagement.create(
                kind: .expense,
                name: "School fees",
                nature: .fixed,
                in: context
            )
            createdID = record.id
            try context.save()
        }

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            let records = try FinancialCategoryManagement.all(in: context)
            #expect(records.count == FinancialCategoryDefaults.all.count + 1)
            let restored = try #require(try FinancialCategoryManagement.record(id: createdID, in: context))
            #expect(restored.name == "School fees")
            #expect(restored.kindRawValue == FinancialCategoryKind.expense.rawValue)
            #expect(restored.expenseNatureRawValue == FinancialCategoryExpenseNature.fixed.rawValue)
            #expect(restored.isArchived == false)
            #expect(restored.sortOrder > 0)
        }
    }

    // MARK: AC-3 archiving preserves historical labels and reporting

    @Test func archivingKeepsHistoricalLabelsAndReporting() throws {
        let container = try makeContainer()
        let context = try seeded(container)
        let groceries = try category(context, key: "groceries")
        let groceriesID = groceries.id
        let label = groceries.name

        try FinancialCategoryManagement.archive(id: groceriesID, in: context)

        // The record, its name and its order are kept: a historical row still resolves its label.
        #expect(try FinancialCategoryManagement.label(for: groceriesID, in: context) == label)
        let archived = try #require(try FinancialCategoryManagement.record(id: groceriesID, in: context))
        #expect(archived.isArchived)
        #expect(archived.name == label)

        // It is no longer offered for new use.
        #expect(try FinancialCategoryManagement.active(in: context).contains { $0.id == groceriesID } == false)
        #expect(try FinancialCategoryManagement.selectable(in: context, for: .expenseTransaction).contains { $0.id == groceriesID } == false)

        // Restoring puts it back under the same name.
        try FinancialCategoryManagement.restore(id: groceriesID, in: context)
        #expect(try FinancialCategoryManagement.label(for: groceriesID, in: context) == label)
        #expect(try FinancialCategoryManagement.selectable(in: context, for: .expenseTransaction).contains { $0.id == groceriesID })
    }

    // MARK: AC-4 invalid category and transaction combinations are rejected

    @Test func invalidCategoryTransactionCombinationsAreRejected() throws {
        let container = try makeContainer()
        let context = try seeded(container)

        let salary = try category(context, key: "salary")
        #expect(throws: FinancialCategoryError.invalidUse(use: .expenseTransaction, kind: "income")) {
            try FinancialCategoryRules.validate(salary, for: .expenseTransaction)
        }

        let investments = try category(context, key: "investments")
        #expect(throws: FinancialCategoryError.invalidUse(use: .expenseTransaction, kind: "savings")) {
            try FinancialCategoryRules.validate(investments, for: .expenseTransaction)
        }
        #expect(throws: FinancialCategoryError.invalidUse(use: .incomeTransaction, kind: "savings")) {
            try FinancialCategoryRules.validate(investments, for: .incomeTransaction)
        }

        let groceries = try category(context, key: "groceries")
        #expect(throws: FinancialCategoryError.invalidUse(use: .transfer, kind: "expense")) {
            try FinancialCategoryRules.validate(groceries, for: .transfer)
        }

        // An archived category is refused for new use even when the kind would allow it.
        let groceriesID = groceries.id
        try FinancialCategoryManagement.archive(id: groceriesID, in: context)
        let archived = try #require(try FinancialCategoryManagement.record(id: groceriesID, in: context))
        #expect(throws: FinancialCategoryError.categoryArchived) {
            try FinancialCategoryRules.validate(archived, for: .expenseTransaction)
        }

        // The picker for a use only ever offers categories that permit it.
        #expect(try FinancialCategoryManagement.selectable(in: context, for: .expenseTransaction)
            .allSatisfy { $0.kindRawValue == FinancialCategoryKind.expense.rawValue })
        #expect(try FinancialCategoryManagement.selectable(in: context, for: .incomeTransaction)
            .allSatisfy { $0.kindRawValue == FinancialCategoryKind.income.rawValue })
        #expect(try FinancialCategoryManagement.selectable(in: context, for: .savingsContribution)
            .allSatisfy { $0.kindRawValue == FinancialCategoryKind.savings.rawValue })
    }

    // MARK: AC-5 category changes do not rewrite completed-period history

    @Test func categoryChangesDoNotRewriteCompletedPeriodHistory() throws {
        let container = try makeContainer()
        let context = try seeded(container)
        try onceOff(container, name: "Aardvark", due: "2027-01-10")
        try onceOff(container, name: "Zebra", due: "2027-01-20")
        let snapshot = try completedJanuaryAccount(container)

        func frozenEntries() throws -> [String] {
            try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>())
                .map { "\($0.commitmentName)|\($0.categoryLabel)|\($0.answerRawValue ?? "")|\($0.amountCanonical ?? "")" }
                .sorted()
        }

        let beforeEntries = try frozenEntries()
        let beforeSummary = snapshot.totalSummaryCanonicalJSON
        let beforeSnapshots = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count
        #expect(!beforeEntries.isEmpty)

        // Every FIN-04 change, against the categories the completed period was reported under.
        let groceries = try category(context, key: "groceries")
        let groceriesID = groceries.id
        try FinancialCategoryManagement.rename(id: groceriesID, to: "Food shopping", in: context)
        let variableGroup = try FinancialCategoryManagement.active(in: context, kind: .expense)
            .filter { $0.expenseNature == .variable }
            .map(\.id)
            .reversed()
        try FinancialCategoryManagement.reorder(Array(variableGroup), in: context)
        try FinancialCategoryManagement.archive(id: groceriesID, in: context)

        #expect(try frozenEntries() == beforeEntries)
        #expect(snapshot.totalSummaryCanonicalJSON == beforeSummary)
        #expect(try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == beforeSnapshots)
    }

    // MARK: Names and order

    @Test func duplicateNamesAreRejectedInsideAKind() throws {
        let container = try makeContainer()
        let context = try seeded(container)

        #expect(throws: FinancialCategoryError.duplicateName("Groceries")) {
            try FinancialCategoryManagement.create(kind: .expense, name: " groceries ", in: context)
        }
        #expect(throws: FinancialCategoryError.nameRequired) {
            try FinancialCategoryManagement.create(kind: .expense, name: "   ", in: context)
        }
        #expect(throws: FinancialCategoryError.nameTooLong(max: FinancialCategoryRules.maximumNameLength)) {
            try FinancialCategoryManagement.create(
                kind: .expense,
                name: String(repeating: "a", count: FinancialCategoryRules.maximumNameLength + 1),
                in: context
            )
        }

        // The same name is allowed under a different kind, and a default can be renamed.
        try FinancialCategoryManagement.create(kind: .savings, name: "Groceries", in: context)
        let groceries = try category(context, key: "groceries")
        try FinancialCategoryManagement.rename(id: groceries.id, to: "Food", in: context)
        #expect(try FinancialCategoryManagement.label(for: groceries.id, in: context) == "Food")
    }

    @Test func reorderSetsTheOrderInsideOneGroup() throws {
        let container = try makeContainer()
        let context = try seeded(container)
        let variable = try FinancialCategoryManagement.active(in: context, kind: .expense)
            .filter { $0.expenseNature == .variable }
        #expect(variable.count > 1)
        let reversed = variable.map(\.id).reversed()

        try FinancialCategoryManagement.reorder(Array(reversed), in: context)

        let after = try FinancialCategoryManagement.active(in: context, kind: .expense)
            .filter { $0.expenseNature == .variable }
        #expect(after.map(\.id) == Array(reversed))
        #expect(after.map(\.sortOrder) == after.indices.map { ($0 + 1) * FinancialCategoryRules.orderStep })

        // A group cannot be mixed with another group's categories.
        let income = try #require(try FinancialCategoryManagement.active(in: context, kind: .income).first)
        #expect(throws: FinancialCategoryError.categoriesFromDifferentGroups) {
            try FinancialCategoryManagement.reorder([income.id, after[0].id], in: context)
        }
    }

    @Test func deleteIsRefusedForReferencedAndDefaultCategories() throws {
        let container = try makeContainer()
        let context = try seeded(container)
        let custom = try FinancialCategoryManagement.create(kind: .expense, name: "School fees", in: context)
        let customID = custom.id

        // A category something depends on is archived, never deleted.
        #expect(throws: FinancialCategoryError.categoryInUse) {
            try FinancialCategoryManagement.delete(
                id: customID,
                in: context,
                usage: FinancialCategoryUsage(transactionCount: 1)
            )
        }
        #expect(throws: FinancialCategoryError.categoryInUse) {
            try FinancialCategoryManagement.delete(
                id: customID,
                in: context,
                usage: FinancialCategoryUsage(budgetLineCount: 2)
            )
        }
        #expect(try FinancialCategoryManagement.record(id: customID, in: context) != nil)

        // Unused, a custom category can go.
        try FinancialCategoryManagement.delete(id: customID, in: context, usage: .none)
        #expect(try FinancialCategoryManagement.record(id: customID, in: context) == nil)

        // A default is never deleted: archiving is how it leaves the picker, which also stops it
        // being seeded again on the next launch.
        let housing = try category(context, key: "housing")
        #expect(throws: FinancialCategoryError.defaultCategoryIsArchiveOnly) {
            try FinancialCategoryManagement.delete(id: housing.id, in: context, usage: .none)
        }
        #expect(try FinancialCategoryManagement.record(id: housing.id, in: context) != nil)
    }

    @Test func importLabelsMapToCategories() throws {
        let container = try makeContainer()
        let context = try seeded(container)

        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context)?.canonicalKey == "groceries")
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: " groceries ", in: context)?.canonicalKey == "groceries")
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "emergency-fund", in: context)?.canonicalKey == "emergency-fund")

        let custom = try FinancialCategoryManagement.create(kind: .expense, name: "School fees", in: context)
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "school fees", in: context)?.id == custom.id)

        // An archived category still maps, so an old export keeps its labels.
        try FinancialCategoryManagement.archive(id: custom.id, in: context)
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "School fees", in: context)?.id == custom.id)

        // Unknown labels are left for the import to ask about.
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "Yacht fuel", in: context) == nil)
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "   ", in: context) == nil)
    }

    // MARK: Migration

    @Test func eachSchemaVersionOnlyAddsRecords() {
        // Each version adds its own records and nothing else: one, then three, then two, then one,
        // then one, then two.
        #expect(AccountSchemaV2.models.count == AccountSchemaV1.models.count + 1)
        #expect(AccountSchemaV3.models.count == AccountSchemaV2.models.count + 3)
        #expect(AccountSchemaV4.models.count == AccountSchemaV3.models.count + 2)
        #expect(AccountSchemaV5.models.count == AccountSchemaV4.models.count + 1)
        #expect(AccountSchemaV6.models.count == AccountSchemaV5.models.count + 1)
        #expect(AccountSchemaV7.models.count == AccountSchemaV6.models.count + 2)
        #expect(AccountSchemaV8.models.count == AccountSchemaV7.models.count + 1)

        // The current version, the schema list and the stage list are asserted in one place, so the
        // next stage's bump edits `SchemaExpectations` and not every test that mentions a version.
        SchemaExpectations.expectTheCurrentSchema()
    }

    @Test func migrationFromVersionOneKeepsEveryRecord() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let categoryID = UUID()
        let commitmentID = UUID()

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(CategoryRecord(
                id: categoryID,
                kindRawValue: "custom",
                name: "Home",
                createdAt: t0,
                updatedAt: t0
            ))
            context.insert(CommitmentRecord(
                id: commitmentID,
                name: "Rent",
                categoryID: categoryID,
                kindRawValue: "recurring",
                amountCanonical: "1200.50",
                currencyCode: "USD",
                createdAt: t0,
                updatedAt: t0
            ))
            try context.save()
        }

        // First open at version 2: the migration adds the record type and leaves the store's own
        // records exactly as they were.
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Home"])
            let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
            #expect(commitments.map(\.name) == ["Rent"])
            #expect(commitments.first?.amountCanonical == "1200.50")
            #expect(commitments.first?.currencyCode == "USD")
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).isEmpty)

            try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).count == FinancialCategoryDefaults.all.count)
            try context.save()
        }

        // Reopening the migrated store keeps every record and does not duplicate the defaults.
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Home"])
            #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).map(\.name) == ["Rent"])
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).count == FinancialCategoryDefaults.all.count)

            try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
            #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).count == FinancialCategoryDefaults.all.count)
        }
    }
}
