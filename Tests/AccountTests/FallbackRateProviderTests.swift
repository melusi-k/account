import Foundation
import Testing
@testable import Account

private actor CallLog {
    private(set) var quoteRequests: [[String]] = []
    func record(_ quotes: [String]) { quoteRequests.append(quotes) }
}

private struct ScriptedProvider: ExchangeRateProviding {
    let label: String
    let available: [String: String]
    let fails: Bool
    let log = CallLog()

    func latestRates(base: String, quotes: [String]) async throws -> [ExchangeRate] {
        await log.record(quotes)
        if fails { throw RateProviderError.transport }
        let date = Date(timeIntervalSince1970: 1_796_256_000)
        return quotes.compactMap { quote in
            guard let text = available[quote], let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
                return nil
            }
            return ExchangeRate(
                base: base, quote: quote, rate: value, provider: label,
                effectiveAt: date, retrievedAt: date, origin: .fresh
            )
        }
    }
}

struct FallbackRateProviderTests {
    private let official = FrankfurterScope.ecbOnly.providerLabel
    private let blended = FrankfurterScope.blended.providerLabel

    @Test
    func theFallbackIsOnlyAskedForWhatTheFirstRouteLacks() async throws {
        let primary = ScriptedProvider(label: official, available: ["USD": "1.0827", "ZAR": "18.7806"], fails: false)
        let fallback = ScriptedProvider(label: blended, available: ["BWP": "15.2298"], fails: false)
        let provider = FallbackRateProvider(primary: primary, fallback: fallback)
        let rates = try await provider.latestRates(base: "EUR", quotes: ["USD", "ZAR", "BWP"])
        #expect(Set(rates.map(\.quote)) == ["USD", "ZAR", "BWP"])
        #expect(rates.first { $0.quote == "USD" }?.provider == official)
        #expect(rates.first { $0.quote == "BWP" }?.provider == blended)
        #expect(await fallback.log.quoteRequests == [["BWP"]])
    }

    @Test
    func theFallbackIsNotCalledWhenTheFirstRouteCoversEverything() async throws {
        let primary = ScriptedProvider(label: official, available: ["USD": "1.0827"], fails: false)
        let fallback = ScriptedProvider(label: blended, available: ["USD": "1.1"], fails: false)
        let provider = FallbackRateProvider(primary: primary, fallback: fallback)
        let rates = try await provider.latestRates(base: "EUR", quotes: ["USD"])
        #expect(rates.count == 1)
        #expect(rates.first?.provider == official)
        #expect(await fallback.log.quoteRequests.isEmpty)
    }

    @Test
    func whenTheFirstRouteFailsEverythingComesFromTheFallback() async throws {
        let primary = ScriptedProvider(label: official, available: [:], fails: true)
        let fallback = ScriptedProvider(label: blended, available: ["USD": "1.1", "BWP": "15.2"], fails: false)
        let provider = FallbackRateProvider(primary: primary, fallback: fallback)
        let rates = try await provider.latestRates(base: "EUR", quotes: ["USD", "BWP"])
        #expect(rates.allSatisfy { $0.provider == blended })
        #expect(rates.count == 2)
    }

    @Test
    func bothFailingThrowsTheFirstRoutesError() async {
        let primary = ScriptedProvider(label: official, available: [:], fails: true)
        let fallback = ScriptedProvider(label: blended, available: [:], fails: true)
        let provider = FallbackRateProvider(primary: primary, fallback: fallback)
        await #expect(throws: RateProviderError.transport) {
            _ = try await provider.latestRates(base: "EUR", quotes: ["USD"])
        }
    }

    @Test
    func nothingFromEitherRouteThrowsNoRates() async {
        let primary = ScriptedProvider(label: official, available: [:], fails: false)
        let fallback = ScriptedProvider(label: blended, available: [:], fails: false)
        let provider = FallbackRateProvider(primary: primary, fallback: fallback)
        await #expect(throws: RateProviderError.noRates) {
            _ = try await provider.latestRates(base: "EUR", quotes: ["USD"])
        }
    }

    @Test
    func attributionNamesTheEcbOrSaysNotOfficial() async throws {
        let primary = ScriptedProvider(label: official, available: ["USD": "1.0827"], fails: false)
        let fallback = ScriptedProvider(label: blended, available: ["BWP": "15.2298"], fails: false)
        let rates = try await FallbackRateProvider(primary: primary, fallback: fallback)
            .latestRates(base: "EUR", quotes: ["USD", "BWP"])
        #expect(rates.first { $0.quote == "USD" }?.attributionText == "Source: ECB statistics.")
        #expect(rates.first { $0.quote == "BWP" }?.attributionText == "Not an official rate.")
    }
}
