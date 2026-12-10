import Foundation
import SwiftData

/// FIN-07 (issue #82): the manual register. One actual financial movement at a time, recorded by the
/// user, with no bank connection anywhere in the path. FIN-02 section 5.7 defines the record and
/// PRD-002 rule 4.7 the semantics; the rules that run through all of it:
/// - An amount is always positive and its currency is the one the movement happened in.
/// - A movement belongs to the accounting period its own date falls in.
/// - A movement is counted once: a refund offsets the expense it names, a transfer counts as neither
///   income nor expense, and a payment linked to a commitment is spending, not capacity.
/// - A movement dated inside a completed period is history and only the amendment flow may change it.

// MARK: - Draft

/// What the register form collects. Amount and date stay optional so validation can say which field
/// is missing rather than inventing a default.
struct TransactionDraft: Equatable {
    var kind: TransactionKind = .expense
    var amount: DecimalAmount?
    var date: CivilDate?
    var descriptionText: String = ""
    var categoryID: UUID?
    var note: String = ""
    /// Income only: the expectation this receipt answers (FIN-03).
    var linkedExpectedEventID: UUID?
    /// Expense only: the commitment this payment is toward (FIN-06 reads the state from it).
    var linkedCommitmentID: UUID?
    /// Refund only: the expense being offset.
    var refundedTransactionID: UUID?
}

// MARK: - Actuals

/// What the period's movements add up to, per currency. Income is kept apart from expense, a refund
/// reduces the expense it belongs to, and a transfer is counted but excluded from both totals
/// (rule 4.7).
struct TransactionActuals: Equatable {
    var income: [String: Decimal] = [:]
    /// Net of refunds: an expense minus the refunds that offset it.
    var expenses: [String: Decimal] = [:]
    /// Net expense per category per currency, which is what budget-versus-actual reads (FIN-09).
    var byCategory: [UUID: [String: Decimal]] = [:]
    var expenseCount: Int = 0
    var refundCount: Int = 0
    var transferCount: Int = 0

    var currencyCodes: [String] {
        var codes = Set(income.keys)
        codes.formUnion(expenses.keys)
        return codes.sorted()
    }
}

// MARK: - Errors

enum TransactionError: Error, Equatable {
    case transactionNotFound
    case descriptionRequired
    case amountRequired
    case amountNotPositive
    case invalidAmountText
    case dateRequired
    case categoryRequired(kind: TransactionKind)
    case categoryNotAllowed(kind: TransactionKind)
    case categoryNotFound
    case commitmentLinkOnlyOnAnExpense
    case incomeLinkOnlyOnIncome
    case refundNeedsTheExpenseItOffsets
    case refundTargetMustBeAnExpense
    case refundMustMatchTheExpense
    case refundExceedsTheExpense(remainingCanonical: String, currencyCode: String)
    case expenseHasRefunds
    case expenseIsFixedByItsRefunds
    case linkedExpectationNotFound
    case linkedCommitmentNotFound
    /// A transfer is two linked records, one out and one in, and a pair needs the accounts that
    /// arrive with FIN-19. Until then the register refuses the kind with this reason rather than
    /// storing a one-sided movement that would look like an expense or an income.
    case transfersNeedFinancialAccounts
    case completedPeriodRequiresAmendment
    case possibleDuplicate(existingIDs: [UUID])
    case invalidAccountingDay
}

// MARK: - Rules

enum TransactionRules {
    static func period(containing date: CivilDate, accountingDay: Int) throws -> AccountingPeriod {
        guard (1...31).contains(accountingDay) else { throw TransactionError.invalidAccountingDay }
        return try AccountingCalendarEngine.period(containing: date, accountingDay: accountingDay)
    }

    /// The description is what the movement was: required, trimmed, and not a blank string.
    static func validatedDescription(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TransactionError.descriptionRequired }
        return trimmed
    }

    static func validatedAmount(_ amount: DecimalAmount?) throws -> DecimalAmount {
        guard let amount else { throw TransactionError.amountRequired }
        guard amount.decimalValue > 0 else { throw TransactionError.amountNotPositive }
        return amount
    }

    /// Expense and refund carry a category; income and transfer carry none (section 5.7).
    static func validateCategory(_ categoryID: UUID?, kind: TransactionKind) throws {
        switch kind {
        case .expense, .refund:
            guard categoryID != nil else { throw TransactionError.categoryRequired(kind: kind) }
        case .income, .transfer:
            guard categoryID == nil else { throw TransactionError.categoryNotAllowed(kind: kind) }
        }
    }
}

// MARK: - Management

@MainActor
enum TransactionManagement {
    // MARK: Reading

