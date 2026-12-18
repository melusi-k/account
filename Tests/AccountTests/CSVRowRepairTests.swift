import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): the in-place repair of a flagged row. These prove that a repair settles the row the
/// person is looking at, that a bulk category covers only the rows the file left without one, and that
/// repairing rows changes the write set only: nothing is written until the write set is confirmed.
struct CSVRowRepairTests {
    private let groceriesID = UUID()

    private func records(_ text: String) throws -> [CSVParsedRecord] {
        try CSVRecordParser.parse(Data(text.utf8))
    }

    private func mapping() -> CSVColumnMapping {
        var mapping = CSVColumnMapping()
        mapping.hasHeaderRow = true
        mapping.dateFormat = .isoYearMonthDay
        mapping.decimalConvention = .dotDecimalPoint
        mapping.amountConvention = .signedAmount
        mapping.defaultCurrencyCode = "ZAR"
        mapping.columnByField = [.date: 0, .description: 1, .amount: 2, .category: 3]
        return mapping
    }

    private func preview(
        _ text: String,
        overrides: [Int: [CSVImportField: String]] = [:],
        excluded: Set<Int> = []
    ) throws -> CSVImportPreview {
        try CSVImportPreviewBuilder.build(
            records: try records(text),
            mapping: mapping(),
            overrides: overrides,
            excludedRecordNumbers: excluded,
            resolveCategoryID: { label in label == "Groceries" || label == "Transport" ? self.groceriesID : nil }
        )
    }

    @Test("A category set on one row marks that row ready and leaves every other row alone")
    func inlineCategoryFixTouchesOneRow() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,-12.50,
        2026-12-02,Bus fare,-8.00,
        """
        let before = try preview(source)
        #expect(before.rows.count == 2)
        #expect(before.rows.allSatisfy { $0.status == .needsReview })
        #expect(CSVRowRepair.forRow(before.rows[0]) == .category(kind: .expense))
        #expect(before.canCommit == false)

        let after = try preview(source, overrides: [before.rows[0].sourceRecordNumber: [.category: "Groceries"]])

        #expect(after.rows[0].status == .valid)
        #expect(after.rows[0].candidate?.categoryID == groceriesID)
        // The other row is untouched: still in review, still no candidate, still no category.
        #expect(after.rows[1].status == .needsReview)
        #expect(after.rows[1].candidate == nil)
        #expect(after.rows[1].issues.contains(.missingCategory(kind: .expense)))
        #expect(after.canCommit == false)
    }

    @Test("A bulk category covers only the rows the file left without one")
    func bulkCategoryCoversOnlyRowsWithoutOne() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,-12.50,
        2026-12-02,Bus fare,-8.00,Transport
        2026-12-03,Salary,1500.00,
        2026-12-04,Tea,-3.00,
        """
        let before = try preview(source)
        let missing = CSVRowRepairs.rowsMissingCategory(in: before)

        // The two expense rows with an empty category cell, and nothing else: the row the file gave a
        // category to, and the income row that needs none, are both left out.
        #expect(missing.map(\.sourceRecordNumber) == [2, 5])
        #expect(before.rows.first(where: { $0.sourceRecordNumber == 3 })?.status == .valid)
        #expect(before.rows.first(where: { $0.sourceRecordNumber == 4 })?.status == .valid)

        let updated = CSVRowRepairs.applying(categoryLabel: "Groceries", to: missing, overrides: [:])
        #expect(Set(updated.keys) == [2, 5])
        #expect(updated[3] == nil)
        #expect(updated[4] == nil)

        let after = try preview(source, overrides: updated)
        #expect(after.rows.first(where: { $0.sourceRecordNumber == 2 })?.status == .valid)
        #expect(after.rows.first(where: { $0.sourceRecordNumber == 5 })?.status == .valid)
        // The row that already had its own category keeps it.
        #expect(after.rows.first(where: { $0.sourceRecordNumber == 3 })?.candidate?.categoryLabel == "Transport")
        #expect(after.canCommit)

        // A row is still individually correctable after the bulk apply.
        let corrected = try preview(source, overrides: CSVRowRepairs.applying(categoryLabel: "Transport", to: [missing[0]], overrides: updated))
        #expect(corrected.rows.first(where: { $0.sourceRecordNumber == 2 })?.candidate?.categoryLabel == "Transport")
        #expect(corrected.rows.first(where: { $0.sourceRecordNumber == 5 })?.candidate?.categoryLabel == "Groceries")
    }

    @Test("An amount typed for a row clears its format fault and leaves the other rows alone")
    func correctedAmountClearsFormatFault() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,12.5.0,Groceries
        2026-12-02,Tea,-3.00,Groceries
        """
        let before = try preview(source)
        #expect(before.rows[0].status == .invalid)
        #expect(before.rows[0].issues.contains(.unparseableAmount(value: "12.5.0", convention: .dotDecimalPoint)))
        #expect(CSVRowRepair.forRow(before.rows[0]) == .amount)
        #expect(CSVRowRepair.forRow(before.rows[1]) == .fullSheet)

        let after = try preview(source, overrides: [before.rows[0].sourceRecordNumber: [.amount: "-12.50"]])

        #expect(after.rows[0].status == .valid)
        #expect(after.rows[0].candidate?.amount.canonicalValue == "12.5")
        #expect(after.rows[0].issues.isEmpty)
        #expect(after.rows[1].candidate?.amount.canonicalValue == "3")
        #expect(after.canCommit)
    }

    @Test("Repairing rows changes the write set only; nothing is written until it is confirmed")
    func repairsChangeTheWriteSetOnly() throws {
        let source = """
        date,description,amount,category
        2026-12-01,Coffee beans,-12.50,
        2026-12-02,Tea,-3.00,
        """
        let before = try preview(source)
        #expect(before.writeSet.isEmpty)
        #expect(before.canCommit == false)

        // One row repaired: it joins the write set, and the preview still refuses to commit because the
        // second row is unresolved. The builder holds candidates only; there is no store to write to.
        let partly = try preview(source, overrides: [2: [.category: "Groceries"]])
        #expect(partly.writeSet.map(\.sourceRecordNumber) == [2])
        #expect(partly.unresolvedRows.map(\.sourceRecordNumber) == [3])
        #expect(partly.canCommit == false)

        let all = try preview(source, overrides: [2: [.category: "Groceries"], 3: [.category: "Groceries"]])
        #expect(all.writeSet.map(\.sourceRecordNumber) == [2, 3])
        #expect(all.canCommit)
        #expect(all.writeSet.allSatisfy { $0.candidate != nil })
    }
}
