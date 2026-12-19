import Foundation
import Testing
@testable import Account

/// FIN-17 (#92): Discovery Bank's export shape, proved against a synthetic fixture.
///
/// The fixture is generated to the shape described in `DiscoveryBankAdapter` and holds no statement,
/// no real merchant and no real amount. It is committed because it is the thing these tests read on
/// every build: a change to the template, to the adapter, or to the pipeline that stops the file being
/// read exactly as written fails here rather than on someone's phone.
///
/// Each fact has its own test so a failure names the fact, not just the file.
struct DiscoveryBankAdapterTests {
    /// The category the rows of a statement with no category column are filed under.
    private let defaultCategoryID = UUID()

    private func records() throws -> [CSVParsedRecord] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()          // AccountTests
            .deletingLastPathComponent()          // Tests
            .appendingPathComponent("Fixtures/discovery-bank/statement.csv")
        return try CSVRecordParser.parse(try Data(contentsOf: url))
    }

    private func preview() throws -> CSVImportPreview {
        let mapping = try #require(DiscoveryBankAdapter.adapter.mapping(for: try records()))
        return try CSVImportPreviewBuilder.build(records: try records(), mapping: mapping,
                                                 expectedCurrencyCode: "ZAR",
                                                 resolveCategoryID: { _ in defaultCategoryID })
    }

    private func firstCandidate() throws -> CSVImportCandidate {
        let candidates = try preview().rows.compactMap(\.candidate)
        return try #require(candidates.first)
    }

    @Test("The adapter recognises its own bank's export and maps the columns it claims")
    func recognisesItsOwnShape() throws {
        let mapping = try #require(DiscoveryBankAdapter.adapter.mapping(for: try records()))
        #expect(mapping.hasHeaderRow)
        #expect(mapping.amountConvention == .signedAmount)
        #expect(mapping.dateFormat == .isoYearMonthDay)
        #expect(mapping.defaultCurrencyCode == "ZAR")
        #expect(mapping.defaultCategoryLabel == "Uncategorised")
        #expect(mapping.columnByField[.date] == 0)
        #expect(mapping.columnByField[.description] == 3)
        #expect(mapping.columnByField[.amount] == 5)
    }

    @Test("Every row of the export is read, so nothing is left for a person to explain")
    func readsEveryRow() throws {
        let preview = try preview()
        #expect(preview.rows.count == 6)
        let candidates = preview.rows.compactMap(\.candidate)
        #expect(candidates.count == preview.rows.count,
                "the category is the template's default, not a question per row")
    }

    @Test("The first row's date is read as the file writes it")
    func firstRowDate() throws {
        #expect(try firstCandidate().date.iso8601 == "2026-12-01")
    }

    @Test("The first row's description is one field, commas and all")
    func firstRowDescription() throws {
        #expect(try firstCandidate().descriptionText == "Card purchase, Cape Town, ZA, 4471")
    }

    @Test("The first row is money out, because its amount is negative")
    func firstRowDirection() throws {
        #expect(try firstCandidate().kind == .expense)
    }

    @Test("The first row's amount is read exactly as the file writes it, as a magnitude")
    func firstRowAmount() throws {
        // A movement keeps a magnitude and a kind, never a signed amount: the sign in the file says
        // which way the money went, and that is what `firstRowDirection` proves. The magnitude here
        // must still be the file's figure to the cent.
        let amount = try firstCandidate().amount
        #expect(Decimal(string: amount.canonicalValue) == Decimal(string: "128.50"),
                "read as \(amount.canonicalValue)")
    }

    @Test("The signed amount carries direction, so a credit is income without a kind column")
    func creditIsIncome() throws {
        let candidates = try preview().rows.compactMap(\.candidate)
        let credit = try #require(candidates.first { $0.kind == .income })
        #expect(credit.date.iso8601 == "2026-12-05")
        #expect(Decimal(string: credit.amount.canonicalValue) == Decimal(string: "14500.00"),
                "read as \(credit.amount.canonicalValue)")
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
