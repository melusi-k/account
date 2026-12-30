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
    /// Expense only: the savings goal this contribution is toward (FIN-11 reads progress from it).
    /// A contribution is spending in a savings category, never a transfer: it leaves an account and
    /// is counted once, in the category's actual.
    var linkedSavingsGoalID: UUID?
    /// Refund only: the expense being offset.
    var refundedTransactionID: UUID?
    /// The account the money moved in or out of (FIN-19). Optional: a movement can be recorded
    /// before the user sets any accounts up.
    var accountID: UUID?
}

/// What a transfer collects. A transfer is a pair of records, so it is never built from a single
/// draft: the two ends are stated here and written together (FIN-02 section 6.1).
struct TransferDraft: Equatable {
    var fromAccountID: UUID?
    var toAccountID: UUID?
    /// What leaves the source account, in that account's currency.
    var amount: DecimalAmount?
    /// What arrives in the destination account, in that account's currency. Required when the two
    /// accounts hold different currencies, and it must equal the amount when they do not.
    var receivedAmount: DecimalAmount?
    var date: CivilDate?
    var descriptionText: String = ""
    var note: String = ""
}

/// What a multi-currency transfer recorded, kept on both sides. The user states both ends, so the
/// rate here is the one those two amounts imply: no provider rate is invented for a movement the
/// user typed (FIN-02 section 5.7).
struct TransferConversionEvidence: Codable, Equatable, Sendable {
    var fromCurrency: String
    var fromAmountCanonical: String
    var toCurrency: String
    var toAmountCanonical: String
    /// The multiplier that turns the source amount into the received amount, as a canonical string.
    var impliedRate: String
    /// "userEntered": the two amounts are what the user recorded, not a fetched quote.
    var origin: String
    var recordedAt: Date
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
    /// How many rows each income total was summed from, per currency. Counted in the same pass as the
    /// totals, so a stated total and the count it rests on can never disagree (#89).
    var incomeRowCount: [String: Int] = [:]
    /// How many rows each expense total rests on, per currency: the expenses plus the refunds that
    /// offset them, because both move the net figure.
    var expenseRowCount: [String: Int] = [:]
    /// Income rows the reader had to skip because their amount string does not parse. A receipt in
    /// this count is money the register recorded and the income total does not hold.
    var unreadableIncomeRowCount: Int = 0
    /// Expense rows the reader had to skip because their amount string does not parse. An expense in
    /// this count is money the register recorded and the spending totals do not hold.
    var unreadableExpenseRowCount: Int = 0
    /// Rows whose kind does not parse, so the reader cannot tell whether they are receipts. Counted
    /// separately from the income rows because a row of unknown kind may or may not be one.
    var unreadableKindRowCount: Int = 0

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
    case ambiguousAmountSeparator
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
    // FIN-11: savings goals.
    case savingsLinkOnlyOnAnExpense
    case linkedSavingsGoalNotFound
    case savingsGoalNeedsASavingsCategory
    // FIN-19: accounts and transfers.
    case accountNotFound
    case accountArchived
    case accountCurrencyMismatch
    case transferMustBeRecordedAsAPair
    case transferSideCannotBeEdited
    case transferNeedsTwoAccounts
    case transferAccountsMustDiffer
    case transferNeedsTheReceivedAmount
    case transferAmountsMustMatch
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

    /// The kind/category matrix at the canonical write boundary (section 5.7, #361).
    ///
    /// Expense and refund require a category. Income may carry one, and that is deliberately
    /// permissive rather than required: income transactions already in someone's store carry none, and
    /// a rule that demanded one would invalidate them to no benefit. A transfer never carries one.
    ///
    /// This is the presence half of the rule. The kind half is `categoryUse(for:categoryKind:)` and
    /// `FinancialCategoryRules.validate`, which refuse a category whose kind does not permit the use
    /// this movement makes of it.
    static func validateCategory(_ categoryID: UUID?, kind: TransactionKind) throws {
        switch kind {
        case .expense, .refund:
            guard categoryID != nil else { throw TransactionError.categoryRequired(kind: kind) }
        case .income:
            break
        case .transfer:
            guard categoryID == nil else { throw TransactionError.categoryNotAllowed(kind: kind) }
        }
    }

