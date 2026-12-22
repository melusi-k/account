import Foundation
import Testing
@testable import Account

/// BL-08b: the Frankfurter adapter and the fresh-with-cached-fallback service, with a stub
/// network. The sample body is the shape the live ECB route returned on 3 December 2026.
private actor URLRecorder {
    private(set) var urls: [URL] = []
    func record(_ url: URL) { urls.append(url) }
}

private struct StubFetcher: HTTPFetching {
    enum Behaviour: Sendable {
        case body(String, Int)
        case failure
    }

    let behaviour: Behaviour
    let recorder = URLRecorder()

    func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        await recorder.record(url)
        switch behaviour {
        case .body(let text, let status):
            return (Data(text.utf8), status)
        case .failure:
            throw URLError(.notConnectedToInternet)
        }
    }
}

private let sampleBody = """
[{"date":"2026-12-03","base":"EUR","quote":"EUR","rate":1.0},
 {"date":"2026-12-03","base":"EUR","quote":"USD","rate":1.0827},
 {"date":"2026-12-03","base":"EUR","quote":"ZAR","rate":18.7806},
 {"date":"2026-12-03","base":"EUR","quote":"GBP","rate":0.834}]
"""

private let rateDate = Date(timeIntervalSince1970: 1_796_256_000) // 2026-12-03 00:00 UTC
private let retrieved = Date(timeIntervalSince1970: 1_796_300_000)

private func decimal(_ text: String) throws -> Decimal {
    try #require(Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")))
}

struct FrankfurterRateProviderTests {
    private func provider(_ behaviour: StubFetcher.Behaviour, scope: FrankfurterScope = .ecbOnly)
        -> (FrankfurterRateProvider, StubFetcher) {
        let fetcher = StubFetcher(behaviour: behaviour)
        return (FrankfurterRateProvider(scope: scope, fetcher: fetcher, now: { retrieved }), fetcher)
    }

    @Test
    func parsesTheEcbSampleExactlyAndDropsTheIdentityRow() async throws {
        let (adapter, _) = provider(.body(sampleBody, 200))
        let rates = try await adapter.latestRates(base: "EUR", quotes: ["USD", "ZAR", "GBP"])
        #expect(rates.count == 3)
        let usd = try #require(rates.first { $0.quote == "USD" })
        #expect(usd.rate == (try decimal("1.0827")))
        #expect(usd.base == "EUR")
        #expect(usd.origin == .fresh)
        #expect(usd.provider == "European Central Bank (via Frankfurter)")
        #expect(usd.effectiveAt == rateDate)
        #expect(usd.retrievedAt == retrieved)
        let zar = try #require(rates.first { $0.quote == "ZAR" })
        #expect(zar.rate == (try decimal("18.7806")))
    }

    @Test
    func aRateKeepsTheProvidersOwnDigits() async throws {
        // The rate is decoded straight into a `Decimal`, so the provider's digits survive instead of
        // being re-derived from a binary float.
        let body = """
        [{"date":"2026-12-03","base":"EUR","quote":"ZAR","rate":18.780612},
         {"date":"2026-12-03","base":"EUR","quote":"USD","rate":1.0867}]
        """
        let (adapter, _) = provider(.body(body, 200))
        let rates = try await adapter.latestRates(base: "EUR", quotes: ["ZAR", "USD"])
        let zar = try #require(rates.first { $0.quote == "ZAR" })
        #expect(zar.rate == (try decimal("18.780612")))
        let usd = try #require(rates.first { $0.quote == "USD" })
        #expect(usd.rate == (try decimal("1.0867")))
    }

    @Test
    func ecbRouteUsesTheProviderPathAndSortedQuotes() async throws {
        let (adapter, fetcher) = provider(.body(sampleBody, 200))
        _ = try await adapter.latestRates(base: "EUR", quotes: ["ZAR", "USD"])
        let urls = await fetcher.recorder.urls
        let url = try #require(urls.first)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https")
        #expect(parts.host == "api.frankfurter.dev")
        #expect(parts.path == "/v2/providers/ecb/rates")
        #expect(parts.queryItems?.first { $0.name == "quotes" }?.value == "USD,ZAR")
        #expect(parts.queryItems?.contains { $0.name == "base" } == false)
    }

