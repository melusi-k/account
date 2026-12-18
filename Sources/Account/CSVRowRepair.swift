import Foundation

/// FIN-17 (#92): the one repair a flagged row needs, so a person can settle it where they see it.
///
/// A row reports one real fault (see `CSVImportPreviewRow.primaryIssue`). This turns that fault into
/// the control that settles it: a category for a row with no category, the amount or date cell when
/// the file's own value did not read, and the full editor for anything else. It chooses nothing by
/// itself and it never touches a cell the file filled in unless the person types a replacement.
enum CSVRowRepair: Equatable, Sendable {
    /// The row needs a category. Only an expense or a refund needs one.
    case category(kind: TransactionKind)
    /// The amount cell did not read under the declared convention, or was empty.
    case amount
    /// The date cell did not read under the declared format, or was empty.
    case date
    /// Anything else: the full row editor is the only honest control.
    case fullSheet

    /// The repair for the fault the row actually has. A row with several faults gets the first real
    /// one, which is the one the row reports.
    static func forRow(_ row: CSVImportPreviewRow) -> CSVRowRepair {
        guard let issue = row.primaryIssue else { return .fullSheet }
        switch issue {
        case .missingCategory(let kind):
            return .category(kind: kind)
        case .categoryNotAllowed(let kind):
            return .category(kind: kind)
        case .unresolvedCategory(_):
            return .category(kind: .expense)
        case .unparseableAmount(_, _):
            return .amount
        case .unparseableDate(_, _):
            return .date
        case .missingValue(let field):
            switch field {
            case .amount: return .amount
            case .date: return .date
            default: return .fullSheet
            }
        default:
            return .fullSheet
        }
    }
}

/// The bulk route for the common statement shape: many expense rows with no category at all.
enum CSVRowRepairs {
    /// The rows a bulk category may cover: the ones whose category cell was empty. A row the file gave
    /// a category, and a row the person excluded, are never swept up by a bulk action.
    static func rowsMissingCategory(in preview: CSVImportPreview) -> [CSVImportPreviewRow] {
        preview.rows.filter { row in
            guard row.status != .excluded else { return false }
            return row.issues.contains { issue in
                if case .missingCategory(_) = issue { return true }
                return false
            }
        }
    }

    /// The overrides a bulk category adds: one category for each of those rows, and nothing else. Each
    /// row stays individually correctable afterwards, because the override is per row.
    static func applying(
        categoryLabel: String,
        to rows: [CSVImportPreviewRow],
        overrides: [Int: [CSVImportField: String]]
    ) -> [Int: [CSVImportField: String]] {
        let label = categoryLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return overrides }
        var updated = overrides
        for row in rows {
            updated[row.sourceRecordNumber, default: [:]][.category] = label
        }
        return updated
    }
}
