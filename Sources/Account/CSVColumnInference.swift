import Foundation

/// What the importer can work out about a file by itself, and what it still has to ask.
///
/// The order is deliberate: read the header names first, then the values in each column. A field is
/// only inferred when the file supports it. Everything left over comes back as a question, so the
/// screen asks instead of guessing, and every inference is a mapping the person can still change.
/// One column as the importer read it: what it decided, and the evidence it decided from.
struct CSVColumnFinding: Equatable, Sendable, Identifiable {
    let column: Int
    let field: CSVImportField?
    let detail: String

    var id: Int { column }
    var title: String { "Column \(column + 1)" }
}

struct CSVInference: Equatable, Sendable {
    var mapping: CSVColumnMapping
    /// Fields the file left genuinely uncertain, in the order they matter.
    var questions: [CSVImportField]
    /// One short line per question, so the screen can say what it could not tell.
    var notes: [CSVImportField: String]
    /// Every column, in order, with what was found in it.
    var findings: [CSVColumnFinding]

    /// True when every field the amount convention requires is mapped and nothing is in question.
    var isComplete: Bool {
        questions.isEmpty && mapping.requiredFields.allSatisfy { mapping.columnByField[$0] != nil }
    }
}

enum CSVColumnInference {
    /// A column has to read as its field in this share of its filled cells before it is chosen.
    private static let agreement = 0.8
    private static let tolerance: Decimal = 0.005
    private static let currencyCodes: Set<String> = [
        "ZAR", "USD", "EUR", "GBP", "NGN", "KES", "GHS", "AUD", "CAD", "JPY", "CHF", "INR"
    ]

