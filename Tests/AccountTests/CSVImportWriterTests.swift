import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-17 (#92): the production import writer. These prove the writer refuses on its own terms rather
/// than trusting the screen: an unresolved row, an undecided duplicate or a missing account stops the
/// whole batch, only the reviewed rows are added, a failure midway leaves nothing behind, and the
/// receipt names exactly what the import put in so those entries can be exported back out.
@MainActor
struct CSVImportWriterTests {
    private struct Fixture {
        let directory: URL
        let container: ModelContainer
        let account: FinancialAccountRecord
        let category: FinancialCategoryRecord
        let existing: TransactionRecord
    }

    private func fixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let config = ModelConfiguration("WriterFixture", schema: schema,
            url: directory.appendingPathComponent("fixture.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: AccountMigrationPlan.self, configurations: [config])
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let account = FinancialAccountRecord(name: "Everyday", kindRawValue: FinancialAccountKind.bank.rawValue, currencyCode: "ZAR")
        let category = FinancialCategoryRecord(name: "Groceries", kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 1)
        let existing = TransactionRecord(kindRawValue: TransactionKind.income.rawValue,
            amountCanonical: "50", currencyCode: "ZAR", dateISO: "2026-12-17", periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31", accountID: account.id, descriptionText: "Already recorded")
        context.insert(account)
        context.insert(category)
        context.insert(existing)
        try context.save()
        return Fixture(directory: directory, container: container, account: account, category: category, existing: existing)
    }

    /// Two clean rows and one that cannot be read: a duplicate of the movement already in the account, a
    /// valid expense, and a row whose amount is not a number.
    private let source = """
    date,description,amount,currency,category
    2026-12-17,Pay,50,ZAR,
    2026-12-18,Invalid row,broken,ZAR,
    2026-12-19,Café,-12.5,ZAR,Groceries
    """

    private func preview(_ fixture: Fixture, excluded: Set<Int> = [], included: Set<Int> = []) throws -> CSVImportPreview {
        var mapping = CSVColumnMapping()
        mapping.hasHeaderRow = true
        mapping.dateFormat = .isoYearMonthDay
        mapping.decimalConvention = .dotDecimalPoint
        mapping.amountConvention = .signedAmount
        mapping.defaultCurrencyCode = "ZAR"
        mapping.columnByField = [.date: 0, .description: 1, .amount: 2, .currency: 3, .category: 4]
        let categoryID = fixture.category.id
        let existingID = fixture.existing.id
        let existingKey = try #require(CSVPreviewDuplicateKey.indexedRecord(fixture.existing)).key
        return try CSVImportPreviewBuilder.build(
            records: try CSVRecordParser.parse(Data(source.utf8)),
            mapping: mapping,
            expectedCurrencyCode: "ZAR",
            excludedRecordNumbers: excluded,
            includedDuplicateRecordNumbers: included,
            resolveCategoryID: { $0 == "Groceries" ? categoryID : nil },
            existingDuplicateIDs: { CSVPreviewDuplicateKey($0) == existingKey ? [existingID] : [] }
        )
    }

    private func plan(_ preview: CSVImportPreview, fixture: Fixture, kept: [Int] = [],
                      unresolved: [Int] = [], accountID: UUID? = nil,
                      newAccount: CSVPreviewWriteSet.NewAccount? = nil) throws -> CSVPreviewWriteSet {
        let rows = try preview.writeSet.map { row in
            CSVPreviewWriteSet.Row(id: row.sourceRecordNumber, candidate: try #require(row.candidate),
                                   existingDuplicateIDs: row.duplicateIDs, completedPeriod: nil,
                                   sourceValuesJSON: CSVImportProvenance.json(rawFields: row.rawFields, corrections: [:]))
        }
        let set = CSVPreviewWriteSet(accountID: accountID ?? fixture.account.id, accountName: fixture.account.name,
            source: CSVImportSourceIdentity(sha256: String(repeating: "0", count: 64), byteCount: 0),
            parserVersion: CSVImportProvenance.parserVersion, adapterIdentifier: nil, rowCount: preview.rows.count,
            rows: rows,
            excludedRecordNumbers: preview.rows.filter { $0.status == .excluded }.map(\.sourceRecordNumber),
            unresolvedRecordNumbers: unresolved, keptDuplicateRecordNumbers: kept)
        var withAccount = set
        withAccount.newAccount = newAccount
        return withAccount
    }

    private func reviewed(_ fixture: Fixture) throws -> CSVImportPreview {
        // The invalid row excluded, the duplicate explicitly kept: the state a resolved review reaches.
        let resolved = try preview(fixture, excluded: [3], included: [2])
        #expect(resolved.canCommit)
        return resolved
    }

    @Test("The writer refuses a plan that still carries an unresolved row")
    func refusesUnresolvedRow() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let pending = try preview(fixture, included: [2])
        let plan = try plan(pending, fixture: fixture, kept: [2], unresolved: [3])
        #expect(throws: CSVAtomicImportError.unresolvedRows([3])) {
            try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                            amendmentReason: nil, container: fixture.container)
        }
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
    }

    @Test("The writer refuses a row that repeats a movement the account already has, unless it was kept")
    func refusesUndecidedDuplicate() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [])
        #expect(throws: CSVAtomicImportError.duplicateNotResolved(2)) {
            try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                            amendmentReason: nil, container: fixture.container)
        }
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
    }

    @Test("The writer refuses when the account the plan names is not in the store")
    func refusesMissingAccount() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [2], accountID: UUID())
        #expect(throws: CSVAtomicImportError.accountMissing) {
            try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                            amendmentReason: nil, container: fixture.container)
        }
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
    }

    @Test("The writer adds only the reviewed rows, and the receipt names exactly those entries")
    func writesOnlyTheReviewedRows() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [2])
        let receipt = try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                      amendmentReason: nil, container: fixture.container)
        let observer = ModelContext(fixture.container)
        #expect(receipt.rows.count == 2)
        #expect(receipt.accountName == fixture.account.name)
        #expect(try observer.fetchCount(FetchDescriptor<TransactionRecord>()) == 3)
        #expect(!receipt.transactionIDs.contains(fixture.existing.id))
        #expect(receipt.rows.compactMap(\.description) == ["Pay", "Café"])
        #expect(receipt.excludedRecordNumbers == [3])
    }

    @Test("A failure midway leaves no partial write and no audit row behind")
    func leavesNoPartialWrite() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [2])
        #expect(throws: CSVAtomicImportError.injectedFailure) {
            try CSVAtomicImportWriter.writeFailingFixture(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                          amendmentReason: nil, container: fixture.container, failAfter: 1)
        }
        let observer = ModelContext(fixture.container)
        #expect(try observer.fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
        #expect(try observer.fetchCount(FetchDescriptor<TransactionAmendmentRecord>()) == 0)
    }

    @Test("An import that creates its account leaves no account and no movements when it fails midway")
    func failedImportLeavesNoAccount() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let newAccountID = UUID()
        let draft = CSVPreviewWriteSet.NewAccount(name: "New bank account", kind: .bank, currencyCode: "ZAR")
        let plan = try plan(resolved, fixture: fixture, kept: [2], accountID: newAccountID, newAccount: draft)
        #expect(throws: CSVAtomicImportError.injectedFailure) {
            try CSVAtomicImportWriter.writeFailingFixture(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                          amendmentReason: nil, container: fixture.container, failAfter: 1)
        }
        let observer = ModelContext(fixture.container)
        // The account exists only if the import commits: it is inserted into the import's own context
        // and saved by the same transaction, so a failure leaves neither the account nor the movements
        // the import would have added, and nothing for the person to clean up afterwards.
        let accounts = try observer.fetch(FetchDescriptor<FinancialAccountRecord>())
        #expect(accounts.count == 1)
        #expect(accounts.allSatisfy { $0.id != newAccountID })
        #expect(accounts.first?.name == "Everyday")
        #expect(try observer.fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
        #expect(try observer.fetchCount(FetchDescriptor<ImportBatchRecord>()) == 0)
    }

    @Test("An import that creates its account writes the account, the batch and the entries together")
    func createsAccountWithTheImport() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let newAccountID = UUID()
        let draft = CSVPreviewWriteSet.NewAccount(name: "New bank account", kind: .bank, currencyCode: "ZAR")
        let plan = try plan(resolved, fixture: fixture, kept: [2], accountID: newAccountID, newAccount: draft)
        let receipt = try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                      amendmentReason: nil, container: fixture.container)
        #expect(receipt.accountID == newAccountID)
        #expect(receipt.accountName == "New bank account")
        let observer = ModelContext(fixture.container)
        let created = try #require(try observer.fetch(FetchDescriptor<FinancialAccountRecord>(
            predicate: #Predicate { $0.id == newAccountID })).first)
        #expect(created.name == "New bank account")
        #expect(created.kindRawValue == FinancialAccountKind.bank.rawValue)
        #expect(created.currencyCode == "ZAR")
        let batch = try #require(try observer.fetch(FetchDescriptor<ImportBatchRecord>()).first)
        #expect(batch.accountID == newAccountID)
        let added = try observer.fetch(FetchDescriptor<TransactionRecord>()).filter { $0.importBatchID == batch.id }
        #expect(added.count == plan.rows.count)
        #expect(added.allSatisfy { $0.accountID == newAccountID })
    }

    @Test("The added entries carry the import's identity and export back out unchanged")
    func entriesCarryTheImportIdentity() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [2])
        let receipt = try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                      amendmentReason: nil, container: fixture.container)
        // The identity lives with the receipt: the entries it added are named by it, and reading them
        // back by that identity returns exactly what the import put in.
        let exported = try CSVAtomicImportWriter.exportEntries(of: receipt, container: fixture.container)
        #expect(exported == receipt.rows)
        let data = try CSVTransactionExport.encode(exported)
        let decoded = try CSVTransactionExport.prepareForReimport(CSVRecordParser.parse(data))
        // The export writes a header record and then one record for each entry.
        #expect(decoded.records.count == receipt.transactionIDs.count + 1)
        // Nothing was mutated: the movement that was already there is untouched.
        let observer = ModelContext(fixture.container)
        let untouched = try #require(try TransactionManagement.transaction(id: fixture.existing.id, in: observer))
        #expect(untouched.descriptionText == "Already recorded")
        #expect(untouched.amountCanonical == "50")
    }

    @Test("An import records its batch, and every entry keeps its source row and the values read for it")
    func recordsBatchAndProvenance() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [2])
        let receipt = try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                      amendmentReason: nil, container: fixture.container)
        let observer = ModelContext(fixture.container)
        let batches = try observer.fetch(FetchDescriptor<ImportBatchRecord>())
        #expect(batches.count == 1)
        let batch = try #require(batches.first)
        #expect(batch.id == receipt.batchID)
        #expect(batch.accountID == fixture.account.id)
        #expect(batch.rowCount == plan.rowCount)
        #expect(batch.importedRowCount == plan.rows.count)
        #expect(batch.parserVersion == CSVImportProvenance.parserVersion)
        #expect(batch.adapterIdentifier == nil)
        #expect(batch.fileSHA256.count == 64)
        let added = try observer.fetch(FetchDescriptor<TransactionRecord>()).filter { $0.importBatchID == batch.id }
        #expect(added.count == plan.rows.count)
        #expect(Set(added.compactMap(\.sourceRecordNumber)) == Set(plan.rows.map(\.id)))
        #expect(added.allSatisfy { ($0.sourceValuesJSON ?? "").contains("rawFields") })
        #expect(fixture.existing.importBatchID == nil)
        #expect(fixture.existing.sourceRecordNumber == nil)
    }

    @Test("An import that fails midway records no batch either")
    func failedImportRecordsNoBatch() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let resolved = try reviewed(fixture)
        let plan = try plan(resolved, fixture: fixture, kept: [2])
        #expect(throws: CSVAtomicImportError.injectedFailure) {
            try CSVAtomicImportWriter.writeFailingFixture(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                          amendmentReason: nil, container: fixture.container, failAfter: 1)
        }
        let observer = ModelContext(fixture.container)
        #expect(try observer.fetchCount(FetchDescriptor<ImportBatchRecord>()) == 0)
    }

    @Test("The source values kept for a row carry the corrections made on it, not only the file's cells")
    func sourceValuesCarryCorrections() throws {
        let json = CSVImportProvenance.json(rawFields: ["2026-12-19", "Cafe", "-12.5", "ZAR", ""],
                                            corrections: [.category: "Groceries"])
        #expect(json.contains("rawFields"))
        #expect(json.contains("Groceries"))
        #expect(CSVImportProvenance.json(rawFields: ["a"], corrections: [:]).contains("corrections") == false)
    }
}
