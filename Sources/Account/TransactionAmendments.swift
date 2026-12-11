import Foundation
import SwiftData

/// FIN-07 AC-5: corrections to a completed period follow explicit amendment and audit rules. A
/// refusal alone is not a rule, so this file is the rule: who may correct a closed period, what is
/// written when they do, and how the correction is audited afterwards.
///
/// The audit is its own record rather than the Phase 1 `AmendmentEventRecord`, because that record is
/// bound to a monthly-account snapshot (period lineage, from and to snapshot ids, working account)
/// and the register has no snapshot to bind to. One consequence follows from that and is written down
/// in docs/FIN-19-ACCOUNTS-NOTES.md: an amendment changes what the closed period's derived actuals
/// report, and the audit row is the record of why.

// MARK: - Kind

enum TransactionAmendmentKind: String, CaseIterable, Sendable {
    case created
    case edited
    case deleted
}

// MARK: - Record

@Model
final class TransactionAmendmentRecord {
    @Attribute(.unique) var id: UUID
    /// The movement corrected. For a removed movement this is the id it had.
    var transactionID: UUID
    /// The period the correction belongs to: the period the movement was in when it was corrected.
    var periodStartISO: String
    var periodEndISO: String
    var kindRawValue: String
    /// Why the user corrected a closed period. Required, so an audit row always says why.
    var reason: String
    var occurredAt: Date
    /// The movement as it stood, canonical JSON. Absent when the amendment added it.
    var beforeJSON: String?
    /// The movement as it stands, canonical JSON. Absent when the amendment removed it.
    var afterJSON: String?
    /// The field names that changed, sorted. Absent when nothing existed on one side.
    var changedFieldsJSON: String?

    init(
        id: UUID = UUID(),
        transactionID: UUID,
        periodStartISO: String,
        periodEndISO: String,
        kindRawValue: String,
        reason: String,
        occurredAt: Date = .now,
        beforeJSON: String? = nil,
        afterJSON: String? = nil,
        changedFieldsJSON: String? = nil
    ) {
        self.id = id
        self.transactionID = transactionID
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.kindRawValue = kindRawValue
        self.reason = reason
        self.occurredAt = occurredAt
        self.beforeJSON = beforeJSON
        self.afterJSON = afterJSON
        self.changedFieldsJSON = changedFieldsJSON
    }

    var kind: TransactionAmendmentKind? { TransactionAmendmentKind(rawValue: kindRawValue) }

    var changedFields: [String] {
        guard let json = changedFieldsJSON, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    var period: AccountingPeriod? {
        guard let start = try? CivilDate(iso8601: periodStartISO),
              let end = try? CivilDate(iso8601: periodEndISO) else { return nil }
        return try? AccountingPeriod(startDate: start, endDate: end)
    }
}

// MARK: - Snapshot

/// The movement as the audit stores it: canonical strings only, so a row reads the same in the
/// archive and in the app and no formatting decision leaks into the audit.
struct TransactionSnapshot: Codable, Equatable, Sendable {
    var id: UUID
    var kindRawValue: String
    var amountCanonical: String
    var currencyCode: String
    var dateISO: String
    var periodStartISO: String
    var periodEndISO: String
    var accountID: UUID?
    var categoryID: UUID?
    var linkedExpectedEventID: UUID?
    var linkedCommitmentID: UUID?
    var linkedSavingsGoalID: UUID?
    var linkedTransactionID: UUID?
    var descriptionText: String
    var note: String?

    init(_ record: TransactionRecord) {
        id = record.id
        kindRawValue = record.kindRawValue
        amountCanonical = record.amountCanonical
        currencyCode = record.currencyCode
        dateISO = record.dateISO
        periodStartISO = record.periodStartISO
        periodEndISO = record.periodEndISO
        accountID = record.accountID
        categoryID = record.categoryID
        linkedExpectedEventID = record.linkedExpectedEventID
        linkedCommitmentID = record.linkedCommitmentID
        linkedSavingsGoalID = record.linkedSavingsGoalID
        linkedTransactionID = record.linkedTransactionID
        descriptionText = record.descriptionText
        note = record.note
    }

    init(validated: TransactionManagement.ValidatedTransaction, id: UUID) {
        self.id = id
        kindRawValue = validated.kind.rawValue
        amountCanonical = validated.amount.canonicalValue
        currencyCode = validated.amount.currencyCode
        dateISO = validated.date.iso8601
        periodStartISO = validated.period.startDate.iso8601
        periodEndISO = validated.period.endDate.iso8601
        accountID = validated.accountID
        categoryID = validated.categoryID
        linkedExpectedEventID = validated.linkedExpectedEventID
        linkedCommitmentID = validated.linkedCommitmentID
        linkedSavingsGoalID = validated.linkedSavingsGoalID
        linkedTransactionID = validated.refundedTransactionID
        descriptionText = validated.descriptionText
        note = validated.note
    }

