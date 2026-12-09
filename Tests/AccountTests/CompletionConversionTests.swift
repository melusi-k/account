import Foundation
import SwiftData
import Testing
@testable import Account

/// Currency wiring at monthly-account completion (Decisions 19-23, 98; AC-027 to AC-031).
/// Expected values are worked out by hand from the stated rates, not from the code under
/// test.
struct CompletionConversionTests {
    private let completedAt = Date(timeIntervalSince1970: 2_000_000_000)

    private func rate(
        _ base: String,
        _ quote: String,
        _ value: String,
        ageSeconds: TimeInterval = 0,
        origin: RateOrigin = .fresh
    ) throws -> ExchangeRate {
        let parsed = try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
        return ExchangeRate(
            base: base,
            quote: quote,
            rate: parsed,
            provider: "test-provider",
            effectiveAt: completedAt.addingTimeInterval(-ageSeconds),
            retrievedAt: completedAt,
            origin: origin
        )
    }

    private func entry(_ name: String, _ amount: String?, _ currency: String?) -> WalkthroughEntry {
        WalkthroughEntry(
            id: UUID(),
            commitmentID: UUID(),
            name: name,
            categoryID: UUID(),
            categoryName: "Household",
            kind: .onceOff,
            createdAt: completedAt,
            dueDate: nil,
            eligibleOccurrenceDates: [],
            amountCanonical: amount,
            currencyCode: currency,
            isEnded: false,
            answer: .kept,
            note: nil,
            lastSavedAt: nil
        )
    }

    private func plan(_ entries: [WalkthroughEntry], target: String = "ZAR", rates: [ExchangeRate]) throws -> CompletionConversion.Plan {
        try CompletionConversion.plan(
            entries: entries,
            input: CompletionConversion.Input(targetCurrency: target, rates: rates),
            completedAt: completedAt
        )
    }

    @Test
    func eachLineIsRoundedBeforeSumming() throws {
        // 0.15 USD x 1.1 = 0.165 -> 0.17 (half-up) per line, so two lines total 0.34.
        // Rounding only the aggregate would give 0.30 x 1.1 = 0.33.
        let a = entry("A", "0.15", "USD")
        let b = entry("B", "0.15", "USD")
        let result = try plan([a, b], rates: [rate("USD", "ZAR", "1.1")])
        #expect(result.lines[a.commitmentID]?.convertedCanonical == "0.17")
        #expect(result.lines[b.commitmentID]?.convertedCanonical == "0.17")
        #expect(result.summary.total == "0.34")
        #expect(result.summary.status == "complete")
        #expect(result.summary.includedCount == 2)
    }

    @Test
    func cachedRateExactlyTwentyFourHoursOldIsUsed() throws {
        let line = entry("Rent", "10", "USD")
        let result = try plan([line], rates: [rate("USD", "ZAR", "18", ageSeconds: 86_400, origin: .cached)])
        #expect(result.summary.status == "complete")
        #expect(result.summary.total == "180")
        let evidence = try #require(CompletionConversion.decodeEvidence(result.lines[line.commitmentID]?.evidenceJSON))
        #expect(evidence.legs.count == 1)
        #expect(evidence.legs[0].origin == "cached")
        #expect(evidence.legs[0].provider == "test-provider")
    }

    @Test
    func cachedRateJustOverTwentyFourHoursOldIsExcludedAndTotalUnavailable() throws {
        let line = entry("Rent", "10", "USD")
        let result = try plan([line], rates: [rate("USD", "ZAR", "18", ageSeconds: 86_401, origin: .cached)])
        #expect(result.summary.status == "unavailable")
        #expect(result.summary.total == nil)
        #expect(result.summary.excludedCount == 1)
        #expect(result.summary.exclusions[0].reason.contains("more than 24 hours"))
        #expect(result.lines[line.commitmentID]?.convertedCanonical == nil)
    }

    @Test
    func partialTotalListsTheExcludedOriginalAmounts() throws {
        let home = entry("Water", "100", "ZAR")
        let foreign = entry("Hosting", "9.99", "GBP")
        let result = try plan([home, foreign], rates: [])
        #expect(result.summary.status == "partial")
        #expect(result.summary.total == "100")
        #expect(result.summary.includedCount == 1)
        #expect(result.summary.excludedCount == 1)
        #expect(result.summary.exclusions.map(\.currencyCode) == ["GBP"])
        #expect(result.summary.exclusions.map(\.amount) == ["9.99"])
        #expect(result.summary.exclusions[0].reason.contains("No exchange rate"))
    }

    @Test
    func noConvertibleAmountsMeansUnavailableNeverZero() throws {
        let result = try plan([entry("A", "5", "EUR"), entry("B", "7", "GBP")], rates: [])
        #expect(result.summary.status == "unavailable")
        #expect(result.summary.total == nil)
    }

    @Test
    func entriesWithoutAmountsAreNotCounted() throws {
        let result = try plan([entry("Note only", nil, nil)], rates: [])
        #expect(result.summary.status == "noAmounts")
        #expect(result.summary.includedCount == 0)
        #expect(result.summary.excludedCount == 0)
        #expect(result.lines.isEmpty)
    }

