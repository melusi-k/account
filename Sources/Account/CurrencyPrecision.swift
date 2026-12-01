import Foundation

enum CurrencyAmountError: Error, Equatable {
    case invalidNumber
    case unsupportedCurrency(String)
    case tooManyFractionDigits(currencyCode: String, allowed: Int)
}

/// ISO 4217 minor-unit metadata used to validate entered amounts (AC-009, Decision 1).
/// The table is explicit so validation never assumes every currency uses two decimals.
/// Only listed codes are offered for selection; an unlisted code is rejected rather
/// than silently assigned a precision.
enum CurrencyPrecision {
    static let minorUnits: [String: Int] = [
        "AED": 2, "ARS": 2, "AUD": 2, "BHD": 3, "BWP": 2, "BRL": 2, "CAD": 2,
        "CHF": 2, "CLP": 0, "CNY": 2, "COP": 2, "CZK": 2, "DKK": 2, "DZD": 2,
        "EGP": 2, "EUR": 2, "GBP": 2, "GHS": 2, "HKD": 2, "HUF": 2, "IDR": 2,
        "ILS": 2, "INR": 2, "ISK": 0, "JOD": 3, "JPY": 0, "KES": 2, "KRW": 0,
        "KWD": 3, "LSL": 2, "MAD": 2, "MUR": 2, "MXN": 2, "MYR": 2, "MZN": 2,
        "NAD": 2, "NGN": 2, "NOK": 2, "NZD": 2, "OMR": 3, "PEN": 2, "PHP": 2,
        "PLN": 2, "PYG": 0, "RUB": 2, "RWF": 0, "SAR": 2, "SEK": 2, "SGD": 2,
        "SZL": 2, "THB": 2, "TND": 3, "TRY": 2, "TWD": 2, "TZS": 2, "UGX": 0,
        "USD": 2, "UYU": 2, "VND": 0, "XAF": 0, "XOF": 0, "ZAR": 2, "ZMW": 2
    ]

    static var supportedCodes: [String] {
        minorUnits.keys.sorted()
    }

    static func minorUnit(for currencyCode: String) -> Int? {
        minorUnits[currencyCode]
    }

    /// Validates entered amount text and returns the canonical amount. Blank text is
    /// handled by the caller (blank means absent); an explicit "0" stays an explicit zero.
    static func validate(_ text: String, currencyCode: String) -> Result<DecimalAmount, CurrencyAmountError> {
        guard let allowed = minorUnits[currencyCode] else {
            return .failure(.unsupportedCurrency(currencyCode))
        }
        let amount: DecimalAmount
        do {
            amount = try DecimalAmount(value: text, currencyCode: currencyCode)
        } catch {
            return .failure(.invalidNumber)
        }
        let fraction = amount.canonicalValue.split(separator: ".", omittingEmptySubsequences: false)
        let fractionDigits = fraction.count == 2 ? fraction[1].count : 0
        if fractionDigits > allowed {
            return .failure(.tooManyFractionDigits(currencyCode: currencyCode, allowed: allowed))
        }
        return .success(amount)
    }
}