    static func transaction(id: UUID, in context: ModelContext) throws -> TransactionRecord? {
        let target = id
        return try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.id == target }
        )).first
    }

    static func transactions(in context: ModelContext) throws -> [TransactionRecord] {
        try context.fetch(FetchDescriptor<TransactionRecord>(
            sortBy: [SortDescriptor(\.dateISO, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)]
        ))
    }

    /// Every movement dated inside the period, newest first.
    static func transactions(in period: AccountingPeriod, in context: ModelContext) throws -> [TransactionRecord] {
        let start = period.startDate.iso8601
        return try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.periodStartISO == start },
            sortBy: [SortDescriptor(\.dateISO, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)]
        ))
    }

    /// The register's filters: period, kind, category and a text search over the description and the
    /// note. Empty text means no text filter, never "match nothing".
    static func transactions(
        in period: AccountingPeriod,
        kind: TransactionKind? = nil,
        categoryID: UUID? = nil,
        searchText: String = "",
        in context: ModelContext
    ) throws -> [TransactionRecord] {
        let rows = try transactions(in: period, in: context)
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return rows.filter { row in
            if let kind, row.kindRawValue != kind.rawValue { return false }
            if let categoryID, row.categoryID != categoryID { return false }
            guard !needle.isEmpty else { return true }
            if row.descriptionText.lowercased().contains(needle) { return true }
            return (row.note ?? "").lowercased().contains(needle)
        }
    }

    /// Movements that look like this draft: same kind, amount, currency and date. Nothing is ever
    /// merged or dropped on a match: the caller asks the user to confirm or keep both (rule 4.7).
    static func possibleDuplicates(
        for draft: TransactionDraft,
        in context: ModelContext
    ) throws -> [TransactionRecord] {
        guard let amount = draft.amount, let date = draft.date else { return [] }
        let dateISO = date.iso8601
        let kindRawValue = draft.kind.rawValue
        let canonical = amount.canonicalValue
        let currencyCode = amount.currencyCode
        return try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate {
                $0.kindRawValue == kindRawValue
                    && $0.amountCanonical == canonical
                    && $0.currencyCode == currencyCode
                    && $0.dateISO == dateISO
            }
        ))
    }

    // MARK: Writing

    @discardableResult
    static func create(
        _ draft: TransactionDraft,
        confirmDuplicate: Bool = false,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> TransactionRecord {
        let validated = try validate(draft, accountingDay: accountingDay, in: context)

        if !confirmDuplicate {
            let duplicates = try possibleDuplicates(for: draft, in: context)
            if !duplicates.isEmpty {
                throw TransactionError.possibleDuplicate(existingIDs: duplicates.map(\.id))
            }
        }

        let record = TransactionRecord(
            kindRawValue: validated.kind.rawValue,
            amountCanonical: validated.amount.canonicalValue,
            currencyCode: validated.amount.currencyCode,
            dateISO: validated.date.iso8601,
            periodStartISO: validated.period.startDate.iso8601,
            periodEndISO: validated.period.endDate.iso8601,
            categoryID: validated.categoryID,
            linkedExpectedEventID: validated.linkedExpectedEventID,
            linkedCommitmentID: validated.linkedCommitmentID,
            linkedTransactionID: validated.refundedTransactionID,
            descriptionText: validated.descriptionText,
            note: validated.note,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Edits an open-period movement in place. Redating re-derives the period pair, and both the old
    /// and the new period must be open: a movement may not leave or enter history.
    static func update(
        id: UUID,
        with draft: TransactionDraft,
        confirmDuplicate: Bool = false,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard let record = try transaction(id: id, in: context) else {
            throw TransactionError.transactionNotFound
        }
        guard let currentPeriod = record.period else { throw TransactionError.transactionNotFound }
        guard try !IncomeManagement.isCompleted(currentPeriod, in: context) else {
            throw TransactionError.completedPeriodRequiresAmendment
        }
        // An expense that refunds point at is fixed in the three fields those refunds must match:
        // changing its amount, currency or category would leave the pair disagreeing about what was
        // spent. Its words and its date stay editable, and the refunds can be removed to free it.
        if !(try refundsAgainst(id: id, in: context)).isEmpty {
            let sameAmount = draft.amount?.canonicalValue == record.amountCanonical
                && draft.amount?.currencyCode == record.currencyCode
            let sameCategory = draft.categoryID == record.categoryID
            guard sameAmount, sameCategory else {
                throw TransactionError.expenseIsFixedByItsRefunds
            }
        }
        let validated = try validate(
            draft,
            accountingDay: accountingDay,
            excludingRefundID: record.kindRawValue == TransactionKind.refund.rawValue ? id : nil,
            in: context
        )

        if !confirmDuplicate {
            let duplicates = try possibleDuplicates(for: draft, in: context)
            if duplicates.contains(where: { $0.id != id }) {
                throw TransactionError.possibleDuplicate(existingIDs: duplicates.filter { $0.id != id }.map(\.id))
            }
        }

        try context.transaction {
            apply(validated, to: record, now: now)
        }
    }

    /// Writes a validated draft onto a record. Shared by the open-period edit and by the amendment
    /// path, so a closed-period correction and an open-period edit can never drift apart.
    static func apply(_ validated: ValidatedTransaction, to record: TransactionRecord, now: Date) {
        record.kindRawValue = validated.kind.rawValue
        record.amountCanonical = validated.amount.canonicalValue
        record.currencyCode = validated.amount.currencyCode
        record.dateISO = validated.date.iso8601
        record.periodStartISO = validated.period.startDate.iso8601
        record.periodEndISO = validated.period.endDate.iso8601
        record.categoryID = validated.categoryID
        record.linkedExpectedEventID = validated.linkedExpectedEventID
        record.linkedCommitmentID = validated.linkedCommitmentID
        record.linkedTransactionID = validated.refundedTransactionID
        record.descriptionText = validated.descriptionText
        record.note = validated.note
        record.updatedAt = now
    }

    static func delete(id: UUID, in context: ModelContext) throws {
        guard let record = try transaction(id: id, in: context) else {
            throw TransactionError.transactionNotFound
        }
        guard let period = record.period else { throw TransactionError.transactionNotFound }
        guard try !IncomeManagement.isCompleted(period, in: context) else {
            throw TransactionError.completedPeriodRequiresAmendment
        }
        // A refund points at the expense it offsets, so the expense cannot leave while the refund is
        // there: the pair is one fact and is removed from the refund end first.
        let refundsAgainstIt = try context.fetch(FetchDescriptor<TransactionRecord>()).filter {
            $0.linkedTransactionID == record.id
        }
        guard refundsAgainstIt.isEmpty else {
            throw TransactionError.expenseHasRefunds
        }
        try context.transaction {
            context.delete(record)
        }
    }

    // MARK: Actuals

    /// What the period actually holds, per currency and per category. Transfers are counted and kept
    /// out of both totals; refunds reduce the expense they belong to and are never income (rule 4.7).
    static func actuals(in period: AccountingPeriod, in context: ModelContext) throws -> TransactionActuals {
        var totals = TransactionActuals()
        for row in try transactions(in: period, in: context) {
            guard let amount = row.amount, let kind = row.kind else { continue }
            switch kind {
            case .income:
                totals.income[amount.currencyCode, default: 0] += amount.decimalValue
            case .expense:
                totals.expenseCount += 1
                totals.expenses[amount.currencyCode, default: 0] += amount.decimalValue
                if let categoryID = row.categoryID {
                    totals.byCategory[categoryID, default: [:]][amount.currencyCode, default: 0] += amount.decimalValue
                }
            case .refund:
                totals.refundCount += 1
                totals.expenses[amount.currencyCode, default: 0] -= amount.decimalValue
                if let categoryID = row.categoryID {
                    totals.byCategory[categoryID, default: [:]][amount.currencyCode, default: 0] -= amount.decimalValue
                }
            case .transfer:
                totals.transferCount += 1
            }
        }
        return totals
    }

    /// One category's net expense in the period, per currency. A category with nothing recorded is
    /// unplanned spending's opposite: absent, not zero (rule 4.4's discipline applied to actuals).
    static func categoryActual(
        categoryID: UUID,
        in period: AccountingPeriod,
        in context: ModelContext
    ) throws -> [String: Decimal] {
        try actuals(in: period, in: context).byCategory[categoryID] ?? [:]
    }

    // MARK: Refunds

    /// How much of an expense has already been refunded, leaving out the refund being edited.
    static func refundedTotal(
        of expenseID: UUID,
        excluding refundID: UUID? = nil,
        in context: ModelContext
    ) throws -> Decimal {
        try refundsAgainst(id: expenseID, in: context)
            .filter { $0.id != refundID }
            .reduce(Decimal(0)) { total, row in
                total + (row.amount?.decimalValue ?? 0)
            }
    }

    /// The refunds that point at a movement, which is what makes it an expense with history.
    static func refundsAgainst(id: UUID, in context: ModelContext) throws -> [TransactionRecord] {
        let target = id
        return try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.linkedTransactionID == target }
        )).filter { $0.kindRawValue == TransactionKind.refund.rawValue }
    }

    // MARK: Validation

    struct ValidatedTransaction {
        let kind: TransactionKind
        let amount: DecimalAmount
        let date: CivilDate
        let period: AccountingPeriod
        let descriptionText: String
        let categoryID: UUID?
        let note: String?
        let linkedExpectedEventID: UUID?
        let linkedCommitmentID: UUID?
        let refundedTransactionID: UUID?
    }

    static func validate(
        _ draft: TransactionDraft,
        accountingDay: Int,
        excludingRefundID: UUID? = nil,
        allowsCompletedPeriod: Bool = false,
        in context: ModelContext
    ) throws -> ValidatedTransaction {
        let kind = draft.kind
        // FIN-07 refuses the transfer kind outright: a transfer is exactly two linked records, one
        // out and one in, and a pair needs the accounts that arrive with FIN-19. Until then this is a
        // refusal rather than a one-sided movement that would look like an expense or an income.
        guard kind != .transfer else { throw TransactionError.transfersNeedFinancialAccounts }

        let descriptionText = try TransactionRules.validatedDescription(draft.descriptionText)
        let amount = try TransactionRules.validatedAmount(draft.amount)
        guard let date = draft.date else { throw TransactionError.dateRequired }
        let period = try TransactionRules.period(containing: date, accountingDay: accountingDay)
        // The amendment path owns completed periods, so it validates with this check lifted and its
        // own precondition in front of it (TransactionAmendmentManagement).
        if !allowsCompletedPeriod {
            guard try !IncomeManagement.isCompleted(period, in: context) else {
                throw TransactionError.completedPeriodRequiresAmendment
            }
        }
        try TransactionRules.validateCategory(draft.categoryID, kind: kind)

        if let categoryID = draft.categoryID {
            guard let category = try FinancialCategoryManagement.record(id: categoryID, in: context) else {
                throw TransactionError.categoryNotFound
            }
            // The category must exist, must not be archived, and must permit an expense or refund.
            try FinancialCategoryRules.validate(category, for: .expenseTransaction)
        }

        switch kind {
        case .income:
            guard draft.linkedCommitmentID == nil else {
                throw TransactionError.commitmentLinkOnlyOnAnExpense
            }
            if let eventID = draft.linkedExpectedEventID {
                guard try IncomeManagement.event(id: eventID, in: context) != nil else {
                    throw TransactionError.linkedExpectationNotFound
                }
            }
        case .expense:
            guard draft.linkedExpectedEventID == nil else {
                throw TransactionError.incomeLinkOnlyOnIncome
            }
            guard draft.refundedTransactionID == nil else {
                throw TransactionError.refundNeedsTheExpenseItOffsets
            }
            if let commitmentID = draft.linkedCommitmentID {
                let commitmentIDValue = commitmentID
                let matches = try context.fetch(FetchDescriptor<CommitmentRecord>(
                    predicate: #Predicate { $0.id == commitmentIDValue }
                ))
                guard !matches.isEmpty else { throw TransactionError.linkedCommitmentNotFound }
            }
        case .refund:
            guard draft.linkedExpectedEventID == nil else {
                throw TransactionError.incomeLinkOnlyOnIncome
            }
            guard draft.linkedCommitmentID == nil else {
                throw TransactionError.commitmentLinkOnlyOnAnExpense
            }
            guard let refundedID = draft.refundedTransactionID else {
                throw TransactionError.refundNeedsTheExpenseItOffsets
            }
            guard let original = try transaction(id: refundedID, in: context) else {
                throw TransactionError.transactionNotFound
            }
            guard original.kindRawValue == TransactionKind.expense.rawValue else {
                throw TransactionError.refundTargetMustBeAnExpense
            }
            guard original.categoryID == draft.categoryID else {
                throw TransactionError.refundMustMatchTheExpense
            }
            guard original.currencyCode == amount.currencyCode else {
                throw TransactionError.refundMustMatchTheExpense
            }
            // Refunds may not add up to more than the expense they offset: the pair is one fact, and
            // refunding past it would report money the user never spent (FIN-02 section 5.7).
            let originalAmount = original.amount?.decimalValue ?? 0
            let alreadyRefunded = try refundedTotal(of: original.id, excluding: excludingRefundID, in: context)
            let remaining = originalAmount - alreadyRefunded
            guard amount.decimalValue <= remaining else {
                throw TransactionError.refundExceedsTheExpense(
                    remainingCanonical: (remaining as NSDecimalNumber).stringValue,
                    currencyCode: original.currencyCode
                )
            }
        case .transfer:
            break
        }

        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return ValidatedTransaction(
            kind: kind,
            amount: amount,
            date: date,
            period: period,
            descriptionText: descriptionText,
            categoryID: draft.categoryID,
            note: trimmedNote.isEmpty ? nil : trimmedNote,
            linkedExpectedEventID: kind == .income ? draft.linkedExpectedEventID : nil,
            linkedCommitmentID: kind == .expense ? draft.linkedCommitmentID : nil,
            refundedTransactionID: kind == .refund ? draft.refundedTransactionID : nil
        )
    }
}
