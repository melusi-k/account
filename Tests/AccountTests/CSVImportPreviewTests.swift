import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): preview tests over synthetic CSV text. They prove each row state is produced with a
/// stable source locator and that nothing is written: the preview holds candidates only.
struct CSVImportPreviewTests {
    private func records(_ text: String) throws -> [CSVParsedRecord] {
        try CSVRecordParser.parse(Data(text.utf8))
    }

    private func mapping(
        amount: CSVAmountConvention = .signedAmount,
        defaultKind: TransactionKind? = nil
    ) -> CSVColumnMapping {
        var mapping = CSVColumnMapping()
        mapping.hasHeaderRow = true
        mapping.dateFormat = .isoYearMonthDay
        mapping.decimalConvention = .dotDecimalPoint
        mapping.amountConvention = amount
        mapping.defaultKind = defaultKind
        mapping.defaultCurrencyCode = "ZAR"
        switch amount {
        case .signedAmount, .unsignedAmountWithKind:
            mapping.columnByField = [.date: 0, .description: 1, .amount: 2, .category: 3]
        case .debitAndCredit:
            mapping.columnByField = [.date: 0, .description: 1, .debit: 2, .credit: 3, .category: 4]
        }
        return mapping
    }

    @Test("A signed row becomes an expense or an income with its category resolved")
    func normalisesSignedRows() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,-12.50,Groceries
        2026-12-02,Salary,1500.00,
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            resolveCategoryID: { label in label == "Groceries" ? UUID() : nil }
        )

        #expect(preview.rows.count == 2)
        #expect(preview.rows[0].sourceRecordNumber == 2)
        #expect(preview.rows[0].status == .valid)
        #expect(preview.rows[0].candidate?.kind == .expense)
        #expect(preview.rows[0].candidate?.amount.canonicalValue == "12.5")
        #expect(preview.rows[0].candidate?.date.iso8601 == "2026-12-01")
        #expect(preview.rows[1].status == .valid)
        #expect(preview.rows[1].candidate?.kind == .income)
        #expect(preview.count(of: .valid) == 2)
        #expect(preview.canCommit)
    }

    @Test("An expense with no resolved category stays in review and blocks confirmation")
    func keepsUnresolvedCategoryInReview() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,-12.50,Groceries
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping()
        )

        #expect(preview.rows[0].status == .needsReview)
        #expect(preview.rows[0].candidate == nil)
        #expect(preview.rows[0].issues.contains(.unresolvedCategory(label: "Groceries")))
        #expect(preview.writeSet.isEmpty)
        #expect(preview.unresolvedRows.count == 1)
        #expect(!preview.canCommit)
    }

    @Test("An excluded row stays visible and leaves the write set")
    func keepsExcludedRowsVisible() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,-12.50,Groceries
        2026-12-02,Salary,1500.00,
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            excludedRecordNumbers: [2],
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows[0].status == .excluded)
        #expect(preview.rows[0].sourceRecordNumber == 2)
        #expect(preview.writeSet.map(\.sourceRecordNumber) == [3])
        #expect(preview.count(of: .excluded) == 1)
        #expect(preview.canCommit)
    }

    @Test("A duplicate is a review candidate that only an explicit include writes")
    func treatsDuplicatesAsReviewCandidates() throws {
        let source = """
        date,description,amount,category
        2026-12-02,Salary,1500.00,
        """
        let existing = UUID()
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            existingDuplicateIDs: { _ in [existing] }
        )

        #expect(preview.rows[0].status == .possibleDuplicate)
        #expect(preview.rows[0].duplicateIDs == [existing])
        #expect(preview.writeSet.isEmpty)
        #expect(!preview.canCommit)

        let included = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            includedDuplicateRecordNumbers: [2],
            existingDuplicateIDs: { _ in [existing] }
        )

        #expect(included.rows[0].status == .possibleDuplicate)
        #expect(included.writeSet.map(\.sourceRecordNumber) == [2])
        #expect(included.canCommit)
    }

    @Test("A row from a file already imported is a duplicate even when no movement matches its values")
    func recognisesAReimportBySourceIdentity() throws {
        let source = """
        date,description,amount,category
        2026-12-02,Salary,1500.00,
        """
        let existing = UUID()
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            existingSourceIdentityIDs: { recordNumber in recordNumber == 2 ? [existing] : [] }
        )

        #expect(preview.rows[0].status == .possibleDuplicate)
        #expect(preview.rows[0].sourceIdentityIDs == [existing])
        #expect(preview.rows[0].duplicateIDs == [existing])
        #expect(preview.writeSet.isEmpty)
        #expect(!preview.canCommit)
    }

    @Test("A row the file has not been imported for stays valid")
    func keepsANewSourceRowValid() throws {
        let source = """
        date,description,amount,category
        2026-12-02,Salary,1500.00,
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            existingSourceIdentityIDs: { _ in [] }
        )

        #expect(preview.rows[0].status == .valid)
        #expect(preview.rows[0].sourceIdentityIDs.isEmpty)
        #expect(preview.rows[0].duplicateIDs.isEmpty)
        #expect(preview.canCommit)
    }

    @Test("A value match and a source match on the same movement are reported once")
    func mergesValueAndSourceMatches() throws {
        let source = """
        date,description,amount,category
        2026-12-02,Salary,1500.00,
        """
        let existing = UUID()
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            existingDuplicateIDs: { _ in [existing] },
            existingSourceIdentityIDs: { _ in [existing] }
        )

        #expect(preview.rows[0].duplicateIDs == [existing])
        #expect(preview.rows[0].sourceIdentityIDs == [existing])
        #expect(preview.rows[0].status == .possibleDuplicate)
    }

    @Test("A movement's source identity is its batch's file hash and its record number")
    @MainActor
    func indexesAMovementSourceIdentity() {
        let batchID = UUID()
        let imported = TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "12.5",
            currencyCode: "ZAR",
            dateISO: "2026-12-01",
            periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31",
            importBatchID: batchID,
            sourceRecordNumber: 2
        )

        let indexed = CSVPreviewSourceKey.indexedRecord(imported, batchHashes: [batchID: "abc123"])
        #expect(indexed?.key == CSVPreviewSourceKey(fileSHA256: "abc123", sourceRecordNumber: 2))
        #expect(indexed?.id == imported.id)
        #expect(CSVPreviewSourceKey.indexedRecord(imported, batchHashes: [:])?.key == nil)

        let byHand = TransactionRecord(
            kindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "12.5",
            currencyCode: "ZAR",
            dateISO: "2026-12-01",
            periodStartISO: "2026-12-01",
            periodEndISO: "2026-12-31"
        )
        #expect(CSVPreviewSourceKey.indexedRecord(byHand, batchHashes: [batchID: "abc123"])?.key == nil)
    }

    @Test("Debit and credit columns decide direction and refuse two filled amounts")
    func normalisesPairedAmountColumns() throws {
        let source = """
        date,description,debit,credit,category
        2026-12-01,Coffee beans,12.50,,Groceries
        2026-12-02,Salary,,1500.00,
        2026-12-03,Bad row,12.50,1500.00,Groceries
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(amount: .debitAndCredit),
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows[0].candidate?.kind == .expense)
        #expect(preview.rows[1].candidate?.kind == .income)
        #expect(preview.rows[2].status == .invalid)
        #expect(preview.rows[2].issues.contains(.amountColumnsConflict))
        #expect(preview.count(of: .valid) == 2)
        #expect(preview.count(of: .invalid) == 1)
    }

    @Test("An unsigned amount accepts a mapped kind and still refuses a missing or unknown kind")
    func checksKindAfterReadingTheMappedCell() throws {
        let source = """
        date,description,amount,category,kind
        2026-12-01,Salary,100,,income
        2026-12-02,Coffee beans,12.5,Groceries,expense
        2026-12-03,Unknown movement,25,,
        2026-12-04,Unrecognised movement,10,,unknown
        """
        var unsigned = mapping(amount: .unsignedAmountWithKind)
        unsigned.columnByField[.kind] = 4
        let preview = try CSVImportPreviewBuilder.build(records: try records(source), mapping: unsigned,
            resolveCategoryID: { $0 == "Groceries" ? UUID() : nil })
        #expect(preview.rows.map(\.status) == [.valid, .valid, .invalid, .needsReview])
        #expect(preview.rows.map { $0.candidate?.kind } == [.income, .expense, nil, nil])
        #expect(preview.rows[2].issues == [.kindRequired])
        #expect(preview.rows[3].issues == [.unsupportedKind(value: "unknown")])
        #expect(!preview.canCommit)
    }

    @Test("A transfer row is refused rather than coerced into another kind")
    func refusesTransferRows() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Move to savings,500.00,
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(amount: .unsignedAmountWithKind, defaultKind: .transfer)
        )

        #expect(preview.rows[0].status == .invalid)
        #expect(preview.rows[0].issues.contains(.transferRowNotSupported))
        #expect(preview.writeSet.isEmpty)
    }

    @Test("A declared kind that disagrees with the amount sign is refused")
    func refusesSignThatDisagreesWithDeclaredKind() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,12.50,Groceries
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(defaultKind: .expense),
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows[0].status == .invalid)
        #expect(preview.rows[0].issues.contains(.amountSignConflictsWithKind(kind: .expense)))
    }

    @Test("An unreadable date makes the row invalid and keeps its source locator and cells")
    func keepsLocatorForUnreadableRows() throws {
        let source = """
        date,description,amount,category
        01/12/2026,Coffee beans,-12.50,Groceries
        """
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: mapping(),
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows.count == 1)
        #expect(preview.rows[0].sourceRecordNumber == 2)
        #expect(preview.rows[0].rawFields == ["01/12/2026", "Coffee beans", "-12.50", "Groceries"])
        #expect(preview.rows[0].status == .invalid)
        #expect(preview.rows[0].issues.contains(.unparseableDate(value: "01/12/2026", format: .isoYearMonthDay)))
    }

    @Test("A headerless file keeps the first record as a row")
    func keepsFirstRecordWhenHeaderless() throws {
        let source = """
        2026-12-02,Salary,1500.00,
        """
        var headerless = mapping()
        headerless.hasHeaderRow = false
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: headerless
        )

        #expect(preview.rows.count == 1)
        #expect(preview.rows[0].sourceRecordNumber == 1)
        #expect(preview.rows[0].status == .valid)
    }

    @Test("A kind cell that reverses the amount sign is refused, not imported")
    func refusesKindCellThatReversesTheSign() throws {
        let source = """
        date,description,amount,category,type
        2026-12-01,Coffee beans,-12.50,Groceries,income
        """
        var signedWithKind = mapping()
        signedWithKind.columnByField[.kind] = 4
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: signedWithKind,
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows[0].status == .invalid)
        #expect(preview.rows[0].issues.contains(.amountSignConflictsWithKind(kind: .income)))
        #expect(preview.writeSet.isEmpty)
        #expect(!preview.canCommit)
    }

    @Test("A kind cell that contradicts a debit fill is refused")
    func refusesKindCellThatContradictsADebitFill() throws {
        let source = """
        date,description,debit,credit,category,type
        2026-12-01,Coffee beans,12.50,,Groceries,income
        """
        var pairedWithKind = mapping(amount: .debitAndCredit)
        pairedWithKind.columnByField[.kind] = 5
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: pairedWithKind,
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows[0].status == .invalid)
        #expect(preview.rows[0].issues.contains(.amountSignConflictsWithKind(kind: .income)))
        #expect(preview.writeSet.isEmpty)
    }

    @Test("Debit and credit words in a type column agree with the filled column")
    func readsDebitAndCreditWordsInTypeColumn() throws {
        let source = """
        date,description,debit,credit,category,type
        2026-12-01,Coffee beans,12.50,,Groceries,debit
        2026-12-02,Salary,,1500.00,,credit
        """
        var pairedWithKind = mapping(amount: .debitAndCredit)
        pairedWithKind.columnByField[.kind] = 5
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: pairedWithKind,
            resolveCategoryID: { _ in UUID() }
        )

        #expect(preview.rows[0].status == .valid)
        #expect(preview.rows[0].candidate?.kind == .expense)
        #expect(preview.rows[1].status == .valid)
        #expect(preview.rows[1].candidate?.kind == .income)
        #expect(preview.canCommit)
    }

    @Test("An unrecognised kind cell leaves the row in review rather than invalidating the file")
    func keepsUnrecognisedKindInReview() throws {
        let source = """
        date,description,amount,category,type
        2026-12-02,Salary,1500.00,,pos purchase
        """
        var signedWithKind = mapping()
        signedWithKind.columnByField[.kind] = 4
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: signedWithKind
        )

        #expect(preview.rows[0].status == .needsReview)
        #expect(preview.rows[0].issues.contains(.unsupportedKind(value: "pos purchase")))
        #expect(preview.rows[0].candidate == nil)
        #expect(!preview.canCommit)
    }

    @Test("A file with only a header has no rows and nothing to commit")
    func emptyAfterHeaderHasNothingToCommit() throws {
        let preview = try CSVImportPreviewBuilder.build(
            records: try records("date,description,amount,category\n"),
            mapping: mapping()
        )

        #expect(preview.rows.isEmpty)
        #expect(preview.writeSet.isEmpty)
        #expect(!preview.canCommit)
    }

    @Test("A refund stays in review until a format can link its original expense")
    func refusesUnlinkedRefund() throws {
        let source = """
        date,description,amount,category,type
        2026-12-17,Returned item,25,Groceries,refund
        """
        var mapped = mapping()
        mapped.columnByField[.kind] = 4
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source), mapping: mapped, resolveCategoryID: { _ in UUID() }
        )
        #expect(preview.rows.first?.status == .needsReview)
        #expect(preview.rows.first?.issues.contains(.refundNeedsLinkedExpense) == true)
        #expect(preview.writeSet.isEmpty)
    }

    @Test("A statement preamble is skipped only when the mapping says how many records it is")
    func skipsDeclaredPreambleRecords() throws {
        let source = """
        Statement Enquiry:
        Account Number :,0000000000
        Account Description :,Everyday
        Statement Number:,1
        01Mar2026,Coffee beans,-12.50,1200.00
        16Dec2026,Salary,1500.00,2700.00
        """
        var statement = CSVColumnMapping()
        statement.hasHeaderRow = false
        statement.dateFormat = .dayMonthNameYear
        statement.amountConvention = .signedAmount
        statement.decimalConvention = .dotDecimalPoint
        statement.defaultCurrencyCode = "ZAR"
        statement.defaultCategoryLabel = "Uncategorised"
        statement.columnByField = [.date: 0, .description: 1, .amount: 2]

        let withoutSkip = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: statement,
            resolveCategoryID: { label in label == "Uncategorised" ? UUID() : nil }
        )
        #expect(withoutSkip.rows.count == 6)
        #expect(withoutSkip.count(of: .invalid) == 4)
        #expect(!withoutSkip.canCommit)

        var skipped = statement
        skipped.skipLeadingRecords = 4
        let withSkip = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: skipped,
            resolveCategoryID: { label in label == "Uncategorised" ? UUID() : nil }
        )
        #expect(withSkip.rows.map(\.sourceRecordNumber) == [5, 6])
        #expect(withSkip.count(of: .valid) == 2)
        #expect(withSkip.rows[0].candidate?.date.iso8601 == "2026-03-01")
        #expect(withSkip.rows[0].candidate?.kind == .expense)
        #expect(withSkip.rows[0].candidate?.amount.canonicalValue == "12.5")
        #expect(withSkip.rows[0].candidate?.categoryLabel == "Uncategorised")
        #expect(withSkip.rows[1].candidate?.kind == .income)
        #expect(withSkip.canCommit)
    }

    @Test("Skipping is applied before the header record, so the table's own header is the one read")
    func readsHeaderAfterTheSkippedPreamble() throws {
        let source = """
        Statement Enquiry:
        Statement Number:,1
        date,description,amount
        2026-12-01,Coffee beans,-12.50
        """
        var statement = CSVColumnMapping()
        statement.hasHeaderRow = true
        statement.skipLeadingRecords = 2
        statement.defaultCurrencyCode = "ZAR"
        statement.defaultCategoryLabel = "Uncategorised"
        statement.columnByField = [.date: 0, .description: 1, .amount: 2]
        let preview = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: statement,
            resolveCategoryID: { label in label == "Uncategorised" ? UUID() : nil }
        )
        #expect(preview.rows.count == 1)
        #expect(preview.rows[0].sourceRecordNumber == 4)
        #expect(preview.rows[0].status == .valid)
        #expect(preview.canCommit)
    }

    @Test("A statement with no category column imports once a default category is chosen")
    func defaultCategorySettlesRowsWithNoCategoryCell() throws {
        let source = """
        date,description,amount
        2026-12-01,Coffee beans,-12.50
        2026-12-02,Salary,1500.00
        """
        var statement = CSVColumnMapping()
        statement.hasHeaderRow = true
        statement.defaultCurrencyCode = "ZAR"
        statement.columnByField = [.date: 0, .description: 1, .amount: 2]

        let withoutDefault = try CSVImportPreviewBuilder.build(records: try records(source), mapping: statement)
        #expect(withoutDefault.count(of: .needsReview) == 1)
        #expect(withoutDefault.count(of: .valid) == 1)
        #expect(!withoutDefault.canCommit)

        statement.defaultCategoryLabel = "Uncategorised"
        let withDefault = try CSVImportPreviewBuilder.build(
            records: try records(source),
            mapping: statement,
            resolveCategoryID: { label in label == "Uncategorised" ? UUID() : nil }
        )
        #expect(withDefault.count(of: .valid) == 2)
        #expect(withDefault.rows[0].candidate?.categoryLabel == "Uncategorised")
        #expect(withDefault.canCommit)
    }
}
