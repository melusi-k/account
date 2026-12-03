import Foundation

/// Where a rate came from at completion time (AC-027, AC-031).
enum RateOrigin: String, Codable, Sendable {
    case fresh
    case cached
}

/// One quoted pair: 1 `base` = `rate` `quote`, with provider, the provider-supplied
/// effective timestamp and the time we retrieved it (AC-031).
struct ExchangeRate: Hashable, Codable, Sendable {
    let base: String
    let quote: String
    let rate: Decimal
    let provider: String
    let effectiveAt: Date
    let retrievedAt: Date
    let origin: RateOrigin
}

/// The seam a rate provider plugs into (Stage 4 batch C implements it). The conversion
/// core never talks to the network: it only receives the rates this returns or cached ones.
protocol ExchangeRateProviding: Sendable {
    func latestRates(base: String, quotes: [String]) async throws -> [ExchangeRate]
}

/// Rounding is one constant (Stage 4 product call): half-up on the magnitude, to the
/// target currency's minor units. For a negative value this rounds half away from zero.
enum CurrencyRounding {
    static let mode: NSDecimalNumber.RoundingMode = .plain

    static func rounded(_ value: Decimal, scale: Int) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, mode)
        return output
    }
}

/// One rate applied in a conversion. `appliedRate` is the multiplier actually used, which is
/// 1 / rate when the provider quoted the opposite direction.
struct ConversionLeg: Hashable, Codable, Sendable {
    let rate: ExchangeRate
    let inverted: Bool
    let appliedRate: Decimal
}

struct ConvertedAmount: Hashable, Sendable {
    let amount: DecimalAmount
    let legs: [ConversionLeg]
}

enum ExclusionReason: Hashable, Sendable {
    case unsupportedCurrency(String)
    case noRateAvailable(from: String, to: String)
    case rateTooOld(from: String, to: String, oldestEffectiveAt: Date)
}

struct LineConversion: Hashable, Sendable {
    enum Outcome: Hashable, Sendable {
        case converted(ConvertedAmount)
        case excluded(ExclusionReason)
    }

    let original: DecimalAmount
    let outcome: Outcome
}

enum ConversionTotalStatus: Hashable, Sendable {
    /// There were no amounts to convert.
    case noAmounts
    case complete
    case partial
    /// Amounts exist but none could be converted: the total is unavailable, never zero.
    case unavailable
}

struct ConversionSummary: Hashable, Sendable {
    let targetCurrency: String
    let lines: [LineConversion]
    let total: DecimalAmount?
    let status: ConversionTotalStatus
    let includedCount: Int
    let excludedCount: Int
}

/// Pure currency conversion (BL-08a): direct pair when quoted, otherwise a EUR pivot;
/// decimal arithmetic; each line rounded to the target currency's minor units before
/// summing (AC-029); cached rates eligible only up to 24 hours after their provider
/// effective time, inclusive (AC-027).
enum CurrencyConverter {
    static let pivotCurrency = "EUR"
    static let maxCachedAge: TimeInterval = 24 * 60 * 60

    private enum LegSearch {
        case found(ConversionLeg)
        case stale(oldest: Date)
        case missing
    }

