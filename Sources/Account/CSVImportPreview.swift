import Foundation

/// FIN-17 (#92): the preview model. It turns parsed records plus a confirmed mapping into one row per
/// source record, each carrying its status, so a person can see every row before anything is written.
///
/// The preview never writes. It has no store, no schema change and no batch commit; #212 owns the
/// evidence that a batch can be written all-or-nothing, and the write path stays gated on it.

/// Something the mapping or a row needs a person to resolve.
enum CSVImportIssue: Equatable, Sendable {
    case missingValue(field: CSVImportField)
    case unparseableDate(value: String, format: CSVDateFormat)
    case unparseableAmount(value: String, convention: CSVDecimalConvention)
    case amountNotPositive
    case amountColumnsConflict
    case amountSignConflictsWithKind(kind: TransactionKind)
    case descriptionRequired
    case missingCurrency
    case currencyDoesNotMatchAccount(expected: String)
    case unparseableCurrency(value: String)
    case kindRequired
    case unsupportedKind(value: String)
    case transferRowNotSupported
    case refundNeedsLinkedExpense
    case missingCategory(kind: TransactionKind)
    case unresolvedCategory(label: String)
    case categoryNotAllowed(kind: TransactionKind)
}

extension CSVImportIssue {
    /// A reviewable issue is one a person can settle in the preview. Every other issue makes the row
    /// invalid until the mapping or the file changes.
    var isReviewable: Bool {
        switch self {
        case .missingCategory, .unresolvedCategory, .unsupportedKind, .refundNeedsLinkedExpense:
            return true
        default:
            return false
        }
    }
}

/// A row that parsed and normalised cleanly, before any duplicate check. A statement adapter must emit
/// this same shape rather than a second candidate type (FIN-17 contract, "Shared import representation").
struct CSVImportCandidate: Equatable, Sendable {
    let kind: TransactionKind
    let date: CivilDate
    let amount: DecimalAmount
    let descriptionText: String
    /// The source label as written, kept so the mapping decision stays visible.
    let categoryLabel: String?
    /// Resolved only when the caller supplied a resolver; nil means the label is not yet a real category.
    let categoryID: UUID?
    let note: String?
}

enum CSVImportRowStatus: String, CaseIterable, Sendable {
    case valid
    case possibleDuplicate
    case needsReview
    case invalid
    case excluded
}

struct CSVImportPreviewRow: Equatable, Sendable {
    /// The parser's 1-based logical record number, so every row can be traced back to the file.
    let sourceRecordNumber: Int
    /// The source cells as read, kept for the active preview only.
    let rawFields: [String]
    let candidate: CSVImportCandidate?
    let issues: [CSVImportIssue]
    /// Existing movements this row may repeat. A duplicate is a review candidate, never a merge.
    let duplicateIDs: [UUID]
    /// FIN-17: the existing movements this row was already imported as, matched on the file's hash and
    /// this row's record number rather than on its values. Always a subset of `duplicateIDs`, kept apart
    /// so the screen can say why the row is being questioned.
    let sourceIdentityIDs: [UUID]
    let status: CSVImportRowStatus
}

extension CSVImportPreviewRow {
    /// The one issue that explains the row. A row read from a header line fails its date, its amount
    /// and its currency for the same reason, so the screen reports the first real fault and says how
    /// many follow from it instead of piling consequences on as separate errors.
    var primaryIssue: CSVImportIssue? {
        issues.first(where: { !$0.isReviewable }) ?? issues.first
    }

    var additionalIssueCount: Int {
        max(0, issues.count - 1)
    }
}

struct CSVImportPreview: Equatable, Sendable {
    let hasHeaderRow: Bool
    let rows: [CSVImportPreviewRow]
    /// Duplicate rows the person has chosen to include after review.
    let includedDuplicateRecordNumbers: Set<Int>

    func count(of status: CSVImportRowStatus) -> Int {
        rows.reduce(into: 0) { total, row in
            if row.status == status { total += 1 }
        }
    }

    /// Every row the person would write if they confirmed now: clean rows, plus duplicate rows they
    /// explicitly included. Nothing is inferred from a status alone.
    var writeSet: [CSVImportPreviewRow] {
        rows.filter { row in
            switch row.status {
            case .valid:
                return true
            case .possibleDuplicate:
                return includedDuplicateRecordNumbers.contains(row.sourceRecordNumber)
            case .needsReview, .invalid, .excluded:
                return false
            }
        }
    }

    /// Every invalid or unresolved row needs an explicit correction or exclusion before confirm.
    var unresolvedRows: [CSVImportPreviewRow] {
        rows.filter { row in
            switch row.status {
            case .needsReview, .invalid:
                return true
            case .possibleDuplicate:
                return !includedDuplicateRecordNumbers.contains(row.sourceRecordNumber)
            case .valid, .excluded:
                return false
            }
        }
    }