    @Test
    func blendedRouteIsLabelledAsNotOfficial() async throws {
        let (adapter, fetcher) = provider(.body(sampleBody, 200), scope: .blended)
        let rates = try await adapter.latestRates(base: "EUR", quotes: ["USD"])
        #expect(rates.allSatisfy { $0.provider == "Frankfurter blended rate (not an official rate)" })
        let url = try #require(await fetcher.recorder.urls.first)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "/v2/rates")
        #expect(parts.queryItems?.first { $0.name == "base" }?.value == "EUR")
    }

    @Test
    func theEcbRouteOnlyServesEuroBase() async {
        let (adapter, fetcher) = provider(.body(sampleBody, 200))
        await #expect(throws: RateProviderError.unsupportedBase("USD")) {
            _ = try await adapter.latestRates(base: "USD", quotes: ["ZAR"])
        }
        #expect(await fetcher.recorder.urls.isEmpty)
    }

    @Test
    func failuresAreMappedToTypedErrors() async {
        let (down, _) = provider(.body("{}", 503))
        await #expect(throws: RateProviderError.unavailable(statusCode: 503)) {
            _ = try await down.latestRates(base: "EUR", quotes: ["USD"])
        }
        let (offline, _) = provider(.failure)
        await #expect(throws: RateProviderError.transport) {
            _ = try await offline.latestRates(base: "EUR", quotes: ["USD"])
        }
        let (garbage, _) = provider(.body("not json", 200))
        await #expect(throws: RateProviderError.malformedResponse) {
            _ = try await garbage.latestRates(base: "EUR", quotes: ["USD"])
        }
        let (empty, _) = provider(.body("[]", 200))
        await #expect(throws: RateProviderError.noRates) {
            _ = try await empty.latestRates(base: "EUR", quotes: ["USD"])
        }
    }

    @Test
    func invalidRowsAreSkippedNotTrusted() throws {
        let body = """
        [{"date":"2026-12-03","base":"EUR","quote":"USD","rate":0},
         {"date":"2026-12-03","base":"EUR","quote":"GBP","rate":-0.8},
         {"date":"2026-02-30","base":"EUR","quote":"JPY","rate":170},
         {"date":"2026-13-01","base":"EUR","quote":"CHF","rate":0.9},
         {"date":"2026-12-03","base":"USD","quote":"ZAR","rate":18},
         {"date":"2026-12-03","base":"EUR","quote":"ZZZ","rate":2},
         {"date":"2026-12-03","base":"EUR","quote":"SEK","rate":11.5}]
        """
        let rates = try FrankfurterRateProvider.parse(
            Data(body.utf8), base: "EUR", retrievedAt: retrieved, provider: "p"
        )
        #expect(rates.map(\.quote) == ["SEK"])
    }

    @Test
    func theRateDateIsMidnightUTCAndAnImpossibleDateIsRejected() {
        #expect(FrankfurterRateProvider.effectiveDate("2026-12-03") == rateDate)
        #expect(FrankfurterRateProvider.effectiveDate("2026-02-30") == nil)
        #expect(FrankfurterRateProvider.effectiveDate("2026-12-3") == nil)
        #expect(FrankfurterRateProvider.effectiveDate("nope") == nil)
    }
}

/// A provider that returns a fixed list or fails.
private struct FixedProvider: ExchangeRateProviding {
    let rates: [ExchangeRate]?

    func latestRates(base: String, quotes: [String]) async throws -> [ExchangeRate] {
        guard let rates else { throw RateProviderError.transport }
        return rates
    }
}