    static func convert(
        _ original: DecimalAmount,
        to target: String,
        rates: [ExchangeRate],
        completedAt: Date
    ) -> LineConversion {
        let source = original.currencyCode
        guard let scale = ISO4217.minorUnit(for: target) else {
            return LineConversion(original: original, outcome: .excluded(.unsupportedCurrency(target)))
        }
        guard ISO4217.isKnown(source) else {
            return LineConversion(original: original, outcome: .excluded(.unsupportedCurrency(source)))
        }
        if source == target {
            return LineConversion(
                original: original,
                outcome: .converted(ConvertedAmount(amount: original, legs: []))
            )
        }
        guard let value = Decimal(string: original.canonicalValue, locale: Locale(identifier: "en_US_POSIX")) else {
            return LineConversion(original: original, outcome: .excluded(.unsupportedCurrency(source)))
        }

        var sawStale: Date?
        func note(_ search: LegSearch) -> ConversionLeg? {
            switch search {
            case .found(let leg):
                return leg
            case .stale(let oldest):
                sawStale = min(sawStale ?? oldest, oldest)
                return nil
            case .missing:
                return nil
            }
        }

        var legs: [ConversionLeg]?
        if let direct = note(search(from: source, to: target, rates: rates, completedAt: completedAt)) {
            legs = [direct]
        } else if source != pivotCurrency, target != pivotCurrency,
                  let first = note(search(from: source, to: pivotCurrency, rates: rates, completedAt: completedAt)),
                  let second = note(search(from: pivotCurrency, to: target, rates: rates, completedAt: completedAt)) {
            legs = [first, second]
        }

        guard let usedLegs = legs else {
            let reason: ExclusionReason
            if let oldest = sawStale {
                reason = .rateTooOld(from: source, to: target, oldestEffectiveAt: oldest)
            } else {
                reason = .noRateAvailable(from: source, to: target)
            }
            return LineConversion(original: original, outcome: .excluded(reason))
        }

        var converted = value
        for leg in usedLegs {
            converted *= leg.appliedRate
        }
        let rounded = CurrencyRounding.rounded(converted, scale: scale)
        guard let amount = try? DecimalAmount(value: (rounded as NSDecimalNumber).stringValue, currencyCode: target) else {
            return LineConversion(original: original, outcome: .excluded(.noRateAvailable(from: source, to: target)))
        }
        return LineConversion(original: original, outcome: .converted(ConvertedAmount(amount: amount, legs: usedLegs)))
    }

    static func summarize(
        _ amounts: [DecimalAmount],
        to target: String,
        rates: [ExchangeRate],
        completedAt: Date
    ) -> ConversionSummary {
        let lines = amounts.map { convert($0, to: target, rates: rates, completedAt: completedAt) }
        var included = 0
        var sum = Decimal(0)
        for line in lines {
            if case .converted(let converted) = line.outcome,
               let value = Decimal(string: converted.amount.canonicalValue, locale: Locale(identifier: "en_US_POSIX")) {
                included += 1
                sum += value
            }
        }
        let excluded = lines.count - included
        let status: ConversionTotalStatus
        if lines.isEmpty {
            status = .noAmounts
        } else if included == 0 {
            status = .unavailable
        } else if excluded == 0 {
            status = .complete
        } else {
            status = .partial
        }
        let total: DecimalAmount?
        if included > 0 {
            total = try? DecimalAmount(value: (sum as NSDecimalNumber).stringValue, currencyCode: target)
        } else {
            total = nil
        }
        return ConversionSummary(
            targetCurrency: target,
            lines: lines,
            total: total,
            status: status,
            includedCount: included,
            excludedCount: excluded
        )
    }

    /// Looks for one usable quote between two currencies, either direction. Fresh rates are
    /// always eligible; cached rates only within `maxCachedAge` of their effective time.
    private static func search(
        from: String,
        to: String,
        rates: [ExchangeRate],
        completedAt: Date
    ) -> LegSearch {
        var best: ConversionLeg?
        var oldestStale: Date?
        for rate in rates where rate.rate > 0 {
            let forward = rate.base == from && rate.quote == to
            let backward = rate.base == to && rate.quote == from
            guard forward || backward else { continue }
            let age = completedAt.timeIntervalSince(rate.effectiveAt)
            let eligible = rate.origin == .fresh || age <= maxCachedAge
            guard eligible else {
                oldestStale = min(oldestStale ?? rate.effectiveAt, rate.effectiveAt)
                continue
            }
            let leg = ConversionLeg(
                rate: rate,
                inverted: !forward,
                appliedRate: forward ? rate.rate : Decimal(1) / rate.rate
            )
            if let current = best {
                let newer = rate.effectiveAt > current.rate.effectiveAt
                let sameTimeFresh = rate.effectiveAt == current.rate.effectiveAt
                    && rate.origin == .fresh && current.rate.origin == .cached
                if newer || sameTimeFresh { best = leg }
            } else {
                best = leg
            }
        }
        if let best { return .found(best) }
        if let oldestStale { return .stale(oldest: oldestStale) }
        return .missing
    }
}