    /// Confirmation is only possible with something to write and nothing left unresolved. The caller
    /// still has to ask the person; this is the precondition, not the confirmation.
    var canCommit: Bool {
        !writeSet.isEmpty && unresolvedRows.isEmpty
    }
}

enum CSVImportPreviewBuilder {
    /// Builds the preview. `resolveCategoryID` maps a source category label to a real category, and
    /// `existingDuplicateIDs` answers which existing movements a candidate may repeat. Both default to
    /// "nothing known", which keeps every expense row in review rather than inventing a category.
    static func build(
        records: [CSVParsedRecord],
        mapping: CSVColumnMapping,
        expectedCurrencyCode: String? = nil,
        overrides: [Int: [CSVImportField: String]] = [:],
        excludedRecordNumbers: Set<Int> = [],
        includedDuplicateRecordNumbers: Set<Int> = [],
        resolveCategoryID: (String) -> UUID? = { _ in nil },
        existingDuplicateIDs: (CSVImportCandidate) -> [UUID] = { _ in [] },
        existingSourceIdentityIDs: (Int) -> [UUID] = { _ in [] }
    ) throws -> CSVImportPreview {
        let columnCount = records.map(\.fields.count).max() ?? 0
        guard !records.isEmpty else {
            return CSVImportPreview(
                hasHeaderRow: mapping.hasHeaderRow,
                rows: [],
                includedDuplicateRecordNumbers: includedDuplicateRecordNumbers
            )
        }
        try mapping.validate(columnCount: columnCount)

        // Records the person has declared to be preamble are left out first, so a header record
        // is read from the table itself. Skipping is explicit: nothing here looks for where the
        // table starts, because a guessed start is a row silently dropped.
        let skipped = mapping.skipLeadingRecords > 0
            ? Array(records.dropFirst(mapping.skipLeadingRecords))
            : records
        let dataRecords = mapping.hasHeaderRow ? Array(skipped.dropFirst()) : skipped
        var rows: [CSVImportPreviewRow] = []
        rows.reserveCapacity(dataRecords.count)

        for record in dataRecords {
            if record.sourceRecordNumber.isMultiple(of: 128) { try Task.checkCancellation() }
            let outcome = normalise(
                record: record,
                mapping: mapping,
                expectedCurrencyCode: expectedCurrencyCode,
                fieldOverrides: overrides[record.sourceRecordNumber] ?? [:],
                resolveCategoryID: resolveCategoryID
            )
            let valueMatches = outcome.candidate.map(existingDuplicateIDs) ?? []
            // FIN-17: the same file chosen again is the same statement. A row is questioned even when the
            // account holds no movement whose kind, date and amount match it, because the file itself says
            // this row was already imported. The two kinds of match are folded into one list, in a stable
            // order, so the include/exclude decision stays a single decision on the row.
            let sourceMatches = existingSourceIdentityIDs(record.sourceRecordNumber)
            var duplicates = valueMatches
            for id in sourceMatches where !duplicates.contains(id) { duplicates.append(id) }
            let status = status(
                for: outcome.issues,
                duplicateIDs: duplicates,
                isExcluded: excludedRecordNumbers.contains(record.sourceRecordNumber)
            )
            rows.append(CSVImportPreviewRow(
                sourceRecordNumber: record.sourceRecordNumber,
                rawFields: record.fields,
                candidate: outcome.candidate,
                issues: outcome.issues,
                duplicateIDs: duplicates,
                sourceIdentityIDs: sourceMatches,
                status: status
            ))
        }

        return CSVImportPreview(
            hasHeaderRow: mapping.hasHeaderRow,
            rows: rows,
            includedDuplicateRecordNumbers: includedDuplicateRecordNumbers
        )
    }

    private static func status(
        for issues: [CSVImportIssue],
        duplicateIDs: [UUID],
        isExcluded: Bool
    ) -> CSVImportRowStatus {
        if isExcluded { return .excluded }
        if issues.contains(where: { !$0.isReviewable }) { return .invalid }
        if issues.contains(where: { $0.isReviewable }) { return .needsReview }
        if !duplicateIDs.isEmpty { return .possibleDuplicate }
        return .valid
    }

    private struct NormalisedOutcome {
        let candidate: CSVImportCandidate?
        let issues: [CSVImportIssue]
    }

