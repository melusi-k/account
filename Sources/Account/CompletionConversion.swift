import Foundation

/// Frozen evidence for one converted or excluded line (AC-031, Decision 98). Rates are kept
/// as exact decimal text, never floating point.
struct ConversionEvidence: Codable, Equatable, Sendable {
    struct Leg: Codable, Equatable, Sendable {
        let base: String
        let quote: String
        let rate: String
        let inverted: Bool
        let appliedRate: String
        let provider: String
        let effectiveAt: Date
        let retrievedAt: Date
        /// "fresh" or "cached" (AC-027).
        let origin: String
    }

    /// "converted" or "excluded".
    let status: String
    let legs: [Leg]
    /// Plain wording of why a line was excluded; nil when converted.
    let exclusionReason: String?
}

/// The frozen result for a whole completed account, stored on the snapshot (AC-028, AC-031).
struct CompletionConversionSummary: Codable, Equatable, Sendable {
    struct Exclusion: Codable, Equatable, Sendable {
        let commitmentName: String
        let amount: String
        let currencyCode: String
        let reason: String
    }

    /// "complete", "partial", "unavailable" or "noAmounts".
    let status: String
    let targetCurrency: String
    /// Sum of the rounded converted lines; nil when nothing converted (never zero).
    let total: String?
    let includedCount: Int
    let excludedCount: Int
    let exclusions: [Exclusion]
}

/// What completion needs to freeze conversions: the target (primary) currency and the rates
/// gathered for this completion. The rates are gathered before the store transaction, so the
/// store itself never touches the network.
enum CompletionConversion {
    struct Input: Sendable {
        let targetCurrency: String
        let rates: [ExchangeRate]
    }

    struct LineResult: Equatable, Sendable {
        let convertedCanonical: String?
        let targetCurrency: String
        let evidenceJSON: String
    }

    struct Plan: Equatable, Sendable {
        /// Keyed by commitment ID; entries without an amount have no line.
        let lines: [UUID: LineResult]
        let summary: CompletionConversionSummary
        let summaryJSON: String
    }

    /// The currencies that need a rate: every source currency other than the target.
    static func currenciesNeedingRates(entries: [WalkthroughEntry], target: String) -> Set<String> {
        Set(entries.compactMap { $0.amountCanonical == nil ? nil : $0.currencyCode }.filter { $0 != target })
    }

    static func plan(
        entries: [WalkthroughEntry],
        input: Input,
        completedAt: Date
    ) throws -> Plan {
        let target = input.targetCurrency
        var lines: [UUID: LineResult] = [:]
        var exclusions: [CompletionConversionSummary.Exclusion] = []
        var included = 0
        var sum = Decimal(0)
        let posix = Locale(identifier: "en_US_POSIX")

        for entry in entries {
            guard let amountText = entry.amountCanonical, let code = entry.currencyCode else { continue }
            let outcome: LineConversion.Outcome
            if let original = try? DecimalAmount(value: amountText, currencyCode: code) {
                outcome = CurrencyConverter.convert(
                    original,
                    to: target,
                    rates: input.rates,
                    completedAt: completedAt
                ).outcome
            } else {
                outcome = .excluded(.unsupportedCurrency(code))
            }

            switch outcome {
            case .converted(let result):
                if let value = Decimal(string: result.amount.canonicalValue, locale: posix) {
                    sum += value
                    included += 1
                }
                let evidence = ConversionEvidence(
                    status: "converted",
                    legs: result.legs.map(Self.leg),
                    exclusionReason: nil
                )
                lines[entry.commitmentID] = LineResult(
                    convertedCanonical: result.amount.canonicalValue,
                    targetCurrency: target,
                    evidenceJSON: try encode(evidence)
                )
            case .excluded(let reason):
                let text = reasonText(reason)
                exclusions.append(.init(
                    commitmentName: entry.name,
                    amount: amountText,
                    currencyCode: code,
                    reason: text
                ))
                lines[entry.commitmentID] = LineResult(
                    convertedCanonical: nil,
                    targetCurrency: target,
                    evidenceJSON: try encode(ConversionEvidence(status: "excluded", legs: [], exclusionReason: text))
                )
            }
        }

        let excluded = exclusions.count
        let status: String
        if included + excluded == 0 {
            status = "noAmounts"
        } else if included == 0 {
            status = "unavailable"
        } else if excluded == 0 {
            status = "complete"
        } else {
            status = "partial"
        }
        let total: String? = included > 0 ? (sum as NSDecimalNumber).stringValue : nil
        let summary = CompletionConversionSummary(
            status: status,
            targetCurrency: target,
            total: total,
            includedCount: included,
            excludedCount: excluded,
            exclusions: exclusions
        )
        return Plan(lines: lines, summary: summary, summaryJSON: try encode(summary))
    }

