import Foundation

/// FIN-17 (#92): the reusable mapping and normalisation layer shared by generic CSV import and the
/// statement adapters in #210/#211. It consumes records from `CSVRecordParser`, applies a mapping the
/// user has confirmed, and produces normalised candidates for preview.
///
/// Nothing here guesses. Every convention that changes meaning (date order, decimal separator, which
/// column carries direction, the currency) is declared in the mapping. A value that does not match the
/// declared convention is reported, never reinterpreted.
///
/// This file contains no persistence and no write path: #212 owns the evidence for a safe batch commit.

/// The transaction facts a source column can supply.
enum CSVImportField: String, CaseIterable, Hashable, Sendable {
    case date
    case description
    case amount
    case debit
    case credit
    case currency
    case kind
    case category
    case note
}

/// How the file states direction and magnitude.
enum CSVAmountConvention: String, CaseIterable, Sendable {
    /// One signed amount column: a negative value is money out, a positive value is money in.
    case signedAmount
    /// Separate unsigned debit (money out) and credit (money in) columns.
    case debitAndCredit
    /// One unsigned amount column whose direction comes from the mapped or default kind.
    case unsignedAmountWithKind
}

/// The date conventions a mapping may declare. Order is explicit, so 01/02/2026 is never guessed.
enum CSVDateFormat: String, CaseIterable, Sendable {
    case isoYearMonthDay
    case yearMonthDayCompact
    case dayMonthYearSlash
    case monthDayYearSlash
    case dayMonthYearDash
    case monthDayYearDash
    /// A bank's fixed-width date: a one- or two-digit day, a three-letter month name and a
    /// four-digit year, with no separators, for example 01Mar2026.
    case dayMonthNameYear
}

/// The decimal conventions a mapping may declare.
enum CSVDecimalConvention: String, CaseIterable, Sendable {
    case dotDecimalPoint
    case commaDecimalPoint
}

enum CSVColumnMappingError: Error, Equatable {
    case negativeColumn(field: CSVImportField, column: Int)
    case columnOutOfRange(field: CSVImportField, column: Int, columnCount: Int)
    case duplicateColumn(column: Int, fields: [CSVImportField])
    case missingRequiredField(CSVImportField)
    case fieldNotUsedByAmountConvention(field: CSVImportField, convention: CSVAmountConvention)
}

/// A confirmed column mapping. Column indices are 0-based and refer to the record's field order.
struct CSVColumnMapping: Equatable, Sendable {
    var hasHeaderRow: Bool = false
    var columnByField: [CSVImportField: Int] = [:]
    var amountConvention: CSVAmountConvention = .signedAmount
    var dateFormat: CSVDateFormat = .isoYearMonthDay
    var decimalConvention: CSVDecimalConvention = .dotDecimalPoint
    /// Required by `unsignedAmountWithKind`, and used by `signedAmount` only to check the sign agrees.
    var defaultKind: TransactionKind?
    /// Proposed by the selected account, but the user must confirm it before any row is valid.
    var defaultCurrencyCode: String?
    /// Records at the top of the file that are not part of the table, such as a statement
    /// preamble. Counted before the header record is read, and never inferred from the file.
    var skipLeadingRecords: Int = 0
    /// Used for an expense or refund row whose category cell is empty, so a statement with no
    /// category column can be imported instead of leaving every expense in review.
    var defaultCategoryLabel: String?

    func column(for field: CSVImportField) -> Int? {
        columnByField[field]
    }
}

extension CSVColumnMapping {
    /// The fields a row needs before it can be read at all under this convention.
    var requiredFields: [CSVImportField] {
        switch amountConvention {
        case .signedAmount, .unsignedAmountWithKind:
            return [.date, .description, .amount]
        case .debitAndCredit:
            return [.date, .description, .debit, .credit]
        }
    }

    /// Fields that this convention does not read, so a mapping that sets them is a mistake worth
    /// refusing rather than silently ignoring.
    var unusedFields: [CSVImportField] {
        switch amountConvention {
        case .signedAmount, .unsignedAmountWithKind:
            return [.debit, .credit]
        case .debitAndCredit:
            return [.amount]
        }
    }

