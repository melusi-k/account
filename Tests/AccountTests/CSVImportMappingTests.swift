import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): mapping and value-convention tests. Every fixture is synthetic text written here;
/// no real statement data is used.
struct CSVImportMappingTests {
    @Test("Header suggestions map known headers and choose the amount convention")
    func suggestsMappingFromHeaders() {
        let mapping = CSVColumnMapping.suggested(
            headers: ["Date", "Description", "Amount", "Currency", "Reference"]
        )

        #expect(mapping.hasHeaderRow)
        #expect(mapping.columnByField[.date] == 0)
        #expect(mapping.columnByField[.description] == 1)
        #expect(mapping.columnByField[.amount] == 2)
        #expect(mapping.columnByField[.currency] == 3)
        #expect(mapping.columnByField[.note] == nil)
        #expect(mapping.amountConvention == .signedAmount)
    }

    @Test("Debit and credit headers select the paired-column convention")
    func suggestsDebitAndCreditConvention() {
        let mapping = CSVColumnMapping.suggested(
            headers: ["Posting Date", "Details", "Debit", "Credit"]
        )

        #expect(mapping.columnByField[.date] == 0)
        #expect(mapping.columnByField[.description] == 1)
        #expect(mapping.columnByField[.debit] == 2)
        #expect(mapping.columnByField[.credit] == 3)
        #expect(mapping.amountConvention == .debitAndCredit)
    }

    @Test("An unknown header stays unmapped instead of being guessed")
    func leavesUnknownHeadersUnmapped() {
        let mapping = CSVColumnMapping.suggested(headers: ["Date", "Details", "Balance after"])

        #expect(mapping.columnByField[.date] == 0)
        #expect(mapping.columnByField[.description] == 1)
        #expect(mapping.columnByField[.amount] == nil)
        #expect(mapping.columnByField.count == 2)
    }

