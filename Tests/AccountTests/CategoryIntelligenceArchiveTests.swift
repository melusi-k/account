import Foundation
import SwiftData
import Testing
@testable import Account

/// #262: the Category Intelligence records have to survive a backup and a restore, and an archive that
/// describes them wrongly has to be refused whole rather than restored in part.
@MainActor
struct CategoryIntelligenceArchiveTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 820_000_000.25)

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "fin262-archive-\(UUID().uuidString)") ?? .standard
    }

    private func seeded(_ container: ModelContainer) throws -> ModelContext {
        let context = container.mainContext
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return context
    }

    private struct Fixture {
        var ruleID: UUID
        var candidateID: UUID
        var suggestionID: UUID
        var operationID: UUID
        var categoryID: UUID
    }

    private func fill(_ context: ModelContext, now: Date) throws -> Fixture {
        let category = try #require(try FinancialCategoryManagement.all(in: context).first { $0.canonicalKey != nil })
        let rule = try CategoryRuleRecord(
            scope: .user,
            transactionKindRawValue: TransactionKind.expense.rawValue,
            matchPattern: "checkers",
            targetCategoryID: category.id,
            provenance: .userDefined,
            createdAt: now,
            updatedAt: now
        )
        let candidate = CategoryCandidateRecord(
            transactionKindRawValue: TransactionKind.expense.rawValue,
            amountCanonical: "285.50",
            currencyCode: "ZAR",
            dateISO: "2026-12-19",
            descriptionText: "CHECKERS",
            createdAt: now,
            updatedAt: now
        )
        let suggestion = CategorySuggestionRecord(
            candidateID: candidate.id,
            proposedCategoryID: category.id,
            confidenceBandRawValue: "high",
            createdAt: now,
            updatedAt: now
        )
        context.insert(rule)
        context.insert(candidate)
        context.insert(suggestion)
        try context.save()
        return Fixture(
            ruleID: rule.id,
            candidateID: candidate.id,
            suggestionID: suggestion.id,
            operationID: suggestion.operationID,
            categoryID: category.id
        )
    }

    @Test func theArchiveCarriesRulesCandidatesAndSuggestions() throws {
        let source = try makeContainer()
        let context = try seeded(source)
        let fixture = try fill(context, now: t0)

        let payload = try ArchiveExporter.export(from: context, defaults: defaults(), now: t0)
        #expect(payload.categoryRules?.count == 1, "the rule travelled")
        #expect(payload.categoryCandidates?.count == 1, "the candidate travelled")
        #expect(payload.categorySuggestions?.count == 1, "the suggestion travelled")
        #expect(payload.counts.categoryRules == 1)
        #expect(payload.counts.categoryCandidates == 1)
        #expect(payload.counts.categorySuggestions == 1)

        // A file, not just an in-memory value: encode and decode the way a backup does.
        let data = try ArchiveCodec.encode(payload)
        let reopened = try ArchiveCodec.decode(data)
        #expect(reopened.categorySuggestions?.first?.operationID == fixture.operationID, "the retry identity survived the file")

        let target = try makeContainer()
        let targetContext = try seeded(target)
        _ = try ArchiveImporter.replace(reopened, into: targetContext, defaults: defaults())

        let rules = try targetContext.fetch(FetchDescriptor<CategoryRuleRecord>())
        #expect(rules.count == 1)
        #expect(rules.first?.matchPattern == "checkers")
        #expect(rules.first?.targetCategoryID == fixture.categoryID)
        #expect(rules.first?.accountID == nil, "a user-wide rule did not gain an account on the way")
        #expect(try targetContext.fetch(FetchDescriptor<CategoryCandidateRecord>()).count == 1)
        let suggestions = try targetContext.fetch(FetchDescriptor<CategorySuggestionRecord>())
        #expect(suggestions.count == 1)
        #expect(suggestions.first?.operationID == fixture.operationID)
        #expect(suggestions.first?.candidateID == fixture.candidateID)
    }

    @Test func aSuggestionNamingACandidateTheArchiveDoesNotCarryIsRefused() throws {
        let source = try makeContainer()
        let context = try seeded(source)
        _ = try fill(context, now: t0)
        var payload = try ArchiveExporter.export(from: context, defaults: defaults(), now: t0)
        // The candidate is dropped and the suggestion left pointing at it: the shape a half-written or
        // hand-edited archive has.
        payload.categoryCandidates = []
        let data = try ArchiveCodec.encode(payload)

        #expect(throws: ArchiveError.self) {
            _ = try ArchiveCodec.decode(data)
        }
    }

    @Test func aRuleWithAScopeItsAccountContradictsIsRefused() throws {
        let source = try makeContainer()
        let context = try seeded(source)
        _ = try fill(context, now: t0)
        var payload = try ArchiveExporter.export(from: context, defaults: defaults(), now: t0)
        payload.categoryRules = payload.categoryRules?.map { rule in
            var copy = rule
            copy.scopeRawValue = CategoryRuleScope.account.rawValue
            copy.accountID = nil
            return copy
        }
        let data = try ArchiveCodec.encode(payload)

        #expect(throws: ArchiveError.self) {
            _ = try ArchiveCodec.decode(data)
        }
    }
}