    func validate(columnCount: Int) throws {
        for (field, column) in columnByField {
            guard column >= 0 else {
                throw CSVColumnMappingError.negativeColumn(field: field, column: column)
            }
            guard column < columnCount else {
                throw CSVColumnMappingError.columnOutOfRange(
                    field: field,
                    column: column,
                    columnCount: columnCount
                )
            }
        }

        var fieldsByColumn: [Int: [CSVImportField]] = [:]
        for (field, column) in columnByField {
            fieldsByColumn[column, default: []].append(field)
        }
        for (column, fields) in fieldsByColumn where fields.count > 1 {
            throw CSVColumnMappingError.duplicateColumn(
                column: column,
                fields: fields.sorted { $0.rawValue < $1.rawValue }
            )
        }

        for field in requiredFields where columnByField[field] == nil {
            throw CSVColumnMappingError.missingRequiredField(field)
        }
        for field in unusedFields where columnByField[field] != nil {
            throw CSVColumnMappingError.fieldNotUsedByAmountConvention(
                field: field,
                convention: amountConvention
            )
        }
    }

    /// Deterministic header suggestions. Only known header names are proposed, every suggestion can be
    /// changed by the user, and an unknown column is left unmapped and visible rather than interpreted.
    static func suggested(headers: [String]) -> CSVColumnMapping {
        var mapping = CSVColumnMapping(hasHeaderRow: true)
        var usedColumns: Set<Int> = []

        for (index, header) in headers.enumerated() {
            guard let field = field(forHeader: header) else { continue }
            guard mapping.columnByField[field] == nil, !usedColumns.contains(index) else { continue }
            mapping.columnByField[field] = index
            usedColumns.insert(index)
        }

        if mapping.columnByField[.debit] != nil || mapping.columnByField[.credit] != nil {
            mapping.amountConvention = .debitAndCredit
        } else {
            mapping.amountConvention = .signedAmount
        }
        return mapping
    }

    private static func field(forHeader header: String) -> CSVImportField? {
        let normalised = header
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." })
            .joined(separator: " ")

        for field in CSVImportField.allCases {
            if aliases(for: field).contains(normalised) { return field }
        }
        return nil
    }

    private static func aliases(for field: CSVImportField) -> Set<String> {
        switch field {
        case .date:
            return ["date", "transaction date", "posted date", "posting date", "value date"]
        case .description:
            return ["description", "details", "narrative", "memo", "payee", "reference", "transaction description"]
        case .amount:
            return ["amount", "value", "transaction amount", "amount zar"]
        case .debit:
            return ["debit", "money out", "withdrawal", "paid out", "debits"]
        case .credit:
            return ["credit", "money in", "deposit", "paid in", "credits"]
        case .currency:
            return ["currency", "ccy", "currency code"]
        case .kind:
            return ["type", "kind", "direction", "transaction type"]
        case .category:
            return ["category", "categories"]
        case .note:
            return ["note", "notes", "comment", "comments"]
        }
    }
}

