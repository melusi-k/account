import Foundation

/// FIN-17 v1, for the ordinary movements imported by the first CSV journey. No raw statement
/// content or internal IDs are part of an export. The caller chooses the verified batch to export.
struct CSVTransactionExportRow: Equatable, Sendable {
    let date: CivilDate
    let kind: TransactionKind
    let amount: DecimalAmount
    let description: String
    let category: String?
    let note: String?
    let account: String
}

enum CSVTransactionExportError: Error, Equatable {
    case noRows
    case unsupportedMovement(recordNumber: Int)
    case invalidOrUnsupportedExport
}

enum CSVTransactionExport {
    static let version = "1"
    static let header = [
        "account_csv_version", "date", "kind", "amount", "currency",
        "description", "category", "note", "account"
    ]
    private static let protectedTextColumns = [5, 6, 7, 8]

    /// Deterministic order is the verified batch order supplied by the caller. Use RFC 4180
    /// CRLF record separators and preserve CR/LF embedded within quoted cells.
    static func encode(_ rows: [CSVTransactionExportRow]) throws -> Data {
        guard !rows.isEmpty else { throw CSVTransactionExportError.noRows }
        var csv = record(header)
        for (index, row) in rows.enumerated() {
            // A single cell cannot express a transfer pair or which expense a refund offsets.
            // Refuse the entire export rather than dropping or misrepresenting a movement.
            guard [.income, .expense].contains(row.kind) else {
                throw CSVTransactionExportError.unsupportedMovement(recordNumber: index + 1)
            }
            csv += record([
                version, row.date.iso8601, row.kind.rawValue, row.amount.canonicalValue,
                row.amount.currencyCode, protect(row.description), protect(row.category ?? ""),
                protect(row.note ?? ""), protect(row.account)
            ])
        }
        return Data(csv.utf8)
    }

    /// Recognise only the exact v1 header and structurally valid rows. Choosing this override is an
    /// explicit UI action; a generic bank input is not silently decoded or guessed to be our CSV.
    static func prepareForReimport(_ records: [CSVParsedRecord]) throws -> (
        records: [CSVParsedRecord], mapping: CSVColumnMapping
    ) {
        guard records.first?.fields == header, records.count > 1 else {
            throw CSVTransactionExportError.invalidOrUnsupportedExport
        }
        var decoded = Array(records.prefix(1))
        for row in records.dropFirst() {
            guard row.fields.count == header.count, row.fields.first == version else {
                throw CSVTransactionExportError.invalidOrUnsupportedExport
            }
            var fields = row.fields
            for index in protectedTextColumns where fields[index].first == "'" {
                fields[index].removeFirst()
            }
            decoded.append(CSVParsedRecord(sourceRecordNumber: row.sourceRecordNumber, fields: fields))
        }
        // The exact v1 header matched above. Generic statement aliases are only suggestions:
        // they don't define this format and must not decide which column supplies the kind.
        let mapping = CSVColumnMapping(
            hasHeaderRow: true,
            columnByField: [.date: 1, .kind: 2, .amount: 3, .currency: 4,
                            .description: 5, .category: 6, .note: 7],
            amountConvention: .unsignedAmountWithKind
        )
        try mapping.validate(columnCount: header.count)
        return (decoded, mapping)
    }

    private static func record(_ fields: [String]) -> String {
        fields.map { field in
            guard field.contains(",") || field.contains("\"") || field.unicodeScalars.contains(where: { $0.value == 10 || $0.value == 13 }) else {
                return field
            }
            return "\"\(field.replacingOccurrences(of: "\"", with: "\"\""))\""
        }.joined(separator: ",") + "\r\n"
    }

    /// Prevent spreadsheet formula execution in text cells without losing the underlying text.
    /// Prefix an apostrophe on formula-like text and on a literal leading apostrophe so the exact
    /// v1 re-import path can reverse one level. CSV quoting alone does not protect a spreadsheet.
    private static func protect(_ text: String) -> String {
        guard let first = text.unicodeScalars.first else { return text }
        let firstSignificant = text.unicodeScalars.first { !CharacterSet.whitespacesAndNewlines.contains($0) }
        let hasFormulaPrefix = firstSignificant.map { [61, 43, 45, 64, 0xFF1D, 0xFF0B, 0xFF0D, 0xFF20].contains(Int($0.value)) } ?? false
        let startsWithControl = [9, 10, 13].contains(Int(first.value))
        return first.value == 39 || startsWithControl || hasFormulaPrefix ? "'" + text : text
    }
}
