import Foundation

/// Where the last good rates are kept so a failed fresh retrieval can fall back to them.
/// Persistent storage arrives with the completion snapshot; this is the seam.
protocol RateCacheStoring: Sendable {
    func load() async -> [ExchangeRate]
    func save(_ rates: [ExchangeRate]) async
}

actor InMemoryRateCache: RateCacheStoring {
    private var stored: [ExchangeRate] = []

    init(_ initial: [ExchangeRate] = []) {
        stored = initial
    }

    func load() async -> [ExchangeRate] { stored }

    /// Keeps the newest rate per pair.
    func save(_ rates: [ExchangeRate]) async {
        var latest: [String: ExchangeRate] = [:]
        for rate in stored + rates {
            let key = rate.base + rate.quote
            if let current = latest[key], current.effectiveAt >= rate.effectiveAt { continue }
            latest[key] = rate
        }
        stored = Array(latest.values)
    }
}

/// Fresh retrieval at completion, with cached fallback (AC-027). It only gathers rates: the
/// 24-hour rule is applied by `CurrencyConverter`, so a stale cached rate is returned here
/// and excluded there with a reason.
actor ExchangeRateService {
    private let provider: any ExchangeRateProviding
    private let cache: any RateCacheStoring

    init(provider: any ExchangeRateProviding, cache: any RateCacheStoring) {
        self.provider = provider
        self.cache = cache
    }

    /// Rates against EUR for every non-EUR code in `currencyCodes`. A fresh rate wins; a pair
    /// the provider did not return, or every pair when retrieval fails, comes from the cache
    /// and is marked cached. Never throws: an empty result means no usable rate at all.
    func rates(for currencyCodes: Set<String>) async -> [ExchangeRate] {
        let pivot = CurrencyConverter.pivotCurrency
        let quotes = currencyCodes.filter { $0 != pivot && ISO4217.isKnown($0) }.sorted()
        guard !quotes.isEmpty else { return [] }

        var fresh: [ExchangeRate] = []
        if let fetched = try? await provider.latestRates(base: pivot, quotes: quotes) {
            fresh = fetched.filter { quotes.contains($0.quote) }
            if !fresh.isEmpty { await cache.save(fresh) }
        }
        let freshQuotes = Set(fresh.map(\.quote))
        let cached = await cache.load()
            .filter { quotes.contains($0.quote) && !freshQuotes.contains($0.quote) }
            .map {
                ExchangeRate(
                    base: $0.base, quote: $0.quote, rate: $0.rate, provider: $0.provider,
                    effectiveAt: $0.effectiveAt, retrievedAt: $0.retrievedAt, origin: .cached
                )
            }
        return fresh + cached
    }
}
