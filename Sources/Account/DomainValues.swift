import Foundation

enum DomainValueError: Error, Equatable {
    case invalidCivilDate
    case invalidDecimal
    case invalidCurrencyCode
}

/// A Gregorian calendar date without a time or UTC offset.
struct CivilDate: Codable, Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) throws {
        guard (1...9999).contains(year),
              (1...12).contains(month),
              (1...Self.daysInMonth(month: month, year: year)).contains(day) else {
            throw DomainValueError.invalidCivilDate
        }
        self.year = year
        self.month = month
        self.day = day
    }

    init(iso8601: String) throws {
        let parts = iso8601.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            throw DomainValueError.invalidCivilDate
        }
        try self.init(year: year, month: month, day: day)
    }

    var iso8601: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func < (lhs: CivilDate, rhs: CivilDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private static func daysInMonth(month: Int, year: Int) -> Int {
        switch month {
        case 2:
            return isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        year.isMultiple(of: 400) || (year.isMultiple(of: 4) && !year.isMultiple(of: 100))
    }
}

/// Exact decimal text paired with its original ISO 4217 currency code.
struct DecimalAmount: Codable, Hashable, Sendable {
    let canonicalValue: String
    let currencyCode: String

    init(value: String, currencyCode: String) throws {
        guard currencyCode.utf8.count == 3,
              currencyCode.utf8.allSatisfy({ (65...90).contains($0) }) else {
            throw DomainValueError.invalidCurrencyCode
        }

        guard Self.matchesDecimalGrammar(value) else {
            throw DomainValueError.invalidDecimal
        }

        let isNegative = value.first == "-"
        let unsigned = isNegative ? String(value.dropFirst()) : value
        let components = unsigned.split(separator: ".", omittingEmptySubsequences: false)
        let integer = String(components[0]).drop { $0 == "0" }
        let normalizedInteger = integer.isEmpty ? "0" : String(integer)
        var fraction = components.count == 2 ? String(components[1]) : ""
        while fraction.last == "0" { fraction.removeLast() }

        let isZero = normalizedInteger == "0" && fraction.isEmpty
        let sign = isNegative && !isZero ? "-" : ""
        let normalized = fraction.isEmpty
            ? "\(sign)\(normalizedInteger)"
            : "\(sign)\(normalizedInteger).\(fraction)"

        guard Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) != nil else {
            throw DomainValueError.invalidDecimal
        }

        self.canonicalValue = normalized
        self.currencyCode = currencyCode
    }

    private static func matchesDecimalGrammar(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        let unsigned = value.first == "-" ? String(value.dropFirst()) : value
        guard !unsigned.isEmpty else { return false }
        let parts = unsigned.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2,
              !parts[0].isEmpty,
              parts[0].allSatisfy(\.isNumber),
              parts[0].allSatisfy({ $0.isASCII }),
              (parts.count == 1 || (!parts[1].isEmpty && parts[1].allSatisfy(\.isNumber) && parts[1].allSatisfy({ $0.isASCII }))) else {
            return false
        }
        return true
    }

    var decimalValue: Decimal {
        Decimal(string: canonicalValue, locale: Locale(identifier: "en_US_POSIX"))!
    }
}

enum CommitmentKind: String, Codable, CaseIterable, Sendable {
    case onceOff
    case recurring
}

enum RecurrenceFrequency: String, Codable, CaseIterable, Sendable {
    case weekly
    case fortnightly
    case monthly
    case yearly
}

enum AccountAnswer: String, Codable, CaseIterable, Sendable {
    case kept
    case notKept
    case partlyKept
}