    static func infer(_ records: [CSVParsedRecord]) -> CSVInference {
        var mapping = CSVColumnMapping()
        var questions: [CSVImportField] = []
        var notes: [CSVImportField: String] = [:]

        guard let first = records.first else {
            return CSVInference(mapping: mapping, questions: [.date, .description, .amount], notes: notes, findings: [])
        }

        // 1. Header names first: they are the file's own statement about its columns.
        let byName = CSVColumnMapping.suggested(headers: first.fields)
        let hasHeaderRow = byName.columnByField.count >= 2
        mapping.hasHeaderRow = hasHeaderRow
        if hasHeaderRow {
            mapping.columnByField = byName.columnByField
            mapping.amountConvention = byName.amountConvention
        }

        // 2. Where the table starts, when no header names it. This is a suggestion the person can
        //    change; the skip count stays visible on the screen rather than being applied quietly.
        let skip = hasHeaderRow ? 0 : detectedTableStart(records)
        mapping.skipLeadingRecords = skip

        let table = records.dropFirst(skip + (hasHeaderRow ? 1 : 0))
        let columnCount = table.map(\.fields.count).max() ?? 0
        guard columnCount > 0, !table.isEmpty else {
            questions.append(contentsOf: mapping.requiredFields.filter { mapping.columnByField[$0] == nil })
            return CSVInference(mapping: mapping, questions: questions, notes: notes, findings: [])
        }

        // 1b. A header name is the file's claim about a column, not proof of what it holds. A bank
        //     statement's "Type" column says "Card purchase", not income or expense, and a column
        //     headed "Amount" can hold a time. Every field whose values can be checked is checked
        //     before it is trusted: a column that does not read as the field its header claims is left
        //     unmapped, so the steps below find the real column by its values or ask, instead of
        //     flagging every row for a fault the file does not have.
        if hasHeaderRow {
            for field in [CSVImportField.date, .amount, .debit, .credit, .currency, .kind] {
                guard let column = mapping.columnByField[field],
                      !columnReads(as: field, table: table, column: column) else { continue }
                mapping.columnByField[field] = nil
            }
        }

        // 3. Dates: the column, then the format that column actually agrees with.
        if let dateColumn = mapping.columnByField[.date] {
            if let format = inferredDateFormat(table: table, column: dateColumn) {
                mapping.dateFormat = format
            } else {
                questions.append(.date)
                notes[.date] = "The date column does not read in any supported format."
            }
        } else if let found = inferredDateColumn(table: table, columnCount: columnCount) {
            mapping.columnByField[.date] = found.column
            mapping.dateFormat = found.format
        } else {
            questions.append(.date)
            notes[.date] = "No column reads as a date in any supported format."
        }

        // 4. Amounts, per the convention the headers chose or a signed column.
        if mapping.amountConvention == .debitAndCredit {
            for field in [CSVImportField.debit, .credit] where mapping.columnByField[field] == nil {
                questions.append(field)
                notes[field] = "The file has no \(field.rawValue) column that reads as an amount."
            }
        } else if mapping.columnByField[.amount] == nil {
            let used = Set(mapping.columnByField.values)
            switch inferredAmount(table: table, columnCount: columnCount, excluding: used) {
            case .column(let column):
                mapping.columnByField[.amount] = column
            case .ambiguous:
                questions.append(.amount)
                notes[.amount] = "Two columns read as numbers and neither is a running balance of the other."
            case .none:
                questions.append(.amount)
                notes[.amount] = "No column reads as an amount."
            }
        }

        // 5. Descriptions: the column that is mostly words, not numbers or dates.
        if mapping.columnByField[.description] == nil {
            if let column = inferredTextColumn(table: table, columnCount: columnCount, mapping: mapping) {
                mapping.columnByField[.description] = column
            } else {
                questions.append(.description)
                notes[.description] = "No column reads as a description."
            }
        }

        // 6. Currency, when the file states one.
        if mapping.columnByField[.currency] == nil,
           let column = inferredCurrencyColumn(table: table, columnCount: columnCount, mapping: mapping) {
            mapping.columnByField[.currency] = column
        }

        // 7. Direction. A column of positive amounts with no type column does not say which way the
        //    money moved, and reading it as income would be a guess with consequences.
        if mapping.columnByField[.kind] == nil,
           let amountColumn = mapping.columnByField[.amount],
           !hasBothSigns(table: table, column: amountColumn) {
            questions.append(.kind)
            notes[.kind] = "Every amount in this column is positive, so the file does not say which way the money moved."
        }

        return CSVInference(
            mapping: mapping,
            questions: questions,
            notes: notes,
            findings: findings(table: table, columnCount: columnCount, mapping: mapping)
        )
    }

    // MARK: - What was found in each column

    private static func findings(
        table: ArraySlice<CSVParsedRecord>,
        columnCount: Int,
        mapping: CSVColumnMapping
    ) -> [CSVColumnFinding] {
        (0..<columnCount).map { column in
            if let field = mapping.columnByField.first(where: { $0.value == column })?.key {
                return CSVColumnFinding(column: column, field: field, detail: detail(for: field, table: table, column: column, mapping: mapping))
            }
            return CSVColumnFinding(column: column, field: nil, detail: unreadDetail(table: table, column: column))
        }
    }

    private static func detail(
        for field: CSVImportField,
        table: ArraySlice<CSVParsedRecord>,
        column: Int,
        mapping: CSVColumnMapping
    ) -> String {
        switch field {
        case .date:
            return "date, \(mapping.dateFormat.patternName)"
        case .amount:
            switch mapping.amountConvention {
            case .signedAmount: return "signed amount"
            case .unsignedAmountWithKind: return "amount, direction from the type column"
            case .debitAndCredit: return "amount"
            }
        case .debit:
            return "money out"
        case .credit:
            return "money in"
        case .description:
            return "description"
        case .currency:
            let codes = observedCurrencyCodes(table: table, column: column)
            return codes.isEmpty ? "currency codes" : "currency codes, \(codes.joined(separator: ", "))"
        case .category:
            return "category names"
        case .kind:
            return "movement type"
        case .note:
            return "notes"
        }
    }

