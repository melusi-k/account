import Foundation

enum CurrencyAmountError: Error, Equatable {
    case invalidNumber
    /// A single separator that could be either a thousands separator or a decimal point, where the two
    /// readings differ by a factor of a thousand (#467).
    case ambiguousSeparator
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

    /// What to tell the person when a separator could be a decimal point or a thousands separator. One
    /// string, used by every amount field, so the guidance is the same wherever an amount is typed (#467).
    static let ambiguousSeparatorGuidance = "That comma could be a thousands separator or a decimal point. Type the amount without it, or group every three digits, for example 1234567 or 1,234,567."

    /// Characters a person uses to group digits, always grouping and never a decimal point.
    static let groupingCharacters: Set<Character> = [" ", "\u{00A0}", "\u{202F}", "\u{2019}", "'"]


    /// Entered text as the plain `digits.digits` form `DecimalAmount` requires.
    ///
    /// A person types an amount the way their keyboard and their country write it: `67322,66` on a
    /// decimal pad that shows a comma, `67 322,66` with the grouping space a payslip uses, or
    /// `67,322.66` with an English grouping comma. The field took only `67322.66`, so a comma
    /// separator was refused outright and the cents could not be entered at all (#326).
    ///
    /// The separator rule is the only one that keeps both `1,234.56` and `1.234,56` right: the last
    /// of `,` and `.` is the decimal separator and the other is grouping. With a single kind present,
    /// one separator is the decimal separator unless it is a comma followed by exactly three digits,
    /// and repeated separators are grouping only when every group after them is three digits.
    /// Spaces, non-breaking spaces, narrow spaces and apostrophes are always grouping.
    ///
    /// A single comma with three digits after it is grouping only when the digits before it group the same
    /// way. `1234,567` could be 1,234,567 or 1,234.567, and the two answers differ by a factor of a
    /// thousand, so it is refused rather than guessed at (#467).
    static func normalisedDecimalText(_ text: String) -> String? {
        var body = text.filter { !groupingCharacters.contains($0) }
        guard !body.isEmpty else { return nil }

        var sign = ""
        if body.first == "-" {
            sign = "-"
            body.removeFirst()
        } else if body.first == "+" {
            body.removeFirst()
        }
        guard !body.isEmpty else { return nil }

        let commaCount = body.filter { $0 == "," }.count
        let dotCount = body.filter { $0 == "." }.count

        if commaCount > 0 && dotCount > 0 {
            let lastComma = body.range(of: ",", options: .backwards)?.lowerBound
            let lastDot = body.range(of: ".", options: .backwards)?.lowerBound
            guard let lastComma, let lastDot else { return nil }
            let commaIsDecimal = lastComma > lastDot
            body = String(body.filter { $0 != (commaIsDecimal ? "." : ",") })
            if commaIsDecimal {
                guard let index = body.lastIndex(of: ",") else { return nil }
                body = body.replacingCharacters(in: index...index, with: ".")
            }
        } else if commaCount == 1 && dotCount == 0 {
            let parts = body.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[1].isEmpty else { return nil }
            if parts[1].count == 3 {
                // Three digits after the comma is grouping only when the digits before it are a valid
                // group. Otherwise the text is ambiguous and is refused instead of being read as a
                // different amount (#467).
                guard groupsAreThousands(body, separator: ",") else { return nil }
                body = String(body.filter { $0 != "," })
            } else {
                body = body.replacingOccurrences(of: ",", with: ".")
            }
        } else if commaCount > 1 && dotCount == 0 {
            guard groupsAreThousands(body, separator: ",") else { return nil }
            body = String(body.filter { $0 != "," })
        } else if dotCount > 1 && commaCount == 0 {
            guard groupsAreThousands(body, separator: ".") else { return nil }
            body = String(body.filter { $0 != "." })
        }

        guard !body.isEmpty,
              body.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        return sign + body
    }

    /// The digits either side of a single comma that could be either a thousands separator or a decimal
    /// point, or nil when it can only be one of them (#467).
    ///
    /// `1234,567` and `12345,678` are both readings at once: 1,234,567 and 1,234.567 differ by a factor of
    /// a thousand. `1,234` is not ambiguous because the digits before the comma group correctly, and
    /// `,500` is not ambiguous because there is nothing before the comma to group - that is simply wrong.
    static func ambiguousSeparatorGroups(_ text: String) -> (whole: String, fraction: String)? {
        let body = text.filter { !groupingCharacters.contains($0) }
        guard body.filter({ $0 == "," }).count == 1, !body.contains(".") else { return nil }
        let parts = body.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 3, parts[0].count > 3 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    /// True when every group after the first separator is exactly three digits, which is what makes
    /// a repeated separator grouping rather than a typo.
    ///
    /// Shared with the CSV importer (#433) so the grouping rule exists once in the app: the amount
    /// field and an imported amount cell accept a separator in the same positions and refuse it
    /// everywhere else.
    static func groupsAreThousands(_ body: String, separator: Character) -> Bool {
        let parts = body.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[0].isEmpty, (1...3).contains(parts[0].count) else { return false }
        return parts.dropFirst().allSatisfy { $0.count == 3 && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// Validates entered amount text and returns the canonical amount. Blank text is
    /// handled by the caller (blank means absent); an explicit "0" stays an explicit zero.
    static func validate(_ text: String, currencyCode: String) -> Result<DecimalAmount, CurrencyAmountError> {
        guard let allowed = minorUnits[currencyCode] else {
            return .failure(.unsupportedCurrency(currencyCode))
        }
        // Refused before parsing so the person is told what to type, rather than being handed the
        // generic "enter it as a number" line for a separator that looks reasonable (#467).
        if ambiguousSeparatorGroups(text) != nil {
            return .failure(.ambiguousSeparator)
        }
        guard let normalised = normalisedDecimalText(text) else {
            return .failure(.invalidNumber)
        }
        let amount: DecimalAmount
        do {
            amount = try DecimalAmount(value: normalised, currencyCode: currencyCode)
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
