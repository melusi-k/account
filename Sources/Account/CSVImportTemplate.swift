import Foundation

/// FIN-17 (#92): a bank's export shape, described as data, and the adapter that applies it.
///
/// The importer reads any file by inference, and it still does when no template applies. A template is
/// how one named bank's shape is described once and then proved: where each field lives, which
/// conventions the file uses, and which header text it writes. A template never holds anything taken
/// from a statement. It describes a shape, and shapes are not private.
///
/// A header-text pin is a claim like any other. The column it pins still has to read as the field its
/// header says, and if the header text no longer matches, the template does not apply at all: the file
/// falls back to inference with a question. A template may never force a column into a field because
/// the header used to say so. An index pin is the fallback for a file whose header text is absent.
struct CSVImportTemplate: Equatable, Sendable {
    /// How a field finds its column.
    enum Pin: Equatable, Sendable {
        /// By the header text the bank writes, matched exactly after trimming.
        case header(String)
        /// By position, for a file whose header text is absent or unrecognised.
        case index(Int)
    }

    /// Stable, and written onto every import batch this template shaped: `bank-slug/shape-name`.
    let identifier: String
    /// What a person sees when this template has been proved.
    let displayName: String
    /// Raised whenever any part of this description changes. A change in the code that applies a
    /// template is a new identifier rather than an edited one, so an old batch never points at a
    /// definition that no longer exists.
    let version: Int
    let pins: [CSVImportField: Pin]
    let hasHeaderRow: Bool
    /// Leading records that are not part of the table, such as a statement summary.
    let skipLeadingRecords: Int
    let amountConvention: CSVAmountConvention
    let dateFormat: CSVDateFormat
    let decimalConvention: CSVDecimalConvention
    /// Used when the file carries no currency column.
    let defaultCurrencyCode: String?
    /// The category a row is filed under when the file carries no category column. A statement with
    /// no category column still needs one for every expense, and the default is chosen once here and
    /// shown on every row rather than guessed per row.
    let defaultCategoryLabel: String?
    /// Used by `unsignedAmountWithKind`; nil otherwise.
    let defaultKind: TransactionKind?

    init(identifier: String, displayName: String, version: Int, pins: [CSVImportField: Pin],
         hasHeaderRow: Bool = true, skipLeadingRecords: Int = 0,
         amountConvention: CSVAmountConvention = .signedAmount,
         dateFormat: CSVDateFormat = .isoYearMonthDay,
         decimalConvention: CSVDecimalConvention = .dotDecimalPoint,
         defaultCurrencyCode: String? = nil, defaultCategoryLabel: String? = nil,
         defaultKind: TransactionKind? = nil) {
        self.identifier = identifier
        self.displayName = displayName
        self.version = version
        self.pins = pins
        self.hasHeaderRow = hasHeaderRow
        self.skipLeadingRecords = skipLeadingRecords
        self.amountConvention = amountConvention
        self.dateFormat = dateFormat
        self.decimalConvention = decimalConvention
        self.defaultCurrencyCode = defaultCurrencyCode
        self.defaultCategoryLabel = defaultCategoryLabel
        self.defaultKind = defaultKind
    }
}

/// One bank's template plus the header row it expects. Applying it produces the same mapping the
/// inference produces, so nothing downstream knows a template exists.
struct CSVBankAdapter: Sendable {
    let template: CSVImportTemplate
    /// The header text this bank writes, in order. Compared exactly after trimming.
    let headerRow: [String]

    /// The mapping this file would get from this template, or nil when the file is not this bank's
    /// shape. Nil is the answer for a file with different header text, different column count, or a
    /// pin that points at a column the file does not have; the caller then falls back to inference.
    func mapping(for records: [CSVParsedRecord]) -> CSVColumnMapping? {
        guard !records.isEmpty else { return nil }
        let columnCount = records.map(\.fields.count).max() ?? 0
        guard columnCount > 0 else { return nil }
        if template.hasHeaderRow {
            let headerIndex = template.skipLeadingRecords
            guard records.indices.contains(headerIndex) else { return nil }
            let header = records[headerIndex].fields.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard header.count == headerRow.count else { return nil }
            for (written, expected) in zip(header, headerRow) where written != expected { return nil }
        }
        var columnByField: [CSVImportField: Int] = [:]
        for (field, pin) in template.pins {
            let column: Int
            switch pin {
            case .index(let index):
                column = index
            case .header(let text):
                guard let found = headerRow.firstIndex(of: text) else { return nil }
                column = found
            }
            guard column >= 0, column < columnCount else { return nil }
            columnByField[field] = column
        }
        // A file this template cannot describe is not this bank's shape.
        guard columnByField[.date] != nil, columnByField[.description] != nil else { return nil }
        switch template.amountConvention {
        case .signedAmount, .unsignedAmountWithKind:
            guard columnByField[.amount] != nil else { return nil }
        case .debitAndCredit:
            guard columnByField[.debit] != nil, columnByField[.credit] != nil else { return nil }
        }
        var mapping = CSVColumnMapping()
        mapping.hasHeaderRow = template.hasHeaderRow
        mapping.columnByField = columnByField
        mapping.amountConvention = template.amountConvention
        mapping.dateFormat = template.dateFormat
        mapping.decimalConvention = template.decimalConvention
        mapping.defaultKind = template.defaultKind
        mapping.defaultCurrencyCode = template.defaultCurrencyCode
        mapping.defaultCategoryLabel = template.defaultCategoryLabel
        mapping.skipLeadingRecords = template.skipLeadingRecords
        return mapping
    }
}

/// The banks whose shape has been proved. A bank is listed here only when its fixture test is green on
/// main; an adapter with no passing fixture must not be added, and nothing in the UI may name a bank
/// that is not in this list.
enum CSVBankAdapterRegistry {
    static let all: [CSVBankAdapter] = [
        DiscoveryBankAdapter.adapter
    ]

    /// The one adapter that matches this file, or nil when none does or when more than one claims it.
    /// An ambiguous match is not a match: the file falls back to inference.
    static func adapter(for records: [CSVParsedRecord]) -> CSVBankAdapter? {
        let matches = all.filter { $0.mapping(for: records) != nil }
        return matches.count == 1 ? matches[0] : nil
    }
}

/// Discovery Bank's CSV export.
///
/// The shape is taken from the export the owner sent on 18 December and is described in words here so
/// that no statement, and nothing derived from one, is ever in the repository: a quoted header row, a
/// time column beside the date, a "Type" column that says "Card purchase" rather than income or
/// expense, a quoted description that may contain commas, a beneficiary column, ISO dates, signed
/// amounts, and no currency or category column. CRLF line endings.
///
/// The fixture in `Tests/Fixtures/discovery-bank/statement.csv` is generated to this description. The
/// bank is named in the UI only while that fixture's test is green.
enum DiscoveryBankAdapter {
    static let headerRow = ["Value Date", "Value Time", "Type", "Description",
                            "Beneficiary or CardHolder", "Amount"]

    static let template = CSVImportTemplate(
        identifier: "discovery-bank/csv-v1",
        displayName: "Discovery Bank",
        version: 1,
        pins: [
            .date: .header("Value Date"),
            .description: .header("Description"),
            .amount: .header("Amount")
        ],
        hasHeaderRow: true,
        skipLeadingRecords: 0,
        amountConvention: .signedAmount,
        dateFormat: .isoYearMonthDay,
        decimalConvention: .dotDecimalPoint,
        defaultCurrencyCode: "ZAR",
        defaultCategoryLabel: "Uncategorised",
        defaultKind: nil
    )

    static let adapter = CSVBankAdapter(template: template, headerRow: headerRow)
}
