import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): Discovery Bank's export shape, proved against a synthetic fixture.
///
/// The fixture is generated to the shape described in `DiscoveryBankAdapter` and holds no statement,
/// no real merchant and no real amount. It is committed because it is the thing this test reads on
/// every build: a change to the template, to the adapter, or to the pipeline that stops the file being
/// read exactly as written fails here rather than on someone's phone.
struct DiscoveryBankAdapterTests {
    /// A category for the rows a statement with no category column files under the template's default.
    private let defaultCategoryID = UUID()

    private func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()          // AccountTests
            .deletingLastPathComponent()          // Tests
            .appendingPathComponent("Fixtures/discovery-bank/statement.csv")
        return try Data(contentsOf: url)
    }

    @Test("Discovery Bank's export reads with every row mapped and no questions")
    func readsTheDiscoveryShape() throws {
        let records = try CSVRecordParser.parse(try fixture())
        let mapping = try #require(DiscoveryBankAdapter.adapter.mapping(for: records),
                                   "the adapter must recognise its own bank's export")
        #expect(mapping.hasHeaderRow)
        #expect(mapping.amountConvention == .signedAmount)
        #expect(mapping.dateFormat == .isoYearMonthDay)
        #expect(mapping.defaultCurrencyCode == "ZAR")
        #expect(mapping.defaultCategoryLabel == "Uncategorised")
        #expect(mapping.columnByField[.date] == 0)
        #expect(mapping.columnByField[.description] == 3)
        #expect(mapping.columnByField[.amount] == 5)

        let preview = try CSVImportPreviewBuilder.build(records: records, mapping: mapping,
                                                        expectedCurrencyCode: "ZAR",
                                                        resolveCategoryID: { _ in defaultCategoryID })
        #expect(preview.rows.count == 6)
        // Every row is read: nothing in this shape is left for a person to explain.
        let candidates = preview.rows.compactMap(\.candidate)
        #expect(candidates.count == preview.rows.count,
                "a statement with no category column is read in full: the category is the template's default, not a question per row")
        #expect(candidates.allSatisfy { $0.amount.currencyCode == "ZAR" })

        // A quoted description containing commas is one field, not three.
        let first = try #require(candidates.first)
        #expect(first.date.iso8601 == "2026-12-01")
        #expect(first.kind == .expense)
        #expect(first.descriptionText == "Card purchase, Cape Town, ZA, 4471")
        #expect(Decimal(string: first.amount.canonicalValue) == Decimal(string: "-128.50"),
                "the amount is read exactly as the file writes it: \(first.amount.canonicalValue)")

        // The signed amount carries the direction, so a credit is income without a kind column.
        let credit = try #require(candidates.first { $0.date.iso8601 == "2026-12-05" && $0.kind == .income })
        #expect(Decimal(string: credit.amount.canonicalValue) == Decimal(string: "14500.00"),
                "the credit is read exactly as the file writes it: \(credit.amount.canonicalValue)")
    }

    @Test("A file of another shape is not claimed, and the registry falls back rather than guessing")
    func refusesAnotherShape() throws {
        let other = """
        date,description,amount,currency
        2026-12-01,Sample row,-12.50,ZAR
        """
        let records = try CSVRecordParser.parse(Data(other.utf8))
        #expect(DiscoveryBankAdapter.adapter.mapping(for: records) == nil,
                "a different header row must not be read as this bank's export")
        #expect(CSVBankAdapterRegistry.adapter(for: records) == nil,
                "no registry match means inference, never a forced template")
    }
}