    static func decodeSummary(_ json: String?) -> CompletionConversionSummary? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? decoder.decode(CompletionConversionSummary.self, from: data)
    }

    static func decodeEvidence(_ json: String?) -> ConversionEvidence? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? decoder.decode(ConversionEvidence.self, from: data)
    }

    static func reasonText(_ reason: ExclusionReason) -> String {
        switch reason {
        case .unsupportedCurrency(let code):
            return "Currency \(code) is not supported for conversion."
        case .noRateAvailable(let from, let to):
            return "No exchange rate was available from \(from) to \(to)."
        case .rateTooOld(let from, let to, _):
            return "The only rate from \(from) to \(to) was more than 24 hours old, so it was not used."
        }
    }

    private static func leg(_ leg: ConversionLeg) -> ConversionEvidence.Leg {
        ConversionEvidence.Leg(
            base: leg.rate.base,
            quote: leg.rate.quote,
            rate: (leg.rate.rate as NSDecimalNumber).stringValue,
            inverted: leg.inverted,
            appliedRate: (leg.appliedRate as NSDecimalNumber).stringValue,
            provider: leg.rate.provider,
            effectiveAt: leg.rate.effectiveAt,
            retrievedAt: leg.rate.retrievedAt,
            origin: leg.rate.origin.rawValue
        )
    }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Gathers the rates for one completion and persists the last good ones, so a failed fresh
/// retrieval can fall back to a cached rate that is at most 24 hours old (AC-027). Only
/// currency codes leave the device.
struct UserDefaultsRateCache: RateCacheStoring {
    static let key = "exchangeRateCache"

    func load() async -> [ExchangeRate] {
        guard let data = UserDefaults.standard.data(forKey: Self.key) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ExchangeRate].self, from: data)) ?? []
    }

    func save(_ rates: [ExchangeRate]) async {
        var latest: [String: ExchangeRate] = [:]
        for rate in await load() + rates {
            let pair = rate.base + rate.quote
            if let current = latest[pair], current.effectiveAt >= rate.effectiveAt { continue }
            latest[pair] = rate
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(Array(latest.values)) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

enum CompletionConversionLoader {
    /// ECB first, blended fallback for currencies ECB lacks (Stage 4 product call).
    static let live = ExchangeRateService(
        provider: FallbackRateProvider(
            primary: FrankfurterRateProvider(scope: .ecbOnly),
            fallback: FrankfurterRateProvider(scope: .blended)
        ),
        cache: UserDefaultsRateCache()
    )

    /// The conversion input for a completion, or nil when no primary currency is set. No
    /// network call happens when every amount is already in the primary currency.
    static func input(
        entries: [WalkthroughEntry],
        service: ExchangeRateService = live
    ) async -> CompletionConversion.Input? {
        guard let target = UserDefaults.standard.string(forKey: FirstLaunchSetup.primaryCurrencyCodeKey),
              CurrencyPrecision.minorUnit(for: target) != nil else { return nil }
        let needed = CompletionConversion.currenciesNeedingRates(entries: entries, target: target)
        let rates = needed.isEmpty ? [] : await service.rates(for: needed.union([target]))
        return CompletionConversion.Input(targetCurrency: target, rates: rates)
    }
}