    private static func unreadDetail(table: ArraySlice<CSVParsedRecord>, column: Int) -> String {
        var filled = 0
        var numeric = 0
        for record in table {
            guard record.fields.indices.contains(column) else { continue }
            let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            filled += 1
            if decimal(text) != nil { numeric += 1 }
        }
        guard filled > 0 else { return "empty" }
        if Double(numeric) / Double(filled) >= agreement { return "numbers, left unmapped" }
        return "text, left unmapped"
    }

    /// Whether a column's filled values read as the field its header claims.
    private static func columnReads(as field: CSVImportField, table: ArraySlice<CSVParsedRecord>, column: Int) -> Bool {
        var filled = 0
        var reading = 0
        for record in table {
            guard record.fields.indices.contains(column) else { continue }
            let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            filled += 1
            if reads(text, as: field) { reading += 1 }
        }
        // Nothing to judge from: the mapping stands, and the rows will say what they need.
        guard filled > 0 else { return true }
        return Double(reading) / Double(filled) >= agreement
    }

    private static func reads(_ text: String, as field: CSVImportField) -> Bool {
        switch field {
        case .date:
            return CSVDateFormat.allCases.contains { CSVDateText.civilDate(from: text, format: $0) != nil }
        case .amount, .debit, .credit:
            return CSVDecimalText.parse(text, convention: .dotDecimalPoint) != nil
                || CSVDecimalText.parse(text, convention: .commaDecimalPoint) != nil
        case .currency:
            return currencyCodes.contains(text.uppercased())
        case .kind:
            return readsAsKind(text)
        default:
            return true
        }
    }

    /// The same vocabulary the preview uses to read a kind cell, so the two cannot disagree.
    private static func readsAsKind(_ text: String) -> Bool {
        switch text.lowercased() {
        case "debit", "money out", "out", "withdrawal", "paid out",
             "credit", "money in", "in", "deposit", "paid in":
            return true
        default:
            return TransactionKind(rawValue: text.lowercased()) != nil
        }
    }

    private static func observedCurrencyCodes(table: ArraySlice<CSVParsedRecord>, column: Int) -> [String] {
        var seen: [String] = []
        for record in table {
            guard record.fields.indices.contains(column) else { continue }
            let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard currencyCodes.contains(text), !seen.contains(text) else { continue }
            seen.append(text)
            if seen.count == 3 { break }
        }
        return seen
    }

    // MARK: - Where the table starts

    /// The first record whose field count matches the file's widest record and that holds a value
    /// this importer can read. Returned as a count so the screen can show and change it.
    private static func detectedTableStart(_ records: [CSVParsedRecord]) -> Int {
        guard let widest = records.map(\.fields.count).max(), widest > 1 else { return 0 }
        for (index, record) in records.enumerated() {
            guard record.fields.count == widest else { continue }
            let readable = record.fields.contains { field in
                CSVDecimalText.parse(field, convention: .dotDecimalPoint) != nil
                    || CSVDateFormat.allCases.contains { CSVDateText.civilDate(from: field, format: $0) != nil }
            }
            if readable { return index }
        }
        return 0
    }

    // MARK: - Dates

    private static func inferredDateColumn(
        table: ArraySlice<CSVParsedRecord>,
        columnCount: Int
    ) -> (column: Int, format: CSVDateFormat)? {
        var best: (column: Int, format: CSVDateFormat, share: Double)?
        for column in 0..<columnCount {
            for format in CSVDateFormat.allCases {
                let share = dateShare(table: table, column: column, format: format)
                guard share >= agreement else { continue }
                if best == nil || share > best!.share {
                    best = (column, format, share)
                }
            }
        }
        guard let best else { return nil }
        return (best.column, best.format)
    }

    private static func inferredDateFormat(table: ArraySlice<CSVParsedRecord>, column: Int) -> CSVDateFormat? {
        var best: (format: CSVDateFormat, share: Double)?
        for format in CSVDateFormat.allCases {
            let share = dateShare(table: table, column: column, format: format)
            guard share >= agreement else { continue }
            if best == nil || share > best!.share {
                best = (format, share)
            }
        }
        return best?.format
    }