    private static func normalise(
        record: CSVParsedRecord,
        mapping: CSVColumnMapping,
        expectedCurrencyCode: String?,
        fieldOverrides: [CSVImportField: String],
        resolveCategoryID: (String) -> UUID?
    ) -> NormalisedOutcome {
        var issues: [CSVImportIssue] = []

        func value(_ field: CSVImportField) -> String? {
            if let replacement = fieldOverrides[field] { return replacement }
            guard let column = mapping.columnByField[field],
                  record.fields.indices.contains(column) else { return nil }
            return record.fields[column]
        }

        func trimmed(_ field: CSVImportField) -> String? {
            guard let raw = value(field) else { return nil }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }

        // Date.
        var date: CivilDate?
        if let rawDate = trimmed(.date) {
            date = CSVDateText.civilDate(from: rawDate, format: mapping.dateFormat)
            if date == nil {
                issues.append(.unparseableDate(value: rawDate, format: mapping.dateFormat))
            }
        } else {
            issues.append(.missingValue(field: .date))
        }

        // Description.
        var descriptionText: String?
        if let rawDescription = trimmed(.description) {
            do {
                descriptionText = try TransactionRules.validatedDescription(rawDescription)
            } catch {
                issues.append(.descriptionRequired)
            }
        } else {
            issues.append(.descriptionRequired)
        }

        // Currency.
        var currencyCode: String?
        if let rawCurrency = trimmed(.currency) {
            let upper = rawCurrency.uppercased()
            do {
                _ = try DecimalAmount(value: "1", currencyCode: upper)
                currencyCode = upper
            } catch {
                issues.append(.unparseableCurrency(value: rawCurrency))
            }
        } else if let fallback = mapping.defaultCurrencyCode, !fallback.isEmpty {
            let upper = fallback.uppercased()
            do {
                _ = try DecimalAmount(value: "1", currencyCode: upper)
                currencyCode = upper
            } catch {
                issues.append(.unparseableCurrency(value: fallback))
            }
        } else {
            issues.append(.missingCurrency)
        }

        if let expectedCurrencyCode, let currencyCode, currencyCode != expectedCurrencyCode {
            issues.append(.currencyDoesNotMatchAccount(expected: expectedCurrencyCode))
        }

        // Kind and magnitude, per the declared convention.
        var kind: TransactionKind?
        var magnitude: String?
        // The direction the amount convention established. A mapped kind may refine it, never reverse it.
        var derivedDirection: TransactionKind?

        switch mapping.amountConvention {
        case .signedAmount:
            if let rawAmount = trimmed(.amount) {
                if let parsed = CSVDecimalText.parse(rawAmount, convention: mapping.decimalConvention) {
                    magnitude = parsed.magnitude
                    let direction: TransactionKind = parsed.isNegative ? .expense : .income
                    derivedDirection = direction
                    kind = agreedKind(mapping.defaultKind, direction: direction, issues: &issues)
                } else {
                    issues.append(.unparseableAmount(value: rawAmount, convention: mapping.decimalConvention))
                }
            } else {
                issues.append(.missingValue(field: .amount))
            }

        case .debitAndCredit:
            let debit = trimmed(.debit)
            let credit = trimmed(.credit)
            if debit != nil && credit != nil {
                issues.append(.amountColumnsConflict)
            } else if let debit {
                if let parsed = CSVDecimalText.parse(debit, convention: mapping.decimalConvention) {
                    magnitude = parsed.magnitude
                    derivedDirection = .expense
                    kind = agreedKind(mapping.defaultKind, direction: .expense, issues: &issues)
                } else {
                    issues.append(.unparseableAmount(value: debit, convention: mapping.decimalConvention))
                }
            } else if let credit {
                if let parsed = CSVDecimalText.parse(credit, convention: mapping.decimalConvention) {
                    magnitude = parsed.magnitude
                    derivedDirection = .income
                    kind = agreedKind(mapping.defaultKind, direction: .income, issues: &issues)
                } else {
                    issues.append(.unparseableAmount(value: credit, convention: mapping.decimalConvention))
                }
            } else {
                issues.append(.missingValue(field: .amount))
            }

        case .unsignedAmountWithKind:
            // An explicit cell can supply the kind without a file-wide fallback.
            kind = mapping.defaultKind
            if let rawAmount = trimmed(.amount) {
                if let parsed = CSVDecimalText.parse(rawAmount, convention: mapping.decimalConvention) {
                    magnitude = parsed.magnitude
                } else {
                    issues.append(.unparseableAmount(value: rawAmount, convention: mapping.decimalConvention))
                }
            } else {
                issues.append(.missingValue(field: .amount))
            }
        }

        // A mapped kind refines the direction the amount convention established. It can never reverse
        // it: a row whose amount says money out is not turned into an inflow by a kind cell. When the
        // two disagree the row is refused, because silently preferring either one would import the
        // wrong direction.
        if let rawKind = trimmed(.kind) {
            switch mappedKind(from: rawKind) {
            case .kind(let mapped):
                if let derived = derivedDirection {
                    if direction(of: mapped) == derived {
                        kind = mapped
                    } else {
                        issues.append(.amountSignConflictsWithKind(kind: mapped))
                    }
                } else {
                    kind = mapped
                }
            case .direction(let mappedDirection):
                if let derived = derivedDirection {
                    if mappedDirection == derived {
                        kind = mappedDirection
                    } else {
                        issues.append(.amountSignConflictsWithKind(kind: mappedDirection))
                    }
                } else {
                    kind = mappedDirection
                }
            case .unrecognised:
                issues.append(.unsupportedKind(value: rawKind))
            }
        } else if mapping.amountConvention == .unsignedAmountWithKind && kind == nil {
            issues.append(.kindRequired)
        }

        if kind == .transfer {
            issues.append(.transferRowNotSupported)
        }
        if kind == .refund {
            // v1 does not encode the expense a refund offsets. Do not confirm a row the register
            // would refuse or reinterpret a refund as unrelated income.
            issues.append(.refundNeedsLinkedExpense)
        }

        // Amount, once a currency and a magnitude exist.
        var amount: DecimalAmount?
        if let magnitude, let currencyCode {
            do {
                let built = try DecimalAmount(value: magnitude, currencyCode: currencyCode)
                _ = try TransactionRules.validatedAmount(built)
                amount = built
            } catch {
                issues.append(.amountNotPositive)
            }
        }

        // Category: required for expense and refund, forbidden for income, and never guessed.
        var categoryLabel: String?
        var categoryID: UUID?
        if let resolvedKind = kind {
            switch resolvedKind {
            case .expense, .refund:
                if let label = trimmed(.category) {
                    categoryLabel = label
                    categoryID = resolveCategoryID(label)
                    if categoryID == nil {
                        issues.append(.unresolvedCategory(label: label))
                    }
                } else if let fallback = mapping.defaultCategoryLabel,
                          !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // A statement with no category column still needs a category for expenses. The
                    // default is chosen once in the mapping, shown on every row, and never guessed.
                    let label = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
                    categoryLabel = label
                    categoryID = resolveCategoryID(label)
                    if categoryID == nil {
                        issues.append(.unresolvedCategory(label: label))
                    }
                } else {
                    issues.append(.missingCategory(kind: resolvedKind))
                }
            case .income:
                // #361: an income movement may carry a category, so a label here is resolved like an
                // expense's rather than refused outright. Whether the category's kind is allowed is
                // decided once, at the canonical write boundary, not a second time here.
                if let label = trimmed(.category) {
                    categoryLabel = label
                    categoryID = resolveCategoryID(label)
                    if categoryID == nil {
                        issues.append(.unresolvedCategory(label: label))
                    }
                }
            case .transfer:
                break
            }
        }