    /// Which use a category is being put to, decided by the movement's kind rather than the
    /// category's.
    ///
    /// It used to be decided by the category alone, which worked only while income could not carry one:
    /// an income transaction with an income category would have been validated as an expense use and
    /// refused. The savings case stays because a contribution to a savings goal is recorded as an
    /// expense carrying a savings category (FIN-11), and that category's permitted use is its own.
    /// `categoryKind` is optional because a stored category parses its kind from a raw value and that
    /// parse can be nil. A nil kind falls through to the expense use, where
    /// `FinancialCategoryRules.validate` refuses it as an unknown kind rather than guessing.
    static func categoryUse(
        for kind: TransactionKind,
        categoryKind: FinancialCategoryKind?
    ) -> FinancialCategoryUse {
        switch kind {
        case .income:
            return .incomeTransaction
        case .expense, .refund:
            return categoryKind == .savings ? .savingsContribution : .expenseTransaction
        case .transfer:
            return .transfer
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
        accountID: UUID? = nil,
        searchText: String = "",
        in context: ModelContext
    ) throws -> [TransactionRecord] {
        let rows = try transactions(in: period, in: context)
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return rows.filter { row in
            if let kind, row.kindRawValue != kind.rawValue { return false }
            if let categoryID, row.categoryID != categoryID { return false }
            if let accountID, row.accountID != accountID { return false }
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
            accountID: validated.accountID,
            categoryID: validated.categoryID,
            linkedExpectedEventID: validated.linkedExpectedEventID,
            linkedCommitmentID: validated.linkedCommitmentID,
            linkedSavingsGoalID: validated.linkedSavingsGoalID,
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
        // A transfer is one fact with two ends: editing one end would leave the pair disagreeing, so
        // the pair is removed and recorded again instead (FIN-02 section 6.1).
        guard record.kindRawValue != TransactionKind.transfer.rawValue else {
            throw TransactionError.transferSideCannotBeEdited
        }
        // An expense that refunds point at is frozen, and the amendment path holds to the same check.
        try assertRefundFreezeHolds(draft, against: record, in: context)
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
        record.accountID = validated.accountID
        record.linkedExpectedEventID = validated.linkedExpectedEventID
        record.linkedCommitmentID = validated.linkedCommitmentID
        // The savings link is assigned like every other link, so an edit can add it, move it, or
        // clear it. Leaving it out let a screen turn an expense into a contribution and store
        // nothing, and let a contribution move out of its savings category while keeping the link,
        // which reported ordinary spending as a saving (FIN-11).
        record.linkedSavingsGoalID = validated.linkedSavingsGoalID
        record.linkedTransactionID = validated.refundedTransactionID
        record.descriptionText = validated.descriptionText
        record.note = validated.note
        record.updatedAt = now
    }

    static func delete(
        id: UUID,
        in context: ModelContext,
        evidence: PaymentEvidenceStore = PaymentEvidenceStore()
    ) throws {
        guard let record = try transaction(id: id, in: context) else {
            throw TransactionError.transactionNotFound
        }
        guard let period = record.period else { throw TransactionError.transactionNotFound }
        guard try !IncomeManagement.isCompleted(period, in: context) else {
            throw TransactionError.completedPeriodRequiresAmendment
        }
        // A transfer is one fact with two ends: removing one end removes the pair, and only while
        // both periods are open (FIN-02 section 6.1).
        if record.kindRawValue == TransactionKind.transfer.rawValue {
            let counterpart = try transferCounterpart(of: record, in: context)
            if let counterpart {
                guard let otherPeriod = counterpart.period else { throw TransactionError.transactionNotFound }
                guard try !IncomeManagement.isCompleted(otherPeriod, in: context) else {
                    throw TransactionError.completedPeriodRequiresAmendment
                }
            }
            try context.transaction {
                if let counterpart { context.delete(counterpart) }
                context.delete(record)
            }
            // #286: a payment's proof goes with it. The files are not part of the store, so nothing
            // else would ever remove them, and the sweep is a backstop rather than the rule.
            try? evidence.removeAll(for: record.id)
            if let counterpart { try? evidence.removeAll(for: counterpart.id) }
            return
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
        try? evidence.removeAll(for: record.id)
    }

    // MARK: Actuals

    /// What the period actually holds, per currency and per category. Transfers are counted and kept
    /// out of both totals; refunds reduce the expense they belong to and are never income (rule 4.7).
    static func actuals(in period: AccountingPeriod, in context: ModelContext) throws -> TransactionActuals {
        var totals = TransactionActuals()
        for row in try transactions(in: period, in: context) {
            // A row the reader cannot read is counted, not dropped in silence: income totals that
            // leave a receipt out must not present themselves as complete (FIN-09).
            guard let kind = row.kind else {
                totals.unreadableKindRowCount += 1
                continue
            }
            guard let amount = row.amount else {
                if kind == .income {
                    totals.unreadableIncomeRowCount += 1
                } else if kind == .expense {
                    totals.unreadableExpenseRowCount += 1
                }
                continue
            }
            switch kind {
            case .income:
                totals.income[amount.currencyCode, default: 0] += amount.decimalValue
                totals.incomeRowCount[amount.currencyCode, default: 0] += 1
            case .expense:
                totals.expenseCount += 1
                totals.expenses[amount.currencyCode, default: 0] += amount.decimalValue
                totals.expenseRowCount[amount.currencyCode, default: 0] += 1
                if let categoryID = row.categoryID {
                    totals.byCategory[categoryID, default: [:]][amount.currencyCode, default: 0] += amount.decimalValue
                }
            case .refund:
                totals.refundCount += 1
                totals.expenses[amount.currencyCode, default: 0] -= amount.decimalValue
                totals.expenseRowCount[amount.currencyCode, default: 0] += 1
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

    /// The freeze refunds put on the expense they name. While a refund points at an expense, that
    /// expense cannot change its kind, amount, currency or category: a refund must name an expense,
    /// in the same currency and category, for no more than the expense records, so every one of those
    /// fields is a fact the refunds depend on. The kind is one of them because changing the expense
    /// into a refund would leave the refunds naming something that is no longer an expense. Words,
    /// note, date and account stay editable, and removing the refunds frees the movement.
    ///
    /// The open-period edit and the amendment path both call this, so a closed-period correction can
    /// never be allowed something an open-period edit is refused, which is exactly how the kind came
    /// to be missing from the freeze in the first place.
    static func assertRefundFreezeHolds(
        _ draft: TransactionDraft,
        against record: TransactionRecord,
        in context: ModelContext
    ) throws {
        guard !(try refundsAgainst(id: record.id, in: context)).isEmpty else { return }
        let sameKind = draft.kind.rawValue == record.kindRawValue
        let sameAmount = draft.amount?.canonicalValue == record.amountCanonical
            && draft.amount?.currencyCode == record.currencyCode
        let sameCategory = draft.categoryID == record.categoryID
        guard sameKind, sameAmount, sameCategory else {
            throw TransactionError.expenseIsFixedByItsRefunds
        }
    }

    /// The refunds that point at a movement, which is what makes it an expense with history.
    static func refundsAgainst(id: UUID, in context: ModelContext) throws -> [TransactionRecord] {
        let target = id
        return try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.linkedTransactionID == target }
        )).filter { $0.kindRawValue == TransactionKind.refund.rawValue }
    }

    // MARK: Transfers

    /// The other end of a transfer, when its link resolves.
    static func transferCounterpart(
        of record: TransactionRecord,
        in context: ModelContext
    ) throws -> TransactionRecord? {
        guard let linked = record.linkedTransactionID else { return nil }
        return try transaction(id: linked, in: context)
    }

    /// Writes both ends of a transfer in one store transaction, so a half-written transfer cannot
    /// exist. Each side keeps its own currency and amount, and a multi-currency pair carries the
    /// evidence the two stated amounts imply (FIN-02 sections 5.7, 6.1 and 7).
    @discardableResult
    static func recordTransfer(
        _ draft: TransferDraft,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> (debit: TransactionRecord, credit: TransactionRecord) {
        let descriptionText = try TransactionRules.validatedDescription(draft.descriptionText)
        let amount = try TransactionRules.validatedAmount(draft.amount)
        guard let date = draft.date else { throw TransactionError.dateRequired }
        let period = try TransactionRules.period(containing: date, accountingDay: accountingDay)
        guard try !IncomeManagement.isCompleted(period, in: context) else {
            throw TransactionError.completedPeriodRequiresAmendment
        }
        guard let fromID = draft.fromAccountID, let toID = draft.toAccountID else {
            throw TransactionError.transferNeedsTwoAccounts
        }
        guard fromID != toID else { throw TransactionError.transferAccountsMustDiffer }
        guard let from = try FinancialAccountManagement.account(id: fromID, in: context) else {
            throw TransactionError.accountNotFound
        }
        guard let to = try FinancialAccountManagement.account(id: toID, in: context) else {
            throw TransactionError.accountNotFound
        }
        guard !from.isArchived, !to.isArchived else { throw TransactionError.accountArchived }
        guard from.currencyCode == amount.currencyCode else { throw TransactionError.accountCurrencyMismatch }

        let received: DecimalAmount
        if let stated = draft.receivedAmount {
            received = stated
        } else {
            guard to.currencyCode == from.currencyCode else {
                throw TransactionError.transferNeedsTheReceivedAmount
            }
            received = amount
        }
        guard received.currencyCode == to.currencyCode else { throw TransactionError.accountCurrencyMismatch }
        guard received.decimalValue > 0 else { throw TransactionError.amountNotPositive }
        if from.currencyCode == to.currencyCode, received.decimalValue != amount.decimalValue {
            throw TransactionError.transferAmountsMustMatch
        }

        let evidenceJSON: String?
        if from.currencyCode == to.currencyCode {
            evidenceJSON = nil
        } else {
            evidenceJSON = try encodeEvidence(TransferConversionEvidence(
                fromCurrency: from.currencyCode,
                fromAmountCanonical: amount.canonicalValue,
                toCurrency: to.currencyCode,
                toAmountCanonical: received.canonicalValue,
                impliedRate: impliedRate(from: amount.decimalValue, to: received.decimalValue),
                origin: "userEntered",
                recordedAt: now
            ))
        }

        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = trimmedNote.isEmpty ? nil : trimmedNote
        let debitID = UUID()
        let creditID = UUID()

        let debit = TransactionRecord(
            id: debitID,
            kindRawValue: TransactionKind.transfer.rawValue,
            amountCanonical: amount.canonicalValue,
            currencyCode: amount.currencyCode,
            dateISO: date.iso8601,
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            accountID: from.id,
            linkedTransactionID: creditID,
            conversionEvidenceJSON: evidenceJSON,
            transferDirectionRawValue: TransferDirection.debit.rawValue,
            descriptionText: descriptionText,
            note: note,
            createdAt: now,
            updatedAt: now
        )
        let credit = TransactionRecord(
            id: creditID,
            kindRawValue: TransactionKind.transfer.rawValue,
            amountCanonical: received.canonicalValue,
            currencyCode: received.currencyCode,
            dateISO: date.iso8601,
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            accountID: to.id,
            linkedTransactionID: debitID,
            conversionEvidenceJSON: evidenceJSON,
            transferDirectionRawValue: TransferDirection.credit.rawValue,
            descriptionText: descriptionText,
            note: note,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(debit)
            context.insert(credit)
        }
        return (debit, credit)
    }

    /// The evidence a pair of stated amounts implies. No provider rate is invented for a movement
    /// the user recorded by hand.
    static func transferEvidence(of record: TransactionRecord) -> TransferConversionEvidence? {
        guard let json = record.conversionEvidenceJSON, let data = json.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(TransferConversionEvidence.self, from: data)
    }

    private static func impliedRate(from source: Decimal, to received: Decimal) -> String {
        guard source != 0 else { return "0" }
        let rate = received / source
        return (rate as NSDecimalNumber).stringValue
    }

    private static func encodeEvidence(_ evidence: TransferConversionEvidence) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(evidence), as: UTF8.self)
    }

    // MARK: Validation

    /// An account, when one is named, must exist, must not be archived, and must hold the
    /// movement's own currency: one currency per account is what makes its balance a sum.
    private static func validatedAccount(
        _ accountID: UUID?,
        currencyCode: String,
        in context: ModelContext
    ) throws -> FinancialAccountRecord? {
        guard let accountID else { return nil }
        guard let account = try FinancialAccountManagement.account(id: accountID, in: context) else {
            throw TransactionError.accountNotFound
        }
        guard !account.isArchived else { throw TransactionError.accountArchived }
        guard account.currencyCode == currencyCode else { throw TransactionError.accountCurrencyMismatch }
        return account
    }

    /// A draft that passed every rule. Internal so the amendment path can validate with exactly the
    /// same rules as an open-period write and then apply the result with `apply`.
    struct ValidatedTransaction {
        let kind: TransactionKind
        let amount: DecimalAmount
        let date: CivilDate
        let period: AccountingPeriod
        let descriptionText: String
        let categoryID: UUID?
        let accountID: UUID?
        let note: String?
        let linkedExpectedEventID: UUID?
        let linkedCommitmentID: UUID?
        let linkedSavingsGoalID: UUID?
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
        // FIN-19 records transfers as a pair of linked records, so one draft can never be a transfer:
        // a single side would be a movement with no counterpart. `recordTransfer` writes both ends in
        // one store transaction.
        guard kind != .transfer else { throw TransactionError.transferMustBeRecordedAsAPair }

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
            // The category must exist, must not be archived, and must permit the use this movement
            // makes of it. A savings category carries contributions rather than ordinary spending,
            // and its own permitted uses say so (FIN-04): validating a contribution as an ordinary
            // expense refuses the one thing a savings category exists for (FIN-11).
            // #361: the use comes from the movement's kind, so an income transaction carrying an
            // income category is validated as income rather than as an expense.
            let use = TransactionRules.categoryUse(for: kind, categoryKind: category.kind)
            try FinancialCategoryRules.validate(category, for: use)
        }

        // An account, when one is named, must exist, must not be archived, and must hold the
        // movement's own currency: one currency per account is what makes its balance a sum
        // (FIN-02 section 5.6).
        let account = try validatedAccount(draft.accountID, currencyCode: amount.currencyCode, in: context)

        switch kind {
        case .income:
            guard draft.linkedCommitmentID == nil else {
                throw TransactionError.commitmentLinkOnlyOnAnExpense
            }
            guard draft.linkedSavingsGoalID == nil else {
                throw TransactionError.savingsLinkOnlyOnAnExpense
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
            // A contribution is a savings movement, so it names a goal that exists and sits in a
            // savings-kind category. Both are checked here rather than at the screen, so no path can
            // record a contribution the review cannot read back (FIN-11).
            if let goalID = draft.linkedSavingsGoalID {
                let goalIDValue = goalID
                let goals = try context.fetch(FetchDescriptor<SavingsGoalRecord>(
                    predicate: #Predicate { $0.id == goalIDValue }
                ))
                guard !goals.isEmpty else { throw TransactionError.linkedSavingsGoalNotFound }
                guard let categoryID = draft.categoryID,
                      let category = try FinancialCategoryManagement.record(id: categoryID, in: context),
                      category.kind == .savings
                else { throw TransactionError.savingsGoalNeedsASavingsCategory }
            }
        case .refund:
            guard draft.linkedExpectedEventID == nil else {
                throw TransactionError.incomeLinkOnlyOnIncome
            }
            guard draft.linkedCommitmentID == nil else {
                throw TransactionError.commitmentLinkOnlyOnAnExpense
            }
            guard draft.linkedSavingsGoalID == nil else {
                throw TransactionError.savingsLinkOnlyOnAnExpense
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
            accountID: account?.id,
            note: trimmedNote.isEmpty ? nil : trimmedNote,
            linkedExpectedEventID: kind == .income ? draft.linkedExpectedEventID : nil,
            linkedCommitmentID: kind == .expense ? draft.linkedCommitmentID : nil,
            linkedSavingsGoalID: kind == .expense ? draft.linkedSavingsGoalID : nil,
            refundedTransactionID: kind == .refund ? draft.refundedTransactionID : nil
        )
    }
}
