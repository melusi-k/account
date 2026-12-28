import Foundation

/// The raw contents of the add/edit commitment form. A value type, so a failed
/// validation never loses entered values (AC-005); the form simply keeps its draft.
struct CommitmentDraft: Equatable, Sendable {
    var name: String = ""
    var categoryID: UUID? = nil
    var kind: CommitmentKind? = nil
    var onceOffDueDate: CivilDate? = nil
    var recurringFirstDueDate: CivilDate? = nil
    var recurringActivationDate: CivilDate? = nil
    var recurringFrequency: RecurrenceFrequency? = nil
    /// Raw entered text; blank means no amount, an explicit "0" is an explicit zero (AC-009).
    var amountText: String = ""
    var currencyCode: String? = nil
    var note: String = ""
}

enum CommitmentField: String, Equatable, Sendable, CaseIterable {
    case name
    case category
    case kind
    case dueDate
    case activationDate
    case frequency
    case amount
    case currency
    case note
}

struct CommitmentDraftIssue: Equatable, Sendable {
    let field: CommitmentField
    let message: String
}

/// Form content that passed every required-field, date and amount rule.
struct ValidatedCommitment: Equatable, Sendable {
    let name: String
    let categoryID: UUID
    let kind: CommitmentKind
    /// Once-off due date, or the recurring first due date that anchors the schedule.
    let dueDate: CivilDate
    /// Recurring only; stored independently of the first due date (AC-007).
    let activationDate: CivilDate?
    let frequency: RecurrenceFrequency?
    let amount: DecimalAmount?
    let note: String?
}

enum CommitmentDraftValidation {
    /// Every validation issue in field order. An empty result means the draft is valid.
    static func issues(in draft: CommitmentDraft) -> [CommitmentDraftIssue] {
        var issues: [CommitmentDraftIssue] = []

        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(CommitmentDraftIssue(field: .name, message: "Enter a name for the commitment."))
        }
        if draft.categoryID == nil {
            issues.append(CommitmentDraftIssue(field: .category, message: "Choose a category."))
        }

        switch draft.kind {
        case .none:
            issues.append(CommitmentDraftIssue(field: .kind, message: "Choose once-off or recurring."))
        case .onceOff:
            if draft.onceOffDueDate == nil {
                issues.append(CommitmentDraftIssue(field: .dueDate, message: "Choose the due date."))
            }
        case .recurring:
            if draft.recurringActivationDate == nil {
                issues.append(CommitmentDraftIssue(field: .activationDate, message: "Choose when the commitment starts."))
            }
            if draft.recurringFirstDueDate == nil {
                issues.append(CommitmentDraftIssue(field: .dueDate, message: "Choose the first due date."))
            }
            if draft.recurringFrequency == nil {
                issues.append(CommitmentDraftIssue(field: .frequency, message: "Choose how often it repeats."))
            }
        }

        let amountText = draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !amountText.isEmpty {
            guard let currencyCode = draft.currencyCode else {
                issues.append(CommitmentDraftIssue(field: .currency, message: "Choose a currency for the amount."))
                return issues
            }
            switch CurrencyPrecision.validate(amountText, currencyCode: currencyCode) {
            case .success(let amount):
                // A commitment is money owed, so a negative amount is not a value the app can
                // use: it would quietly reduce what the month asks for. Zero stays valid - an
                // explicitly entered zero is a recorded decision (Decision 81, AC-009) - so the
                // message offers zero rather than claiming the amount must be above it.
                if amount.canonicalValue.hasPrefix("-") {
                    issues.append(CommitmentDraftIssue(
                        field: .amount,
                        message: "Enter zero or a positive amount, for example 0 or 1250.50."
                    ))
                }
            case .failure(.unsupportedCurrency):
                issues.append(CommitmentDraftIssue(field: .currency, message: "That currency is not supported yet."))
            case .failure(.tooManyFractionDigits(_, let allowed)):
                issues.append(CommitmentDraftIssue(
                    field: .amount,
                    message: allowed == 0
                        ? "\(currencyCode) amounts do not use decimal places."
                        : "\(currencyCode) amounts use at most \(allowed) decimal places."
                ))
            case .failure(.ambiguousSeparator):
                // Says what to type, because the text looks reasonable and the person cannot tell from
                // "enter it as a number" which reading the app refused (#467).
                issues.append(CommitmentDraftIssue(
                    field: .amount,
                    message: "That comma could be a thousands separator or a decimal point. Type the amount without it, or group every three digits, for example 1234567 or 1,234,567."
                ))
            case .failure(.invalidNumber):
                issues.append(CommitmentDraftIssue(field: .amount, message: "Enter the amount as a number, for example 1250 or 1250.50."))
            }
        }
        return issues
    }

    /// The validated form content, or nil while any issue exists.
    static func validated(_ draft: CommitmentDraft) -> ValidatedCommitment? {
        guard issues(in: draft).isEmpty, let kind = draft.kind, let categoryID = draft.categoryID else {
            return nil
        }

        let dueDate: CivilDate?
        let activationDate: CivilDate?
        let frequency: RecurrenceFrequency?
        switch kind {
        case .onceOff:
            dueDate = draft.onceOffDueDate
            activationDate = nil
            frequency = nil
        case .recurring:
            dueDate = draft.recurringFirstDueDate
            activationDate = draft.recurringActivationDate
            frequency = draft.recurringFrequency
        }
        guard let dueDate else { return nil }

        var amount: DecimalAmount? = nil
        let amountText = draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !amountText.isEmpty {
            guard let currencyCode = draft.currencyCode,
                  case .success(let parsed) = CurrencyPrecision.validate(amountText, currencyCode: currencyCode) else {
                return nil
            }
            amount = parsed
        }

        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return ValidatedCommitment(
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            categoryID: categoryID,
            kind: kind,
            dueDate: dueDate,
            activationDate: activationDate,
            frequency: frequency,
            amount: amount,
            note: trimmedNote.isEmpty ? nil : draft.note
        )
    }
}
