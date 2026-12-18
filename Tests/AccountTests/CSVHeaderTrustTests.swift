import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): a header name is the file's claim about a column, not proof of what it holds.
///
/// These prove that a column which does not read as the field its header claims is left unmapped, so
/// the importer finds the real column by its values or asks, instead of flagging every row for a fault
/// the file does not have. The kind column's version of this shipped first; these cover date, amount
/// and currency, which produce the same experience when a header is trusted blindly.
struct CSVHeaderTrustTests {
    private func records(_ text: String) throws -> [CSVParsedRecord] {
        try CSVRecordParser.parse(Data(text.utf8))
    }

    @Test("A column headed Date that holds words is left unmapped, and the real date column is found by its values")
    func dateColumnTrustedOnlyWhenItsValuesRead() throws {
        let source = """
        Date,Description,Amount,Posted
        week 51,Coffee beans,-12.50,2026-12-01
        week 51,Bus fare,-8.00,2026-12-02
        week 52,Salary,1500.00,2026-12-03
        """
        let inference = CSVColumnInference.infer(try records(source))
        #expect(inference.mapping.columnByField[.date] == 3)
        #expect(inference.mapping.dateFormat == .isoYearMonthDay)
        #expect(inference.questions.isEmpty)
    }

    @Test("A column headed Amount that holds times is left unmapped, and the real amount column is found")
    func amountColumnTrustedOnlyWhenItsValuesRead() throws {
        let source = """
        Date,Description,Amount,Total
        2026-12-01,Coffee beans,10:21:47,-12.50
        2026-12-02,Bus fare,10:22:03,-8.00
        2026-12-03,Salary,10:22:59,1500.00
        """
        let inference = CSVColumnInference.infer(try records(source))
        #expect(inference.mapping.columnByField[.amount] == 3)
        #expect(inference.questions.isEmpty)
    }

    @Test("A column headed Currency that holds words is left unmapped, so no row reports a bad currency")
    func currencyColumnTrustedOnlyWhenItsValuesRead() throws {
        let source = """
        Date,Description,Amount,Currency
        2026-12-01,Coffee beans,-12.50,Card
        2026-12-02,Bus fare,-8.00,Card
        """
        let parsed = try records(source)
        let inference = CSVColumnInference.infer(parsed)
        #expect(inference.mapping.columnByField[.currency] == nil)

        var mapping = inference.mapping
        mapping.defaultCurrencyCode = "ZAR"
        let preview = try CSVImportPreviewBuilder.build(records: parsed, mapping: mapping,
                                                        expectedCurrencyCode: "ZAR",
                                                        resolveCategoryID: { _ in UUID() })
        // The rows complain about the missing category, which is true, and not about a currency.
        #expect(preview.rows.allSatisfy { !$0.issues.contains(.unparseableCurrency(value: "Card")) })
        #expect(preview.rows.allSatisfy { $0.issues.contains(.missingCategory(kind: .expense)) })
    }

    @Test("A file whose headers and values agree keeps every mapping the headers gave it")
    func wellFormedFileKeepsItsMappings() throws {
        let source = """
        Date,Description,Amount,Currency,Category
        2026-12-01,Coffee beans,-12.50,ZAR,Groceries
        2026-12-02,Salary,1500.00,ZAR,
        """
        let inference = CSVColumnInference.infer(try records(source))
        #expect(inference.mapping.columnByField[.date] == 0)
        #expect(inference.mapping.columnByField[.description] == 1)
        #expect(inference.mapping.columnByField[.amount] == 2)
        #expect(inference.mapping.columnByField[.currency] == 3)
        #expect(inference.mapping.columnByField[.category] == 4)
        #expect(inference.questions.isEmpty)
    }
}
