import Foundation
import SwiftData

// FIN-11 (issue #86): savings goals and the contributions toward them. A goal is an intention; a
// contribution is a record. Progress is never stored: it is read from the contributions linked to the
// goal, so the number on the screen and the number in the register cannot disagree.

enum SavingsGoalError: Error, Equatable {
    case nameRequired
    case goalNotFound
    case targetNeedsACurrency
    case targetNotReadable
    case targetNotPositive
}

/// What a screen collects for a new or edited goal. Every field beyond the name is optional, because
/// an open-ended goal with no amount and no date is a real goal.
struct SavingsGoalDraft: Equatable {
    var name: String = ""
    var targetAmountText: String = ""
    var currencyCode: String = ""
    var targetDate: CivilDate?
}

@MainActor
enum SavingsGoalManagement {
    // MARK: Reading

    /// The goals the user can see, newest last. Archived goals are history and are left out unless
    /// they are asked for: a finished goal keeps its contributions readable either way.
    static func goals(in context: ModelContext, includeArchived: Bool = false) throws -> [SavingsGoalRecord] {
        let stored = try context.fetch(FetchDescriptor<SavingsGoalRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        ))
        return includeArchived ? stored : stored.filter { !$0.isArchived }
    }

    static func goal(id: UUID, in context: ModelContext) throws -> SavingsGoalRecord? {
        let target = id
        return try context.fetch(FetchDescriptor<SavingsGoalRecord>(
            predicate: #Predicate { $0.id == target }
        )).first
    }

    // MARK: Writing

    @discardableResult
    static func createGoal(
        _ draft: SavingsGoalDraft,
        in context: ModelContext,
        now: Date = .now
    ) throws -> SavingsGoalRecord {
        let name = try validatedName(draft.name)
        let target = try validatedTarget(draft)
        let record = SavingsGoalRecord(
            name: name,
            targetAmountCanonical: target?.canonicalValue,
            currencyCode: target?.currencyCode,
            targetDateISO: draft.targetDate?.iso8601,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    static func updateGoal(
        id: UUID,
        with draft: SavingsGoalDraft,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard let record = try goal(id: id, in: context) else { throw SavingsGoalError.goalNotFound }
        let name = try validatedName(draft.name)
        let target = try validatedTarget(draft)
        try context.transaction {
            record.name = name
            record.targetAmountCanonical = target?.canonicalValue
            record.currencyCode = target?.currencyCode
            record.targetDateISO = draft.targetDate?.iso8601
            record.updatedAt = now
        }
    }

    /// Brings an archived goal back. The record was never deleted, so this is a flag and nothing
    /// else: a goal that was put away by mistake is reachable again with its history intact.
    static func unarchiveGoal(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let record = try goal(id: id, in: context) else { throw SavingsGoalError.goalNotFound }
        try context.transaction {
            record.isArchived = false
            record.updatedAt = now
        }
    }

    /// Puts a goal away without touching a single contribution. Its records stay where they are, so a
    /// completed goal and everything that went into it stay inspectable.
    static func archiveGoal(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let record = try goal(id: id, in: context) else { throw SavingsGoalError.goalNotFound }
        try context.transaction {
            record.isArchived = true
            record.updatedAt = now
        }
    }

    // MARK: Contributions

    /// Every contribution toward a goal, oldest first. This is the register's own rows, not a copy.
    static func contributions(
        forGoalID goalID: UUID,
        in context: ModelContext
    ) throws -> [TransactionRecord] {
        let target = goalID
        let rows = try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.linkedSavingsGoalID == target },
            sortBy: [SortDescriptor(\.dateISO, order: .forward)]
        ))
        return rows.filter { $0.kindRawValue == TransactionKind.expense.rawValue }
    }

    /// What the goal holds, per currency, read from its contributions and net of any refund of them.
    /// A refunded contribution has to leave the goal at the same moment it leaves the register, or
    /// the two figures disagree in exactly the way AC-4 forbids: the register would net the refund
    /// and the goal would keep counting money that came back (FIN-08 nets a refund into
    /// `settledAmount` for the same reason). A goal with no contributions reports nothing rather
    /// than a zero in a currency nobody used.
    static func progress(
        forGoalID goalID: UUID,
        in context: ModelContext
    ) throws -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for row in try contributions(forGoalID: goalID, in: context) {
            guard let amount = row.amount else { continue }
            let refunded = try TransactionManagement.refundedTotal(of: row.id, in: context)
            totals[amount.currencyCode, default: 0] += amount.decimalValue - refunded
        }
        return totals
    }

    /// The draft a screen submits for a contribution: an ordinary expense in a savings category with
    /// the goal named on it, which is what makes it a contribution and nothing else.
    static func contributionDraft(
        goalID: UUID,
        amount: DecimalAmount,
        date: CivilDate,
        categoryID: UUID,
        accountID: UUID? = nil,
        descriptionText: String = "Savings contribution"
    ) -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = amount
        draft.date = date
        draft.descriptionText = descriptionText
        draft.categoryID = categoryID
        draft.accountID = accountID
        draft.linkedSavingsGoalID = goalID
        return draft
    }

    // MARK: Validation

    private static func validatedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SavingsGoalError.nameRequired }
        return trimmed
    }

    /// A target is optional, and when it is there it is a positive amount in a currency. A target
    /// with no currency would be a number with no meaning, so it is refused rather than guessed.
    private static func validatedTarget(_ draft: SavingsGoalDraft) throws -> DecimalAmount? {
        let text = draft.targetAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let code = draft.currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { throw SavingsGoalError.targetNeedsACurrency }
        guard let amount = try? DecimalAmount(value: text, currencyCode: code) else {
            throw SavingsGoalError.targetNotReadable
        }
        guard amount.decimalValue > 0 else { throw SavingsGoalError.targetNotPositive }
        return amount
    }
}