struct ExchangeRateServiceTests {
    private func makeRate(_ quote: String, _ value: String, origin: RateOrigin = .fresh, date: Date = rateDate) throws -> ExchangeRate {
        ExchangeRate(
            base: "EUR", quote: quote, rate: try decimal(value), provider: "test",
            effectiveAt: date, retrievedAt: retrieved, origin: origin
        )
    }

    @Test
    func freshRatesAreReturnedAndCached() async throws {
        let cache = InMemoryRateCache()
        let service = ExchangeRateService(
            provider: FixedProvider(rates: [try makeRate("USD", "1.0827"), try makeRate("ZAR", "18.7806")]),
            cache: cache
        )
        let rates = await service.rates(for: ["USD", "ZAR", "EUR"])
        #expect(Set(rates.map(\.quote)) == ["USD", "ZAR"])
        #expect(rates.allSatisfy { $0.origin == .fresh })
        #expect(await cache.load().count == 2)
    }

    @Test
    func aFailedRetrievalFallsBackToCachedRatesMarkedCached() async throws {
        let cache = InMemoryRateCache([try makeRate("USD", "1.0827")])
        let service = ExchangeRateService(provider: FixedProvider(rates: nil), cache: cache)
        let rates = await service.rates(for: ["USD", "ZAR"])
        #expect(rates.count == 1)
        #expect(rates.first?.quote == "USD")
        #expect(rates.first?.origin == .cached)
    }

    @Test
    func aPairTheProviderDidNotReturnComesFromTheCache() async throws {
        let cache = InMemoryRateCache([try makeRate("BWP", "15.2298")])
        let service = ExchangeRateService(
            provider: FixedProvider(rates: [try makeRate("USD", "1.0827")]), cache: cache
        )
        let rates = await service.rates(for: ["USD", "BWP"])
        #expect(rates.first { $0.quote == "USD" }?.origin == .fresh)
        #expect(rates.first { $0.quote == "BWP" }?.origin == .cached)
    }

    @Test
    func noProviderAndNoCacheGivesNoRates() async {
        let service = ExchangeRateService(provider: FixedProvider(rates: nil), cache: InMemoryRateCache())
        let rates = await service.rates(for: ["USD", "ZAR"])
        #expect(rates.isEmpty)
    }

    @Test
    func anEuroOnlyRequestNeedsNoRates() async {
        let service = ExchangeRateService(provider: FixedProvider(rates: nil), cache: InMemoryRateCache())
        #expect(await service.rates(for: ["EUR"]).isEmpty)
    }

    @Test
    func theCachedTwentyFourHourRuleAppliesToServiceRatesViaTheConverter() async throws {
        // Rates dated 3 Dec 2026 00:00 UTC, fetched earlier and now served from the cache.
        let cache = InMemoryRateCache([try makeRate("USD", "1.0827"), try makeRate("ZAR", "18.7806")])
        let service = ExchangeRateService(provider: FixedProvider(rates: nil), cache: cache)
        let rates = await service.rates(for: ["USD", "ZAR"])
        let amount = try DecimalAmount(value: "100", currencyCode: "USD")

        // Exactly 24 hours after the effective time: eligible. 100 / 1.0827 x 18.7806 = 1734.6079...
        let atLimit = CurrencyConverter.convert(
            amount, to: "ZAR", rates: rates, completedAt: rateDate.addingTimeInterval(24 * 60 * 60)
        )
        guard case .converted(let result) = atLimit.outcome else {
            Issue.record("expected a conversion at the 24 hour boundary")
            return
        }
        #expect(result.amount.canonicalValue == "1734.61")
        #expect(result.legs.count == 2)

        // One second later the cached rates are too old.
        let late = CurrencyConverter.convert(
            amount, to: "ZAR", rates: rates, completedAt: rateDate.addingTimeInterval(24 * 60 * 60 + 1)
        )
        guard case .excluded(let reason) = late.outcome else {
            Issue.record("expected an exclusion just over 24 hours")
            return
        }
        #expect(reason == .rateTooOld(from: "USD", to: "ZAR", oldestEffectiveAt: rateDate))
    }
}
