import Foundation
import Testing
@testable import Account

/// BL-08a currency core (AC-027 to AC-031 rules at engine level): half-up rounding at the
/// target currency's minor units, per-line rounding before summing, direct pair when
/// quoted, EUR pivot otherwise, 24-hour cached-rate limit. Expected values are worked out
/// by hand from the stated rates, not from the code under test.
struct CurrencyConversionTests {
    private let completedAt = Date(timeIntervalSince1970: 2_000_000_000)

    private func amount(_ value: String, _ code: String) throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: code)
    }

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

    private func converted(_ line: LineConversion) -> ConvertedAmount? {
        if case .converted(let result) = line.outcome { return result }
        return nil
    }

    private func reason(_ line: LineConversion) -> ExclusionReason? {
        if case .excluded(let reason) = line.outcome { return reason }
        return nil
    }

    // MARK: Rounding (AC-029)

    @Test
    func roundsHalfUpAtTwoDecimals() throws {
        // 0.5 x 1.01 = 0.505, half-up gives 0.51 (banker's rounding would give 0.50).
        let line = CurrencyConverter.convert(
            try amount("0.5", "EUR"), to: "USD", rates: [try rate("EUR", "USD", "1.01")], completedAt: completedAt
        )
        #expect(converted(line)?.amount.canonicalValue == "0.51")
    }

    @Test
    func roundsToZeroDecimalsForJPY() throws {
        // 100 x 1.005 = 100.5, half-up gives 101 (banker's rounding would give 100).
        let line = CurrencyConverter.convert(
            try amount("100", "EUR"), to: "JPY", rates: [try rate("EUR", "JPY", "1.005")], completedAt: completedAt
        )
        #expect(converted(line)?.amount.canonicalValue == "101")
    }

    @Test
    func roundsToThreeDecimalsForBHD() throws {
        // 1 x 0.4125 = 0.4125, half-up gives 0.413 (banker's rounding would give 0.412).
        let line = CurrencyConverter.convert(
            try amount("1", "EUR"), to: "BHD", rates: [try rate("EUR", "BHD", "0.4125")], completedAt: completedAt
        )
        #expect(converted(line)?.amount.canonicalValue == "0.413")
    }

    @Test
    func negativeValuesRoundHalfAwayFromZero() throws {
        let line = CurrencyConverter.convert(
            try amount("-0.5", "EUR"), to: "USD", rates: [try rate("EUR", "USD", "1.01")], completedAt: completedAt
        )
        #expect(converted(line)?.amount.canonicalValue == "-0.51")
    }

    @Test
    func eachLineIsRoundedBeforeSummingSoTheTotalReconcilesWithTheLines() throws {
        // Each 1.01 x 1.005 = 1.01505, rounds to 1.02; three lines sum to 3.06.
        // Rounding only the aggregate (3.03 x 1.005 = 3.04515) would give 3.05, which would
        // not match the displayed lines.
        let lines = [try amount("1.01", "EUR"), try amount("1.01", "EUR"), try amount("1.01", "EUR")]
        let summary = CurrencyConverter.summarize(
            lines, to: "USD", rates: [try rate("EUR", "USD", "1.005")], completedAt: completedAt
        )
        #expect(summary.lines.compactMap { converted($0)?.amount.canonicalValue } == ["1.02", "1.02", "1.02"])
        #expect(summary.total?.canonicalValue == "3.06")
        #expect(summary.total?.currencyCode == "USD")
        #expect(summary.status == .complete)
    }

    // MARK: Rate paths

    @Test
    func sameCurrencyNeedsNoRate() throws {
        let line = CurrencyConverter.convert(
            try amount("12.5", "ZAR"), to: "ZAR", rates: [], completedAt: completedAt
        )
        #expect(converted(line)?.amount.canonicalValue == "12.5")
        #expect(converted(line)?.legs.isEmpty == true)
    }

    @Test
    func usesTheDirectPairWhenQuoted() throws {
        // The quoted direct USD to ZAR rate (18.5) differs from the EUR cross (19.8 / 1.1 = 18),
        // so the direct rate is told apart by its value and by its single leg.
        let rates = [
            try rate("USD", "ZAR", "18.5"),
            try rate("EUR", "USD", "1.1"),
            try rate("EUR", "ZAR", "19.8")
        ]
        let line = CurrencyConverter.convert(try amount("100", "USD"), to: "ZAR", rates: rates, completedAt: completedAt)
        #expect(converted(line)?.amount.canonicalValue == "1850")
        #expect(converted(line)?.legs.count == 1)
        #expect(converted(line)?.legs.first?.inverted == false)
    }

    @Test
    func usesAnInvertedDirectQuoteWhenOnlyTheOppositeDirectionIsQuoted() throws {
        // ZAR to USD quoted at 0.05, so USD to ZAR is 1 / 0.05 = 20.
        let line = CurrencyConverter.convert(
            try amount("10", "USD"), to: "ZAR", rates: [try rate("ZAR", "USD", "0.05")], completedAt: completedAt
        )
        #expect(converted(line)?.amount.canonicalValue == "200")
        #expect(converted(line)?.legs.count == 1)
        #expect(converted(line)?.legs.first?.inverted == true)
    }

    @Test
    func pivotsThroughEURWhenNoDirectPairIsQuoted() throws {
        // USD to EUR is 1 / 1.1, EUR to ZAR is 19.8, so 100 USD is 1800 ZAR.
        let rates = [try rate("EUR", "USD", "1.1"), try rate("EUR", "ZAR", "19.8")]
        let line = CurrencyConverter.convert(try amount("100", "USD"), to: "ZAR", rates: rates, completedAt: completedAt)
        #expect(converted(line)?.amount.canonicalValue == "1800")
        #expect(converted(line)?.legs.count == 2)
        #expect(converted(line)?.legs.map(\.inverted) == [true, false])
    }

    @Test
    func pivotNeedsBothLegs() throws {
        let line = CurrencyConverter.convert(
            try amount("100", "USD"), to: "ZAR", rates: [try rate("EUR", "USD", "1.1")], completedAt: completedAt
        )
        #expect(reason(line) == .noRateAvailable(from: "USD", to: "ZAR"))
    }

    // MARK: Freshness (AC-027)

    @Test
    func aCachedRateExactlyTwentyFourHoursOldIsEligible() throws {
        let rates = [try rate("EUR", "USD", "1.1", ageSeconds: 24 * 60 * 60, origin: .cached)]
        let line = CurrencyConverter.convert(try amount("10", "EUR"), to: "USD", rates: rates, completedAt: completedAt)
        #expect(converted(line)?.amount.canonicalValue == "11")
        #expect(converted(line)?.legs.first?.rate.origin == .cached)
    }

    @Test
    func aCachedRateJustOverTwentyFourHoursOldIsExcluded() throws {
        let rates = [try rate("EUR", "USD", "1.1", ageSeconds: 24 * 60 * 60 + 1, origin: .cached)]
        let line = CurrencyConverter.convert(try amount("10", "EUR"), to: "USD", rates: rates, completedAt: completedAt)
        #expect(converted(line) == nil)
        #expect(reason(line) == .rateTooOld(
            from: "EUR", to: "USD", oldestEffectiveAt: completedAt.addingTimeInterval(-(24 * 60 * 60 + 1))
        ))
    }

    @Test
    func aFreshRateIsEligibleEvenWhenItsEffectiveDateIsOlder() throws {
        // Providers publish a rate dated for the last working day; a fresh retrieval counts.
        let rates = [try rate("EUR", "USD", "1.1", ageSeconds: 3 * 24 * 60 * 60, origin: .fresh)]
        let line = CurrencyConverter.convert(try amount("10", "EUR"), to: "USD", rates: rates, completedAt: completedAt)
        #expect(converted(line)?.amount.canonicalValue == "11")
    }

    @Test
    func aFreshRateWinsOverAnOlderCachedOneAndAStaleDirectFallsBackToAFreshPivot() throws {
        let rates = [
            try rate("EUR", "USD", "1.2", ageSeconds: 3_600, origin: .cached),
            try rate("EUR", "USD", "1.1", ageSeconds: 0, origin: .fresh)
        ]
        let newest = CurrencyConverter.convert(try amount("10", "EUR"), to: "USD", rates: rates, completedAt: completedAt)
        #expect(converted(newest)?.amount.canonicalValue == "11")

        let pivotRates = [
            try rate("USD", "ZAR", "18", ageSeconds: 2 * 24 * 60 * 60, origin: .cached),
            try rate("EUR", "USD", "1.1"),
            try rate("EUR", "ZAR", "19.8")
        ]
        let pivoted = CurrencyConverter.convert(try amount("100", "USD"), to: "ZAR", rates: pivotRates, completedAt: completedAt)
        #expect(converted(pivoted)?.amount.canonicalValue == "1800")
        #expect(converted(pivoted)?.legs.count == 2)
    }

    @Test
    func nonPositiveRatesAreIgnored() throws {
        let line = CurrencyConverter.convert(
            try amount("10", "EUR"), to: "USD", rates: [try rate("EUR", "USD", "0")], completedAt: completedAt
        )
        #expect(reason(line) == .noRateAvailable(from: "EUR", to: "USD"))
    }

    // MARK: Partial and unavailable totals (AC-028)

    @Test
    func aTotalWithSomeUnconvertibleAmountsIsPartialWithCountsAndReasons() throws {
        let amounts = [try amount("10", "EUR"), try amount("5", "ZZZ"), try amount("100", "JPY")]
        let summary = CurrencyConverter.summarize(
            amounts, to: "USD", rates: [try rate("EUR", "USD", "1.1")], completedAt: completedAt
        )
        #expect(summary.status == .partial)
        #expect(summary.includedCount == 1)
        #expect(summary.excludedCount == 2)
        #expect(summary.total?.canonicalValue == "11")
        #expect(reason(summary.lines[1]) == .unsupportedCurrency("ZZZ"))
        #expect(reason(summary.lines[2]) == .noRateAvailable(from: "JPY", to: "USD"))
    }

    @Test
    func noConvertibleAmountsMakesTheTotalUnavailableNotZero() throws {
        let summary = CurrencyConverter.summarize(
            [try amount("10", "EUR")], to: "USD", rates: [], completedAt: completedAt
        )
        #expect(summary.status == .unavailable)
        #expect(summary.total == nil)
        #expect(summary.includedCount == 0)
        #expect(summary.excludedCount == 1)
    }

    @Test
    func noAmountsIsItsOwnStatus() {
        let summary = CurrencyConverter.summarize([], to: "USD", rates: [], completedAt: completedAt)
        #expect(summary.status == .noAmounts)
        #expect(summary.total == nil)
    }

    @Test
    func anUnknownTargetCurrencyExcludesEveryLine() throws {
        let line = CurrencyConverter.convert(try amount("10", "EUR"), to: "ZZZ", rates: [], completedAt: completedAt)
        #expect(reason(line) == .unsupportedCurrency("ZZZ"))
    }

    // MARK: Snapshot content (AC-031)

    @Test
    func aConvertedLineKeepsEveryRateLegWithProviderAndTimestamps() throws {
        let rates = [try rate("EUR", "USD", "1.1", ageSeconds: 600), try rate("EUR", "ZAR", "19.8", ageSeconds: 900)]
        let line = CurrencyConverter.convert(try amount("100", "USD"), to: "ZAR", rates: rates, completedAt: completedAt)
        let legs = try #require(converted(line)?.legs)
        #expect(legs.map(\.rate.provider) == ["test-provider", "test-provider"])
        #expect(legs.map(\.rate.effectiveAt) == [
            completedAt.addingTimeInterval(-600), completedAt.addingTimeInterval(-900)
        ])
        #expect(legs.map(\.rate.retrievedAt) == [completedAt, completedAt])
        #expect(line.original.canonicalValue == "100")
        #expect(line.original.currencyCode == "USD")
    }
}