    private static func dateShare(table: ArraySlice<CSVParsedRecord>, column: Int, format: CSVDateFormat) -> Double {
        var filled = 0
        var parsed = 0
        for record in table {
            guard record.fields.indices.contains(column) else { continue }
            let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            filled += 1
            if CSVDateText.civilDate(from: text, format: format) != nil { parsed += 1 }
        }
        guard filled > 0 else { return 0 }
        return Double(parsed) / Double(filled)
    }

    // MARK: - Amounts

    private enum AmountOutcome {
        case column(Int)
        case ambiguous
        case none
    }

    private static func inferredAmount(
        table: ArraySlice<CSVParsedRecord>,
        columnCount: Int,
        excluding used: Set<Int>
    ) -> AmountOutcome {
        let numeric = numericColumns(table: table, columnCount: columnCount, excluding: used)
        if numeric.isEmpty { return .none }
        if numeric.count == 1 { return .column(numeric[0]) }

        // A running balance is provable from the file, not guessed: one column is the other plus
        // each movement. Only the proven movement column is chosen.
        var proven: Set<Int> = []
        for candidate in numeric {
            for other in numeric where other != candidate {
                if isRunningBalance(amountColumn: candidate, balanceColumn: other, table: table) {
                    proven.insert(candidate)
                }
            }
        }
        if proven.count == 1, let column = proven.first { return .column(column) }

        // Failing that, a single column carrying both signs is the movement and the other is a total.
        let signed = numeric.filter { hasBothSigns(table: table, column: $0) }
        if signed.count == 1 { return .column(signed[0]) }

        return .ambiguous
    }

    private static func numericColumns(
        table: ArraySlice<CSVParsedRecord>,
        columnCount: Int,
        excluding used: Set<Int>
    ) -> [Int] {
        (0..<columnCount).filter { column in
            guard !used.contains(column) else { return false }
            var filled = 0
            var parsed = 0
            for record in table {
                guard record.fields.indices.contains(column) else { continue }
                let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                filled += 1
                if decimal(text) != nil { parsed += 1 }
            }
            guard filled > 0 else { return false }
            return Double(parsed) / Double(filled) >= agreement
        }
    }

    private static func isRunningBalance(
        amountColumn: Int,
        balanceColumn: Int,
        table: ArraySlice<CSVParsedRecord>
    ) -> Bool {
        var comparable = 0
        var matches = 0
        var previous: Decimal?
        for record in table {
            guard record.fields.indices.contains(amountColumn),
                  record.fields.indices.contains(balanceColumn),
                  let amount = decimal(record.fields[amountColumn]),
                  let balance = decimal(record.fields[balanceColumn]) else {
                previous = nil
                continue
            }
            if let previous {
                comparable += 1
                if abs(balance - (previous + amount)) <= tolerance { matches += 1 }
            }
            previous = balance
        }
        guard comparable >= 2 else { return false }
        return Double(matches) / Double(comparable) >= agreement
    }

    private static func hasBothSigns(table: ArraySlice<CSVParsedRecord>, column: Int) -> Bool {
        var negative = false
        var positive = false
        for record in table {
            guard record.fields.indices.contains(column),
                  let parsed = CSVDecimalText.parse(record.fields[column], convention: .dotDecimalPoint) else { continue }
            if parsed.isNegative { negative = true } else { positive = true }
            if negative && positive { return true }
        }
        return false
    }

    private static func decimal(_ raw: String) -> Decimal? {
        guard let parsed = CSVDecimalText.parse(raw, convention: .dotDecimalPoint),
              let magnitude = Decimal(string: parsed.magnitude) else { return nil }
        return parsed.isNegative ? -magnitude : magnitude
    }

    // MARK: - Text and currency

