import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct CSVImportJourneyTests {
    private struct Fixture {
        let directory: URL
        let container: ModelContainer
        let context: ModelContext
        let account: FinancialAccountRecord
        let category: FinancialCategoryRecord
        let existing: TransactionRecord
    }

    private func fixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let schema = Schema(versionedSchema: AccountCurrentSchema.self)
            let config = ModelConfiguration("CSVFixture", schema: schema,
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
            return Fixture(directory: directory, container: container, context: context, account: account,
                           category: category, existing: existing)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private func review(_ fixture: Fixture) async throws -> CSVPreviewWriteSet {
        let source = fixture.directory.appendingPathComponent("statement.csv")
        let fixtureCSV = Data("date,description,amount,currency,category,note\n2026-12-17,Pay,50,ZAR,,\n2026-12-18,Invalid row,broken,ZAR,,\n2026-12-19,Café,-12.5,ZAR,Groceries,A note\n".utf8)
        try fixtureCSV.write(to: source)
        let read = try await CSVPreviewSource.read(source)
        let parsed = read.records
        let header = try #require(parsed.first)
        let mapping = CSVColumnMapping.suggested(headers: header.fields)
        let categoryID = fixture.category.id
        let existingID = fixture.existing.id
        let existingKey = try #require(CSVPreviewDuplicateKey.indexedRecord(fixture.existing)).key
        let pending = try CSVImportPreviewBuilder.build(
            records: parsed, mapping: mapping, expectedCurrencyCode: "ZAR",
            resolveCategoryID: { $0 == "Groceries" ? categoryID : nil },
            existingDuplicateIDs: { CSVPreviewDuplicateKey($0) == existingKey ? [existingID] : [] }
        )
        #expect(pending.rows.map(\.status) == [.possibleDuplicate, .invalid, .valid])
        #expect(!pending.canCommit)
        let resolved = try CSVImportPreviewBuilder.build(
            records: parsed, mapping: mapping, expectedCurrencyCode: "ZAR", excludedRecordNumbers: [3],
            includedDuplicateRecordNumbers: [2], resolveCategoryID: { $0 == "Groceries" ? categoryID : nil },
            existingDuplicateIDs: { CSVPreviewDuplicateKey($0) == existingKey ? [existingID] : [] }
        )
        #expect(resolved.canCommit)
        #expect(try Data(contentsOf: source) == fixtureCSV)
        #expect(try fixture.context.fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
        let rows = try resolved.writeSet.map { row in
            CSVPreviewWriteSet.Row(id: row.sourceRecordNumber, candidate: try #require(row.candidate),
                                   existingDuplicateIDs: row.duplicateIDs, completedPeriod: nil,
                                   sourceValuesJSON: CSVImportProvenance.json(rawFields: row.rawFields, corrections: [:]))
        }
        return CSVPreviewWriteSet(accountID: fixture.account.id, accountName: fixture.account.name,
                                  rows: rows,
                                  source: CSVImportSourceIdentity(sha256: String(repeating: "0", count: 64),
                                                                  byteCount: fixtureCSV.count),
                                  parserVersion: CSVImportProvenance.parserVersion, adapterIdentifier: nil,
                                  rowCount: 4, excludedRecordNumbers: [3],
                                  unresolvedRecordNumbers: [], keptDuplicateRecordNumbers: [2])
    }

    @Test("File-backed CSV fixture round-trips pick, map, preview, resolve, confirm, import and export domain steps")
    func completeFixtureJourney() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let plan = try await review(fixture)
        #expect(throws: CSVAtomicImportError.notConfirmed) {
            try CSVAtomicImportWriter.write(plan, confirmedPlanID: nil, accountingDay: 1,
                                            amendmentReason: nil, container: fixture.container)
        }
        let receipt = try CSVAtomicImportWriter.write(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                      amendmentReason: nil, container: fixture.container)
        let ids = receipt.transactionIDs
        #expect(ids.count == 2)
        #expect(!ids.contains(fixture.existing.id))
        let observer = ModelContext(fixture.container)
        let exportedRows = try ids.map { id in
            let row = try #require(try TransactionManagement.transaction(id: id, in: observer))
            let date = try #require(row.date)
            let kind = try #require(row.kind)
            let amount = try #require(row.amount)
            return CSVTransactionExportRow(date: date, kind: kind, amount: amount, description: row.descriptionText,
                category: row.categoryID == fixture.category.id ? fixture.category.name : nil,
                note: row.note, account: fixture.account.name)
        }
        #expect(receipt.rows == exportedRows)
        let data = try CSVTransactionExport.encode(receipt.rows)
        let decoded = try CSVTransactionExport.prepareForReimport(CSVRecordParser.parse(data))
        let normal = try CSVImportPreviewBuilder.build(records: decoded.records, mapping: decoded.mapping,
            expectedCurrencyCode: "ZAR", resolveCategoryID: { $0 == "Groceries" ? fixture.category.id : nil })
        #expect(normal.rows.compactMap { $0.candidate?.descriptionText } == ["Pay", "Café"])
        #expect(normal.rows.compactMap { $0.candidate?.amount.canonicalValue } == ["50", "12.5"])
        #expect(normal.rows[1].candidate?.note == "A note")
        #expect(try observer.fetchCount(FetchDescriptor<TransactionRecord>()) == 3)
    }

    @Test("A file-backed mid-batch failure rolls back all imported rows and preserves a separate pending edit")
    func failedBatchLeavesNoPartialRowsOrLostEdit() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let plan = try await review(fixture)
        fixture.category.name = "Separate pending edit"
        #expect(fixture.context.hasChanges)
        #expect(throws: CSVAtomicImportError.injectedFailure) {
            try CSVAtomicImportWriter.writeFailingFixture(plan, confirmedPlanID: plan.id, accountingDay: 1,
                                                          amendmentReason: nil, container: fixture.container, failAfter: 1)
        }
        let observer = ModelContext(fixture.container)
        #expect(try observer.fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
        #expect(try observer.fetch(FetchDescriptor<FinancialCategoryRecord>()).first?.name == "Groceries")
        #expect(fixture.category.name == "Separate pending edit")
        #expect(fixture.context.hasChanges)
    }
}
