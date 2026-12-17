import Foundation
import SwiftData
import Testing
@testable import Account

/// Closed fixture harness. No app view or production service can call it.
@MainActor
private enum CSVFixtureWriter {
    enum Failure: Error, Equatable {
        case notConfirmed
        case emptyOrRepeatedRecord
        case staleReview(Int)
        case simulatedFailure
        case committedButUnverified
    }

    static func write(_ plan: CSVPreviewWriteSet, confirmedPlanID: UUID?, reason: String?,
                      accountingDay: Int, container: ModelContainer, failAfter: Int? = nil) throws -> [UUID] {
        guard plan.id == confirmedPlanID else { throw Failure.notConfirmed }
        guard !plan.rows.isEmpty, Set(plan.rows.map(\.id)).count == plan.rows.count else {
            throw Failure.emptyOrRepeatedRecord
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let now = Date.now

        let pending = try plan.rows.map { row -> (movement: TransactionRecord, audit: TransactionAmendmentRecord?) in
            let candidate = row.candidate
            var draft = TransactionDraft()
            draft.kind = candidate.kind
            draft.amount = candidate.amount
            draft.date = candidate.date
            draft.descriptionText = candidate.descriptionText
            draft.categoryID = candidate.categoryID
            draft.note = candidate.note ?? ""
            draft.accountID = plan.accountID

            let validated = try TransactionManagement.validate(draft, accountingDay: accountingDay,
                                                                allowsCompletedPeriod: true, in: context)
            let matches = try TransactionManagement.possibleDuplicates(for: draft, in: context)
                .filter { $0.accountID == plan.accountID }
            guard Set(matches.map(\.id)).isSubset(of: Set(row.existingDuplicateIDs)) else {
                throw Failure.staleReview(row.id)
            }
            let isCompleted = try IncomeManagement.isCompleted(validated.period, in: context)
            guard (isCompleted ? validated.period : nil) == row.completedPeriod else {
                throw Failure.staleReview(row.id)
            }
            let movement = TransactionRecord(
                kindRawValue: validated.kind.rawValue,
                amountCanonical: validated.amount.canonicalValue,
                currencyCode: validated.amount.currencyCode,
                dateISO: validated.date.iso8601,
                periodStartISO: validated.period.startDate.iso8601,
                periodEndISO: validated.period.endDate.iso8601,
                accountID: validated.accountID,
                categoryID: validated.categoryID,
                linkedExpectedEventID: validated.linkedExpectedEventID,
                linkedCommitmentID: validated.linkedCommitmentID,
                linkedSavingsGoalID: validated.linkedSavingsGoalID,
                linkedTransactionID: validated.refundedTransactionID,
                descriptionText: validated.descriptionText,
                note: validated.note,
                createdAt: now, updatedAt: now
            )
            let audit: TransactionAmendmentRecord?
            if isCompleted {
                let auditReason = try TransactionAmendmentRules.validatedReason(reason ?? "")
                let json = try TransactionSnapshot.jsonString(TransactionSnapshot(validated: validated, id: movement.id))
                audit = TransactionAmendmentRecord(
                    transactionID: movement.id, periodStartISO: validated.period.startDate.iso8601,
                    periodEndISO: validated.period.endDate.iso8601, kindRawValue: TransactionAmendmentKind.created.rawValue,
                    reason: auditReason, occurredAt: now, beforeJSON: nil, afterJSON: json, changedFieldsJSON: nil
                )
            } else {
                audit = nil
            }
            return (movement, audit)
        }
        do {
            try context.transaction {
                for (index, row) in pending.enumerated() {
                    context.insert(row.movement)
                    if let audit = row.audit { context.insert(audit) }
                    if failAfter == index + 1 { throw Failure.simulatedFailure }
                }
            }
        } catch {
            context.rollback()
            throw error
        }
        let observer = ModelContext(container)
        do {
            for row in pending {
                guard let verified = try TransactionManagement.transaction(id: row.movement.id, in: observer),
                      verified.amount == row.movement.amount, verified.date == row.movement.date,
                      verified.descriptionText == row.movement.descriptionText, verified.accountID == row.movement.accountID,
                      verified.categoryID == row.movement.categoryID, verified.note == row.movement.note else {
                    throw Failure.committedButUnverified
                }
                if let expected = row.audit {
                    let auditID = expected.id
                    let record = try observer.fetch(FetchDescriptor<TransactionAmendmentRecord>(predicate: #Predicate { $0.id == auditID })).first
                    guard record?.afterJSON == expected.afterJSON else { throw Failure.committedButUnverified }
                }
            }
        } catch {
            // A read-back failure must never be interpreted as 'zero committed; retry now'.
            throw Failure.committedButUnverified
        }
        return pending.map { $0.movement.id }
    }
}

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
            let category = FinancialCategoryRecord(name: "Groceries", kindRawValue: FinancialCategoryKind.expense.rawValue)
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
        let parsed = try await CSVPreviewSource.read(source)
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
                                   existingDuplicateIDs: row.duplicateIDs, completedPeriod: nil)
        }
        return CSVPreviewWriteSet(accountID: fixture.account.id, accountName: fixture.account.name,
                                  rows: rows, excludedRecordNumbers: [3])
    }

    @Test("File-backed CSV fixture round-trips pick, map, preview, resolve, confirm, import and export domain steps")
    func completeFixtureJourney() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let plan = try await review(fixture)
        #expect(throws: CSVFixtureWriter.Failure.notConfirmed) {
            try CSVFixtureWriter.write(plan, confirmedPlanID: nil, reason: nil, accountingDay: 1, container: fixture.container)
        }
        let ids = try CSVFixtureWriter.write(plan, confirmedPlanID: plan.id, reason: nil, accountingDay: 1,
                                            container: fixture.container)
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
        let data = try CSVTransactionExport.encode(exportedRows)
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
        #expect(throws: CSVFixtureWriter.Failure.simulatedFailure) {
            try CSVFixtureWriter.write(plan, confirmedPlanID: plan.id, reason: nil, accountingDay: 1,
                                       container: fixture.container, failAfter: 1)
        }
        let observer = ModelContext(fixture.container)
        #expect(try observer.fetchCount(FetchDescriptor<TransactionRecord>()) == 1)
        #expect(try observer.fetch(FetchDescriptor<FinancialCategoryRecord>()).first?.name == "Groceries")
        #expect(fixture.category.name == "Separate pending edit")
        #expect(fixture.context.hasChanges)
    }
}