    static func changedFields(from before: TransactionSnapshot, to after: TransactionSnapshot) -> [String] {
        var changed: [String] = []
        if before.kindRawValue != after.kindRawValue { changed.append("kindRawValue") }
        if before.amountCanonical != after.amountCanonical { changed.append("amountCanonical") }
        if before.currencyCode != after.currencyCode { changed.append("currencyCode") }
        if before.dateISO != after.dateISO { changed.append("dateISO") }
        if before.periodStartISO != after.periodStartISO { changed.append("periodStartISO") }
        if before.periodEndISO != after.periodEndISO { changed.append("periodEndISO") }
        if before.accountID != after.accountID { changed.append("accountID") }
        if before.categoryID != after.categoryID { changed.append("categoryID") }
        if before.linkedExpectedEventID != after.linkedExpectedEventID { changed.append("linkedExpectedEventID") }
        if before.linkedCommitmentID != after.linkedCommitmentID { changed.append("linkedCommitmentID") }
        if before.linkedSavingsGoalID != after.linkedSavingsGoalID { changed.append("linkedSavingsGoalID") }
        if before.linkedTransactionID != after.linkedTransactionID { changed.append("linkedTransactionID") }
        if before.descriptionText != after.descriptionText { changed.append("descriptionText") }
        if before.note != after.note { changed.append("note") }
        return changed.sorted()
    }

    /// Named so it cannot collide with the `encode(to:)` that `Codable` synthesis puts on this type:
    /// a static member called `encode` next to the protocol requirement makes every call ambiguous.
    static func jsonString<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

// MARK: - Errors and rules

enum TransactionAmendmentError: Error, Equatable {
    case reasonRequired
    case reasonTooLong(max: Int)
    case amendmentNeedsACompletedPeriod
    case transactionNotFound
}

enum TransactionAmendmentRules {
    static let reasonLimit = 200

    /// An amendment says why. A correction with no reason is a silent rewrite of history, which is
    /// the thing AC-5 exists to prevent.
    static func validatedReason(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TransactionAmendmentError.reasonRequired }
        guard trimmed.count <= reasonLimit else {
            throw TransactionAmendmentError.reasonTooLong(max: reasonLimit)
        }
        return trimmed
    }
}

// MARK: - Management

/// Who corrects a completed period: the user, in the register. This app has no other actor and no
/// second account, so there is no separate permission to check; what is checked is that the period is
/// completed, that a reason was given, and that the correction passes exactly the rules an open-period
/// write passes. What is written: the movement's change and one audit row, in one store transaction.
@MainActor
enum TransactionAmendmentManagement {
    // MARK: Reading

    static func amendments(
        in period: AccountingPeriod,
        in context: ModelContext
    ) throws -> [TransactionAmendmentRecord] {
        let start = period.startDate.iso8601
        let end = period.endDate.iso8601
        return try context.fetch(FetchDescriptor<TransactionAmendmentRecord>(
            predicate: #Predicate { $0.periodStartISO == start && $0.periodEndISO == end },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]
        ))
    }

    static func amendments(
        forTransaction id: UUID,
        in context: ModelContext
    ) throws -> [TransactionAmendmentRecord] {
        let target = id
        return try context.fetch(FetchDescriptor<TransactionAmendmentRecord>(
            predicate: #Predicate { $0.transactionID == target },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]
        ))
    }

    // MARK: Writing

