import Foundation

enum RateProviderError: Error, Equatable {
    case unsupportedBase(String)
    case unavailable(statusCode: Int)
    case transport
    case malformedResponse
    case noRates
}

/// Network seam so the adapter is tested without the network.
protocol HTTPFetching: Sendable {
    func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int)
}

struct URLSessionHTTPFetcher: HTTPFetching {
    func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RateProviderError.malformedResponse }
        return (data, http.statusCode)
    }
}

/// Which Frankfurter route to use (Stage 4 product call, checked live on 3 December 2026;
/// see docs/RATE-PROVIDER-FRANKFURTER.md).
enum FrankfurterScope: Hashable, Sendable {
    /// The official ECB euro reference rates (about 30 currencies). Free reuse with the
    /// source quoted and the figures unmodified.
    case ecbOnly
    /// Frankfurter's blended daily rate across central banks (wider coverage). It is
    /// Frankfurter's own calculation, not an official rate, and is labelled that way.
    case blended

    var providerLabel: String {
        switch self {
        case .ecbOnly: return "European Central Bank (via Frankfurter)"
        case .blended: return "Frankfurter blended rate (not an official rate)"
        }
    }
}

enum RateAttribution {
    /// The ECB's reuse condition: quote the source wherever its rates are shown.
    static let ecb = "Source: ECB statistics."
}

/// Frankfurter v2 adapter (BL-08b). Requests carry only currency codes: no account data,
/// no identifiers. The rate date is a calendar date, so the effective timestamp is that
/// date at 00:00 UTC, which never makes a rate look newer than it is.
struct FrankfurterRateProvider: ExchangeRateProviding {
    static let host = "api.frankfurter.dev"

    let scope: FrankfurterScope
    let fetcher: any HTTPFetching
    let now: @Sendable () -> Date

    init(
        scope: FrankfurterScope = .ecbOnly,
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.scope = scope
        self.fetcher = fetcher
        self.now = now
    }

    func requestURL(base: String, quotes: [String]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.host
        var items: [URLQueryItem] = []
        switch scope {
        case .ecbOnly:
            components.path = "/v2/providers/ecb/rates"
        case .blended:
            components.path = "/v2/rates"
            items.append(URLQueryItem(name: "base", value: base))
        }
        if !quotes.isEmpty {
            items.append(URLQueryItem(name: "quotes", value: quotes.sorted().joined(separator: ",")))
        }
        components.queryItems = items.isEmpty ? nil : items
        return components.url
    }

    func latestRates(base: String, quotes: [String]) async throws -> [ExchangeRate] {
        if scope == .ecbOnly, base != "EUR" {
            throw RateProviderError.unsupportedBase(base)
        }
        guard let url = requestURL(base: base, quotes: quotes) else {
            throw RateProviderError.malformedResponse
        }
        let result: (data: Data, statusCode: Int)
        do {
            result = try await fetcher.fetch(url)
        } catch let error as RateProviderError {
            throw error
        } catch {
            throw RateProviderError.transport
        }
        guard (200...299).contains(result.statusCode) else {
            throw RateProviderError.unavailable(statusCode: result.statusCode)
        }
        return try Self.parse(result.data, base: base, retrievedAt: now(), provider: scope.providerLabel)
    }

    private struct Row: Decodable {
        let date: String
        let base: String
        let quote: String
        /// The rate as the provider wrote it, decoded straight into a `Decimal`. A rate is money the
        /// moment it is applied, so it never passes through a binary float (AGENTS.md).
        let rate: Decimal
    }

    static func parse(_ data: Data, base: String, retrievedAt: Date, provider: String) throws -> [ExchangeRate] {
        let rows: [Row]
        do {
            rows = try JSONDecoder().decode([Row].self, from: data)
        } catch {
            throw RateProviderError.malformedResponse
        }
        var rates: [ExchangeRate] = []
        for row in rows {
            guard row.base == base, row.quote != row.base, ISO4217.isKnown(row.quote),
                  !row.rate.isNaN, row.rate > 0,
                  let effective = effectiveDate(row.date) else { continue }
            rates.append(
                ExchangeRate(
                    base: row.base,
                    quote: row.quote,
                    rate: row.rate,
                    provider: provider,
                    effectiveAt: effective,
                    retrievedAt: retrievedAt,
                    origin: .fresh
                )
            )
        }
        guard !rates.isEmpty else { throw RateProviderError.noRates }
        return rates
    }

    /// "yyyy-MM-dd" as 00:00 UTC.
    static func effectiveDate(_ text: String) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let zone = TimeZone(secondsFromGMT: 0) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(
            timeZone: zone, year: year, month: month, day: day, hour: 0, minute: 0, second: 0
        )
        guard let date = calendar.date(from: components) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }
}
