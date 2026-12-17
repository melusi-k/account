import Foundation
import Testing
@testable import Account

struct CSVTransactionExportTests {
    @Test("The v1 export round-trips exact amounts, dates, Unicode, quoted cells and notes")
    func roundTripsOrdinaryMovements() throws {
        let expense = CSVTransactionExportRow(
            date: try CivilDate(iso8601: "2026-12-17"), kind: .expense,
            amount: try DecimalAmount(value: "1234.05", currencyCode: "ZAR"), description: "Café, \"two\"",
            category: "Groceries", note: "First line\nSecond line", account: "Everyday"
        )
        let income = CSVTransactionExportRow(
            date: try CivilDate(iso8601: "2026-12-18"), kind: .income,
            amount: try DecimalAmount(value: "25", currencyCode: "ZAR"), description: "Pay",
            category: nil, note: nil, account: "Everyday"
        )
        let encoded = try CSVTransactionExport.encode([expense, income])
        let encodedText = try #require(String(data: encoded, encoding: .utf8))
        #expect(encodedText.hasSuffix("\r\n"))
        let decoded = try CSVTransactionExport.prepareForReimport(CSVRecordParser.parse(encoded))
        #expect(decoded.mapping.hasHeaderRow)
        #expect(decoded.mapping.amountConvention == .unsignedAmountWithKind)
        #expect(decoded.mapping.column(for: .kind) == 2)
        #expect(decoded.records[1].fields[8] == "Everyday")
        #expect(decoded.records[2].fields[6] == "")
        #expect(decoded.records[2].fields[7] == "")

        let category = UUID()
        let preview = try CSVImportPreviewBuilder.build(
            records: decoded.records, mapping: decoded.mapping, expectedCurrencyCode: "ZAR",
            resolveCategoryID: { $0 == "Groceries" ? category : nil }
        )
        #expect(preview.rows.map(\.status) == [.valid, .valid])
        let result = try #require(preview.rows[0].candidate)
        #expect(result.kind == expense.kind)
        #expect(result.date == expense.date)
        #expect(result.amount == expense.amount)
        #expect(result.descriptionText == expense.description)
        #expect(result.categoryID == category)
        #expect(result.note == expense.note)
        #expect(preview.rows[1].candidate?.kind == .income)
        #expect(preview.rows[1].candidate?.note == nil)
    }

    @Test("Potential spreadsheet formulas are treated as text and exactly reversed only on v1 re-import")
    func protectsTextWithoutLosingIt() throws {
        let row = CSVTransactionExportRow(
            date: try CivilDate(iso8601: "2026-12-17"), kind: .income,
            amount: try DecimalAmount(value: "1", currencyCode: "ZAR"), description: "=1+1",
            category: nil, note: "'Starts with a quote", account: "Everyday"
        )
        let encoded = try CSVTransactionExport.encode([row])
        let parsed = try CSVRecordParser.parse(encoded)
        #expect(parsed[1].fields[5] == "'=1+1")
        #expect(parsed[1].fields[7] == "''Starts with a quote")
        let exact = try CSVTransactionExport.prepareForReimport(parsed)
        #expect(exact.records[1].fields[5] == row.description)
        #expect(exact.records[1].fields[7] == row.note)
    }

    @Test("An unsupported linked movement is reported instead of silently omitted from an export")
    func refusesUnsupportedMovement() throws {
        let row = CSVTransactionExportRow(
            date: try CivilDate(iso8601: "2026-12-17"), kind: .transfer,
            amount: try DecimalAmount(value: "1", currencyCode: "ZAR"), description: "Transfer",
            category: nil, note: nil, account: "Everyday"
        )
        #expect(throws: CSVTransactionExportError.unsupportedMovement(recordNumber: 1)) {
            try CSVTransactionExport.encode([row])
        }
    }
}