        let note = trimmed(.note)

        guard issues.isEmpty,
              let kind,
              let date,
              let amount,
              let descriptionText else {
            return NormalisedOutcome(candidate: nil, issues: issues)
        }

        return NormalisedOutcome(
            candidate: CSVImportCandidate(
                kind: kind,
                date: date,
                amount: amount,
                descriptionText: descriptionText,
                categoryLabel: categoryLabel,
                categoryID: categoryID,
                note: note
            ),
            issues: issues
        )
    }

    /// The direction a kind implies: receipts and refunds are inflows, expenses and transfers are
    /// outflows.
    private static func direction(of kind: TransactionKind) -> TransactionKind {
        switch kind {
        case .income, .refund:
            return .income
        case .expense, .transfer:
            return .expense
        }
    }

    /// A declared kind is kept only when it agrees with the direction the amount established.
    private static func agreedKind(
        _ declared: TransactionKind?,
        direction derived: TransactionKind,
        issues: inout [CSVImportIssue]
    ) -> TransactionKind {
        guard let declared else { return derived }
        guard direction(of: declared) == derived else {
            issues.append(.amountSignConflictsWithKind(kind: declared))
            return derived
        }
        return declared
    }

    private enum MappedKind {
        case kind(TransactionKind)
        case direction(TransactionKind)
        case unrecognised
    }

    /// A kind cell may name a domain kind or a plain direction word. Debit and credit are direction
    /// words a bank file writes in its Type column, so they are read rather than refused.
    private static func mappedKind(from raw: String) -> MappedKind {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch text {
        case "debit", "money out", "out", "withdrawal", "paid out":
            return .direction(.expense)
        case "credit", "money in", "in", "deposit", "paid in":
            return .direction(.income)
        default:
            if let kind = TransactionKind(rawValue: text) {
                return .kind(kind)
            }
            return .unrecognised
        }
    }
}
