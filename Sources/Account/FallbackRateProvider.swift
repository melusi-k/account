import Foundation

/// ECB first, blended fallback only for the currencies the first route does not have
/// (Stage 4 product call). Each rate keeps its own provider label, so a blended rate is
/// never shown as an official one.
struct FallbackRateProvider: ExchangeRateProviding {
    let primary: any ExchangeRateProviding
    let fallback: any ExchangeRateProviding

    func latestRates(base: String, quotes: [String]) async throws -> [ExchangeRate] {
        var result: [ExchangeRate] = []
        var primaryError: (any Error)?
        do {
            result = try await primary.latestRates(base: base, quotes: quotes)
        } catch {
            primaryError = error
        }
        let covered = Set(result.map(\.quote))
        let missing = quotes.filter { !covered.contains($0) }
        if !missing.isEmpty, let extra = try? await fallback.latestRates(base: base, quotes: missing) {
            result += extra.filter { missing.contains($0.quote) }
        }
        guard !result.isEmpty else {
            throw primaryError ?? RateProviderError.noRates
        }
        return result
    }
}

extension ExchangeRate {
    /// The wording a screen must show next to this rate: the ECB attribution for ECB
    /// rates, an explicit "not an official rate" for anything else.
    var attributionText: String {
        provider == FrankfurterScope.ecbOnly.providerLabel
            ? RateAttribution.ecb
            : "Not an official rate."
    }
}
