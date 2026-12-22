import Foundation
import SwiftData
import Testing
@testable import Account

/// #262 (Stage 2): the presentation a financial category carries — colour token, symbol and
/// optional summary — and the promise that a category without them still draws and still archives.
@MainActor
struct CategoryMetadataTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 810_000_000.25)

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func seeded(_ container: ModelContainer) throws -> ModelContext {
        let context = container.mainContext
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return context
    }

    @Test func aCategoryWithoutMetadataDrawsTheDefaults() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })

        #expect(groceries.colorTokenRawValue == nil)
        #expect(groceries.symbolName == nil)
        #expect(groceries.summary == nil)
        #expect(groceries.colorToken == FinancialCategoryMetadata.defaultColorToken)
        #expect(groceries.displaySymbolName == FinancialCategoryMetadata.defaultSymbolName)
    }

    @Test func settingMetadataStoresTheValidatedValues() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })

        try FinancialCategoryManagement.setMetadata(
            id: groceries.id,
            colorToken: "mint",
            symbolName: "cart",
            summary: "  Food and household  ",
            in: context,
            now: t0
        )

        #expect(groceries.colorTokenRawValue == "mint")
        #expect(groceries.symbolName == "cart")
        #expect(groceries.summary == "Food and household")
        #expect(groceries.updatedAt == t0)
        #expect(groceries.colorToken == .mint)
        #expect(groceries.displaySymbolName == "cart")
    }

    @Test func clearingMetadataGoesBackToTheDefaults() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })
        try FinancialCategoryManagement.setMetadata(
            id: groceries.id, colorToken: "amber", symbolName: "fork.knife", summary: "Food", in: context, now: t0
        )

        try FinancialCategoryManagement.setMetadata(
            id: groceries.id, colorToken: "", symbolName: "   ", summary: "", in: context, now: t0.addingTimeInterval(1)
        )

        #expect(groceries.colorTokenRawValue == nil)
        #expect(groceries.symbolName == nil)
        #expect(groceries.summary == nil)
        #expect(groceries.colorToken == FinancialCategoryMetadata.defaultColorToken)
    }

    @Test func anUnknownColourTokenIsRejected() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })

        #expect(throws: FinancialCategoryError.unknownColorToken("chartreuse")) {
            try FinancialCategoryManagement.setMetadata(
                id: groceries.id, colorToken: "chartreuse", symbolName: "cart", summary: nil, in: context, now: t0
            )
        }
        #expect(groceries.colorTokenRawValue == nil)
    }

    @Test func anUnknownSymbolIsRejectedAndNothingIsWritten() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })

        #expect(throws: FinancialCategoryError.unknownSymbolName("definitely.not.a.symbol")) {
            try FinancialCategoryManagement.setMetadata(
                id: groceries.id, colorToken: "sky", symbolName: "definitely.not.a.symbol", summary: "x", in: context, now: t0
            )
        }
        // The token beside the bad symbol is not stored either: the three are validated as a set.
        #expect(groceries.colorTokenRawValue == nil)
        #expect(groceries.summary == nil)
    }

    @Test func anOverlongSummaryIsRejected() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })
        let long = String(repeating: "a", count: FinancialCategoryMetadata.maximumSummaryLength + 1)

        #expect(throws: FinancialCategoryError.summaryTooLong(max: FinancialCategoryMetadata.maximumSummaryLength)) {
            try FinancialCategoryManagement.setMetadata(
                id: groceries.id, colorToken: nil, symbolName: nil, summary: long, in: context, now: t0
            )
        }
    }

    @Test func metadataSurvivesAnArchiveRoundTrip() throws {
        let context = try seeded(try makeContainer())
        let groceries = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey == "expense.variable.groceries" })
        try FinancialCategoryManagement.setMetadata(
            id: groceries.id, colorToken: "violet", symbolName: "book", summary: "Books and courses", in: context, now: t0
        )

        let archived = ArchiveFinancialCategory(groceries)
        #expect(archived.colorTokenRawValue == "violet")
        #expect(archived.symbolName == "book")
        #expect(archived.summary == "Books and courses")

        let restored = archived.makeRecord()
        #expect(restored.colorTokenRawValue == "violet")
        #expect(restored.symbolName == "book")
        #expect(restored.summary == "Books and courses")

        // The same DTO decoded from an archive written before format 10 carries no metadata at all.
        let older = #"{"id":"\#(groceries.id.uuidString)","name":"Groceries","kindRawValue":"expense","isArchived":false,"sortOrder":10,"createdAt":0,"updatedAt":0}"#
        let decoded = try JSONDecoder().decode(ArchiveFinancialCategory.self, from: Data(older.utf8))
        #expect(decoded.colorTokenRawValue == nil)
        #expect(decoded.symbolName == nil)
        #expect(decoded.summary == nil)
        let restoredOlder = decoded.makeRecord()
        #expect(restoredOlder.colorToken == FinancialCategoryMetadata.defaultColorToken)
        #expect(restoredOlder.displaySymbolName == FinancialCategoryMetadata.defaultSymbolName)
    }
}