/// Parses a date cell under a declared convention. A value that does not match is `nil`, so the row
/// reports an error instead of being given a guessed date.
enum CSVDateText {
    static func civilDate(from raw: String, format: CSVDateFormat) -> CivilDate? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        switch format {
        case .isoYearMonthDay:
            return try? CivilDate(iso8601: text)
        case .yearMonthDayCompact:
            guard text.count == 8, text.allSatisfy(isDigit) else { return nil }
            guard let year = Int(text.prefix(4)) else { return nil }
            let monthStart = text.index(text.startIndex, offsetBy: 4)
            let monthEnd = text.index(monthStart, offsetBy: 2)
            guard let month = Int(text[monthStart..<monthEnd]),
                  let day = Int(text[monthEnd...]) else { return nil }
            return try? CivilDate(year: year, month: month, day: day)
        case .dayMonthYearSlash:
            return separatedDate(text, separator: "/", dayFirst: true)
        case .monthDayYearSlash:
            return separatedDate(text, separator: "/", dayFirst: false)
        case .dayMonthYearDash:
            return separatedDate(text, separator: "-", dayFirst: true)
        case .monthDayYearDash:
            return separatedDate(text, separator: "-", dayFirst: false)
        case .dayMonthNameYear:
            return dayMonthNameYear(text)
        }
    }

    /// Reads a day, a three-letter month name and a four-digit year with no separators: `01Mar2026`,
    /// `1Mar2026` or `16dec2026`. The month name is matched against a fixed table, so the result does
    /// not depend on the device locale, and an unknown name is refused rather than guessed.
    private static func dayMonthNameYear(_ text: String) -> CivilDate? {
        var characters = Array(text)
        let dayDigits = characters.prefix { isDigit($0) }
        guard dayDigits.count == 1 || dayDigits.count == 2,
              let day = Int(String(dayDigits)) else { return nil }
        characters.removeFirst(dayDigits.count)
        guard characters.count == 7 else { return nil }
        let monthName = String(characters.prefix(3))
        let yearDigits = characters.suffix(4)
        guard yearDigits.allSatisfy(isDigit), let year = Int(String(yearDigits)) else { return nil }
        guard let month = monthNumber(monthName) else { return nil }
        return try? CivilDate(year: year, month: month, day: day)
    }

    private static func monthNumber(_ name: String) -> Int? {
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return names.firstIndex(of: name.lowercased()).map { $0 + 1 }
    }

    private static func separatedDate(_ text: String, separator: Character, dayFirst: Bool) -> CivilDate? {
        let parts = text.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 2,
              parts[1].count == 2,
              parts[2].count == 4,
              parts.allSatisfy({ $0.allSatisfy(isDigit) }),
              let first = Int(parts[0]),
              let second = Int(parts[1]),
              let year = Int(parts[2]) else { return nil }
        let day = dayFirst ? first : second
        let month = dayFirst ? second : first
        return try? CivilDate(year: year, month: month, day: day)
    }

    private static func isDigit(_ character: Character) -> Bool {
        character >= "0" && character <= "9"
    }
}

/// Parses an amount cell under a declared decimal convention.
///
/// A grouping separator is accepted only where the convention allows one: the first group is one to
/// three digits and every group after it is exactly three, the same rule the app's amount field uses
/// (`CurrencyPrecision.groupsAreThousands`, shared rather than copied). Anything else - `1,2,3`,
/// `12,34`, `1,23,456`, `,500`, `500,`, `1,,000`, `1234,567` under a dot-decimal mapping - is refused
/// so the row is reported as an unreadable amount instead of being imported as a plausible, wrong
/// number. A value written in the other convention (`1.234,56` under a dot-decimal mapping) is refused
/// for the same reason.
enum CSVDecimalText {
    struct Parsed: Equatable, Sendable {
        let isNegative: Bool
        /// Unsigned decimal text in dot form, ready for `DecimalAmount`.
        let magnitude: String
    }

    static func parse(_ raw: String, convention: CSVDecimalConvention) -> Parsed? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var isNegative = false
        if text.hasPrefix("-") {
            isNegative = true
            text.removeFirst()
        } else if text.hasPrefix("+") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return nil }

        let grouping: Character = convention == .dotDecimalPoint ? "," : "."
        let decimalSeparator: Character = convention == .dotDecimalPoint ? "." : ","

        // A grouping character after the decimal separator means the value is written in the other
        // convention, so it is refused instead of being read as a different magnitude.
        let integerPart: Substring
        if let separatorIndex = text.firstIndex(of: decimalSeparator) {
            let afterSeparator = text[text.index(after: separatorIndex)...]
            if afterSeparator.contains(grouping) { return nil }
            integerPart = text[..<separatorIndex]
        } else {
            integerPart = text[...]
        }

        // The separators in the whole-number part must sit where thousands separators sit. Stripping
        // them without that check turns a malformed cell into a different, plausible amount (#433).
        if integerPart.contains(grouping),
           !CurrencyPrecision.groupsAreThousands(String(integerPart), separator: grouping) {
            return nil
        }

        let withoutGrouping = text.filter { $0 != grouping }
        var magnitude = ""
        var seenSeparator = false
        for character in withoutGrouping {
            if character == decimalSeparator {
                guard !seenSeparator else { return nil }
                seenSeparator = true
                magnitude.append(".")
            } else if character >= "0" && character <= "9" {
                magnitude.append(character)
            } else {
                return nil
            }
        }

        guard let first = magnitude.first, first != "." else { return nil }
        guard !magnitude.hasSuffix(".") else { return nil }
        return Parsed(isNegative: isNegative, magnitude: magnitude)
    }
}