    @Test
    func crossRateViaEuroKeepsEveryLeg() throws {
        // 10 USD -> EUR at 1 / 1.25 = 0.8 -> 8 EUR -> x 20 = 160 ZAR.
        let line = entry("Subscription", "10", "USD")
        let result = try plan([line], rates: [rate("EUR", "USD", "1.25"), rate("EUR", "ZAR", "20")])
        #expect(result.summary.total == "160")
        let evidence = try #require(CompletionConversion.decodeEvidence(result.lines[line.commitmentID]?.evidenceJSON))
        #expect(evidence.legs.count == 2)
        #expect(evidence.legs[0].inverted)
        #expect(evidence.legs[0].appliedRate == "0.8")
    }

    @Test
    func sameCurrencyNeedsNoRateAndNoNetwork() throws {
        let entries = [entry("A", "10", "ZAR"), entry("B", "20", "ZAR")]
        #expect(CompletionConversion.currenciesNeedingRates(entries: entries, target: "ZAR").isEmpty)
        let result = try plan(entries, rates: [])
        #expect(result.summary.status == "complete")
        #expect(result.summary.total == "30")
    }

    @Test
    func currenciesNeedingRatesListsOnlyForeignOnes() {
        let entries = [entry("A", "10", "ZAR"), entry("B", "20", "USD"), entry("C", nil, nil)]
        #expect(CompletionConversion.currenciesNeedingRates(entries: entries, target: "ZAR") == ["USD"])
    }
}

struct CompletionConversionStoreTests {
    @MainActor
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @MainActor
    private func seedOnceOff(_ container: ModelContainer, name: String, amount: String, currency: String) throws {
        let context = container.mainContext
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.onceOffDueDate = try CivilDate(iso8601: "2027-01-10")
        draft.amountText = amount
        draft.currencyCode = currency
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }

    @MainActor
    private func completeJanuary(
        _ container: ModelContainer,
        conversion: CompletionConversion.Input?
    ) throws -> CompletedAccountSnapshotRecord {
        let context = container.mainContext
        let period = try AccountingCalendarEngine.period(containing: CivilDate(iso8601: "2027-01-15"), accountingDay: 1)
        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        return try AccountHistoryStore.complete(
            accountID: account.id,
            in: context,
            now: Date(timeIntervalSince1970: 2_000_000_000),
            conversion: conversion
        )
    }

    @MainActor
    @Test
    func completionFreezesTheConversionOnTheSnapshotAndEntries() throws {
        let container = try makeContainer()
        try seedOnceOff(container, name: "Aardvark", amount: "100", currency: "ZAR")
        try seedOnceOff(container, name: "Zebra", amount: "10", currency: "USD")
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let usdRate = ExchangeRate(
            base: "USD", quote: "ZAR", rate: 18, provider: "test-provider",
            effectiveAt: now, retrievedAt: now, origin: .fresh
        )
        let snapshot = try completeJanuary(
            container,
            conversion: CompletionConversion.Input(targetCurrency: "ZAR", rates: [usdRate])
        )

        let summary = try #require(CompletionConversion.decodeSummary(snapshot.totalSummaryCanonicalJSON))
        #expect(summary.status == "complete")
        #expect(summary.total == "280")
        #expect(summary.targetCurrency == "ZAR")

        let entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: container.mainContext)
        #expect(entries.count == 2)
        #expect(entries[0].commitmentName == "Aardvark")
        #expect(entries[0].convertedAmountCanonical == "100")
        #expect(entries[1].commitmentName == "Zebra")
        #expect(entries[1].amountCanonical == "10")
        #expect(entries[1].currencyCode == "USD")
        #expect(entries[1].convertedAmountCanonical == "180")
        #expect(entries[1].targetCurrencyCode == "ZAR")
        #expect(entries[1].conversionEvidenceJSON?.contains("test-provider") == true)
    }

    @MainActor
    @Test
    func completionWithoutRatesIsNotBlockedAndLabelsThePartialTotal() throws {
        let container = try makeContainer()
        try seedOnceOff(container, name: "Aardvark", amount: "100", currency: "ZAR")
        try seedOnceOff(container, name: "Zebra", amount: "10", currency: "USD")
        let snapshot = try completeJanuary(
            container,
            conversion: CompletionConversion.Input(targetCurrency: "ZAR", rates: [])
        )
        let summary = try #require(CompletionConversion.decodeSummary(snapshot.totalSummaryCanonicalJSON))
        #expect(summary.status == "partial")
        #expect(summary.total == "100")
        #expect(summary.exclusions.map(\.commitmentName) == ["Zebra"])
        let entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: container.mainContext)
        #expect(entries[1].convertedAmountCanonical == nil)
        #expect(entries[1].amountCanonical == "10")
    }

    @MainActor
    @Test
    func completionWithoutAConversionInputWritesNoConversionFields() throws {
        let container = try makeContainer()
        try seedOnceOff(container, name: "Aardvark", amount: "100", currency: "ZAR")
        let snapshot = try completeJanuary(container, conversion: nil)
        #expect(snapshot.totalSummaryCanonicalJSON == nil)
        let entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: container.mainContext)
        #expect(entries[0].convertedAmountCanonical == nil)
        #expect(entries[0].conversionEvidenceJSON == nil)
    }
}