    /// Corrects a movement that sits in a completed period. The movement keeps its id, so links that
    /// point at it (a refund, an expectation, a commitment) keep pointing at it.
    @discardableResult
    static func amend(
        id: UUID,
        with draft: TransactionDraft,
        reason: String,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> TransactionAmendmentRecord {
        let validatedReason = try TransactionAmendmentRules.validatedReason(reason)
        guard let record = try TransactionManagement.transaction(id: id, in: context) else {
            throw TransactionAmendmentError.transactionNotFound
        }
        // A transfer is a pair. Correcting one end would leave the pair disagreeing, so a transfer is
        // removed as a pair by amendment and recorded again, never edited on one side.
        guard record.kindRawValue != TransactionKind.transfer.rawValue else {
            throw TransactionError.transferSideCannotBeEdited
        }
        guard let currentPeriod = record.period else {
            throw TransactionAmendmentError.transactionNotFound
        }
        guard try IncomeManagement.isCompleted(currentPeriod, in: context) else {
            throw TransactionAmendmentError.amendmentNeedsACompletedPeriod
        }
        // The refund freeze holds here too, and it is the same check the open-period edit runs: an
        // expense refunds point at cannot be moved out from under them, not even by amendment, and
        // that includes changing it into a refund.
        try TransactionManagement.assertRefundFreezeHolds(draft, against: record, in: context)

        let validated = try TransactionManagement.validate(
            draft,
            accountingDay: accountingDay,
            excludingRefundID: record.kindRawValue == TransactionKind.refund.rawValue ? id : nil,
            allowsCompletedPeriod: true,
            in: context
        )

        // Everything that can throw happens before the first mutation: a throw inside
        // `context.transaction` does not roll back on this platform, so the block below must not
        // throw on data.
        let before = TransactionSnapshot(record)
        let after = TransactionSnapshot(validated: validated, id: record.id)
        let changed = TransactionSnapshot.changedFields(from: before, to: after)
        let beforeJSON = try TransactionSnapshot.jsonString(before)
        let afterJSON = try TransactionSnapshot.jsonString(after)
        let changedJSON = try TransactionSnapshot.jsonString(changed)

        let amendment = TransactionAmendmentRecord(
            transactionID: record.id,
            periodStartISO: record.periodStartISO,
            periodEndISO: record.periodEndISO,
            kindRawValue: TransactionAmendmentKind.edited.rawValue,
            reason: validatedReason,
            occurredAt: now,
            beforeJSON: beforeJSON,
            afterJSON: afterJSON,
            changedFieldsJSON: changedJSON
        )

        try context.transaction {
            TransactionManagement.apply(validated, to: record, now: now)
            context.insert(amendment)
        }
        return amendment
    }

    /// Records a movement the user forgot, dated inside a completed period. The movement is written
    /// with the same validation an open-period write gets, plus the reason and the audit row.
    static func record(
        _ draft: TransactionDraft,
        reason: String,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> (record: TransactionRecord, amendment: TransactionAmendmentRecord) {
        let validatedReason = try TransactionAmendmentRules.validatedReason(reason)
        guard let date = draft.date else { throw TransactionError.dateRequired }
        let period = try TransactionRules.period(containing: date, accountingDay: accountingDay)
        guard try IncomeManagement.isCompleted(period, in: context) else {
            throw TransactionAmendmentError.amendmentNeedsACompletedPeriod
        }
        let validated = try TransactionManagement.validate(
            draft,
            accountingDay: accountingDay,
            allowsCompletedPeriod: true,
            in: context
        )

        let newID = UUID()
        let after = TransactionSnapshot(validated: validated, id: newID)
        let afterJSON = try TransactionSnapshot.jsonString(after)
        let record = TransactionRecord(
            id: newID,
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
            linkedTransactionID: validated.refundedTransactionID,
            descriptionText: validated.descriptionText,
            note: validated.note,
            createdAt: now,
            updatedAt: now
        )
        let amendment = TransactionAmendmentRecord(
            transactionID: newID,
            periodStartISO: validated.period.startDate.iso8601,
            periodEndISO: validated.period.endDate.iso8601,
            kindRawValue: TransactionAmendmentKind.created.rawValue,
            reason: validatedReason,
            occurredAt: now,
            beforeJSON: nil,
            afterJSON: afterJSON,
            changedFieldsJSON: nil
        )

        try context.transaction {
            context.insert(record)
            context.insert(amendment)
        }
        return (record, amendment)
    }

    /// Removes a movement from a completed period, keeping what it was in the audit. A transfer is
    /// removed as a pair, with one audit row for each end. An expense that refunds point at is
    /// refused, exactly as it is in an open period.
    @discardableResult
    static func remove(
        id: UUID,
        reason: String,
        in context: ModelContext,
        now: Date = .now
    ) throws -> [TransactionAmendmentRecord] {
        let validatedReason = try TransactionAmendmentRules.validatedReason(reason)
        guard let record = try TransactionManagement.transaction(id: id, in: context) else {
            throw TransactionAmendmentError.transactionNotFound
        }
        guard let period = record.period else {
            throw TransactionAmendmentError.transactionNotFound
        }
        guard try IncomeManagement.isCompleted(period, in: context) else {
            throw TransactionAmendmentError.amendmentNeedsACompletedPeriod
        }

        var removed: [TransactionRecord] = [record]
        if record.kindRawValue == TransactionKind.transfer.rawValue {
            if let counterpart = try TransactionManagement.transferCounterpart(of: record, in: context) {
                guard let otherPeriod = counterpart.period else {
                    throw TransactionAmendmentError.transactionNotFound
                }
                guard try IncomeManagement.isCompleted(otherPeriod, in: context) else {
                    throw TransactionAmendmentError.amendmentNeedsACompletedPeriod
                }
                removed.append(counterpart)
            }
        } else {
            let refunds = try TransactionManagement.refundsAgainst(id: id, in: context)
            guard refunds.isEmpty else { throw TransactionError.expenseHasRefunds }
        }

        // Encoded before any mutation, for the same reason as above.
        var amendments: [TransactionAmendmentRecord] = []
        for row in removed {
            let beforeJSON = try TransactionSnapshot.jsonString(TransactionSnapshot(row))
            amendments.append(TransactionAmendmentRecord(
                transactionID: row.id,
                periodStartISO: row.periodStartISO,
                periodEndISO: row.periodEndISO,
                kindRawValue: TransactionAmendmentKind.deleted.rawValue,
                reason: validatedReason,
                occurredAt: now,
                beforeJSON: beforeJSON,
                afterJSON: nil,
                changedFieldsJSON: nil
            ))
        }

        try context.transaction {
            for row in removed {
                context.delete(row)
            }
            for amendment in amendments {
                context.insert(amendment)
            }
        }
        return amendments
    }
}