    private static func inferredTextColumn(
        table: ArraySlice<CSVParsedRecord>,
        columnCount: Int,
        mapping: CSVColumnMapping
    ) -> Int? {
        let used = Set(mapping.columnByField.values)
        var best: (column: Int, score: Double)?
        for column in 0..<columnCount where !used.contains(column) {
            var filled = 0
            var words = 0
            var length = 0
            for record in table {
                guard record.fields.indices.contains(column) else { continue }
                let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                filled += 1
                length += text.count
                if decimal(text) == nil,
                   !CSVDateFormat.allCases.contains(where: { CSVDateText.civilDate(from: text, format: $0) != nil }) {
                    words += 1
                }
            }
            guard filled > 0 else { continue }
            let share = Double(words) / Double(filled)
            let averageLength = Double(length) / Double(filled)
            guard share >= agreement, averageLength >= 3 else { continue }
            if best == nil || averageLength > best!.score {
                best = (column, averageLength)
            }
        }
        return best?.column
    }

    private static func inferredCurrencyColumn(
        table: ArraySlice<CSVParsedRecord>,
        columnCount: Int,
        mapping: CSVColumnMapping
    ) -> Int? {
        let used = Set(mapping.columnByField.values)
        for column in 0..<columnCount where !used.contains(column) {
            var filled = 0
            var codes = 0
            for record in table {
                guard record.fields.indices.contains(column) else { continue }
                let text = record.fields[column].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard !text.isEmpty else { continue }
                filled += 1
                if currencyCodes.contains(text) { codes += 1 }
            }
            guard filled > 0, Double(codes) / Double(filled) >= agreement else { continue }
            return column
        }
        return nil
    }
}

/// The starting choices a person should not have to make twice.
enum CSVImportSetup {
    /// The only active account, when there is exactly one. Anything else is a question.
    static func initialAccountID(choices: [UUID]) -> UUID? {
        choices.count == 1 ? choices[0] : nil
    }

    /// The account to select once the sheet closes. A selection that still exists is kept, and an
    /// account just created becomes the selection when it is the only one, which is the case that
    /// matters for a first-time import: no account before, exactly one after.
    static func accountAfterChoosing(choices: [UUID], current: UUID?) -> UUID? {
        if let current, choices.contains(current) { return current }
        return initialAccountID(choices: choices)
    }
}

/// The account name a statement states about itself, read from its own preamble.
///
/// Only the account description is read. The account number beside it is never read, stored, logged
/// or shown: the app keeps no bank identity, and a statement is read once and not retained.
enum CSVStatementPreamble {
    private static let labels: Set<String> = ["account description", "account name"]

    /// The description from the leading records, or nil when the file does not state one. The value
    /// is a suggestion for a field a person edits; nothing here writes anything.
    static func accountDescription(in records: [CSVParsedRecord]) -> String? {
        for record in records.prefix(12) {
            guard record.fields.count >= 2 else { continue }
            let label = record.fields[0]
                .replacingOccurrences(of: ":", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
                .joined(separator: " ")
            guard labels.contains(label) else { continue }
            let value = record.fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.count <= 60 else { continue }
            // A value with no letters is a number by another name, so it is not a name.
            guard value.contains(where: { $0.isLetter }) else { continue }
            return value
        }
        return nil
    }
}

extension CSVDateFormat {
    /// The pattern a person would recognise, used when reporting what was found in a column.
    var patternName: String {
        switch self {
        case .isoYearMonthDay: "yyyy-MM-dd"
        case .yearMonthDayCompact: "yyyyMMdd"
        case .dayMonthYearSlash: "dd/MM/yyyy"
        case .monthDayYearSlash: "MM/dd/yyyy"
        case .dayMonthYearDash: "dd-MM-yyyy"
        case .monthDayYearDash: "MM-dd-yyyy"
        case .dayMonthNameYear: "ddMMMyyyy"
        }
    }
}