    @Test("A mapping missing a required field is refused")
    func refusesIncompleteMapping() {
        var mapping = CSVColumnMapping()
        mapping.columnByField = [.date: 0, .description: 1]

        #expect(throws: CSVColumnMappingError.missingRequiredField(.amount)) {
            try mapping.validate(columnCount: 3)
        }
    }

    @Test("A mapping that points outside the record is refused")
    func refusesOutOfRangeColumn() {
        var mapping = CSVColumnMapping()
        mapping.columnByField = [.date: 0, .description: 1, .amount: 4]

        #expect(throws: CSVColumnMappingError.columnOutOfRange(field: .amount, column: 4, columnCount: 3)) {
            try mapping.validate(columnCount: 3)
        }
    }

    @Test("Two fields on one column are refused")
    func refusesDuplicateColumn() {
        var mapping = CSVColumnMapping()
        mapping.columnByField = [.date: 0, .description: 1, .amount: 1]

        #expect(throws: CSVColumnMappingError.duplicateColumn(column: 1, fields: [.amount, .description])) {
            try mapping.validate(columnCount: 3)
        }
    }

    @Test("A field the convention does not read is refused")
    func refusesUnusedField() {
        var mapping = CSVColumnMapping()
        mapping.amountConvention = .debitAndCredit
        mapping.columnByField = [.date: 0, .description: 1, .debit: 2, .credit: 3, .amount: 4]

        #expect(throws: CSVColumnMappingError.fieldNotUsedByAmountConvention(
            field: .amount,
            convention: .debitAndCredit
        )) {
            try mapping.validate(columnCount: 5)
        }
    }

    @Test("Date text is read only in the declared order")
    func readsDatesInDeclaredOrder() {
        #expect(CSVDateText.civilDate(from: "2026-12-01", format: .isoYearMonthDay)?.iso8601 == "2026-12-01")
        #expect(CSVDateText.civilDate(from: "20261201", format: .yearMonthDayCompact)?.iso8601 == "2026-12-01")
        #expect(CSVDateText.civilDate(from: "01/12/2026", format: .dayMonthYearSlash)?.iso8601 == "2026-12-01")
        #expect(CSVDateText.civilDate(from: "12/01/2026", format: .monthDayYearSlash)?.iso8601 == "2026-12-01")
        #expect(CSVDateText.civilDate(from: "01-12-2026", format: .dayMonthYearDash)?.iso8601 == "2026-12-01")

        #expect(CSVDateText.civilDate(from: "13/01/2026", format: .monthDayYearSlash) == nil)
        #expect(CSVDateText.civilDate(from: "2026-13-01", format: .isoYearMonthDay) == nil)
        #expect(CSVDateText.civilDate(from: "2026/12/01", format: .isoYearMonthDay) == nil)
        #expect(CSVDateText.civilDate(from: "1/12/2026", format: .dayMonthYearSlash) == nil)
    }

    @Test("A statement date with a month name is read only under its own format")
    func readsDayMonthNameYearOnlyUnderItsFormat() {
        #expect(CSVDateText.civilDate(from: "01Mar2026", format: .dayMonthNameYear)?.iso8601 == "2026-03-01")
        #expect(CSVDateText.civilDate(from: "1Mar2026", format: .dayMonthNameYear)?.iso8601 == "2026-03-01")
        #expect(CSVDateText.civilDate(from: "16Dec2026", format: .dayMonthNameYear)?.iso8601 == "2026-12-16")
        #expect(CSVDateText.civilDate(from: "16dec2026", format: .dayMonthNameYear)?.iso8601 == "2026-12-16")
        #expect(CSVDateText.civilDate(from: "29Feb2024", format: .dayMonthNameYear)?.iso8601 == "2024-02-29")
        #expect(CSVDateText.civilDate(from: "32Mar2026", format: .dayMonthNameYear) == nil)
        #expect(CSVDateText.civilDate(from: "01Foo2026", format: .dayMonthNameYear) == nil)
        #expect(CSVDateText.civilDate(from: "01Mar26", format: .dayMonthNameYear) == nil)
        #expect(CSVDateText.civilDate(from: "01Mar2026", format: .isoYearMonthDay) == nil)
    }

    @Test("Decimal text honours grouping and refuses the other convention")
    func readsDecimalsUnderDeclaredConvention() {
        #expect(CSVDecimalText.parse("1,234.56", convention: .dotDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: false, magnitude: "1234.56"))
        #expect(CSVDecimalText.parse("-4.25", convention: .dotDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: true, magnitude: "4.25"))
        #expect(CSVDecimalText.parse("1.234,56", convention: .commaDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: false, magnitude: "1234.56"))
        #expect(CSVDecimalText.parse("1.234.567,89", convention: .commaDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: false, magnitude: "1234567.89"))
        #expect(CSVDecimalText.parse("1.234,56", convention: .dotDecimalPoint) == nil)
        #expect(CSVDecimalText.parse("12.34.56", convention: .dotDecimalPoint) == nil)
        #expect(CSVDecimalText.parse("12.", convention: .dotDecimalPoint) == nil)
        #expect(CSVDecimalText.parse("R 12.00", convention: .dotDecimalPoint) == nil)
    }

    @Test("A grouping separator out of position is refused, never stripped into another amount")
    func malformedGroupingIsRefused() {
        // #433 AC-1/AC-3: each of these used to lose its separators and be imported as a different,
        // plausible amount. They are now unreadable amounts, so the row is reported rather than stored.
        for cell in ["1,2,3", "12,34", "1,23,456", ",500", "500,", "1,,000", "1234,567"] {
            #expect(CSVDecimalText.parse(cell, convention: .dotDecimalPoint) == nil,
                    "expected \(cell) to be refused under a dot-decimal convention")
        }
        // The same rule holds under a comma-decimal convention, where the dot is the grouping character.
        for cell in ["1.2.3", "12.34", "1.23.456", ".500", "500.", "1..000", "1234.567"] {
            #expect(CSVDecimalText.parse(cell, convention: .commaDecimalPoint) == nil,
                    "expected \(cell) to be refused under a comma-decimal convention")
        }
        // Well-formed grouping keeps working in both conventions.
        #expect(CSVDecimalText.parse("1,234,567.89", convention: .dotDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: false, magnitude: "1234567.89"))
        #expect(CSVDecimalText.parse("12,345", convention: .dotDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: false, magnitude: "12345"))
    }
}
