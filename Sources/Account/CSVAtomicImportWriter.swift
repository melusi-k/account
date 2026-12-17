import Foundation
import SwiftData

struct CSVImportReceipt: Sendable {
    let rows: [CSVTransactionExportRow]
    let transactionIDs: [UUID]
    let excludedRecordNumbers: [Int]
}

enum CSVAtomicImportError: Error, Equatable {
    case notConfirmed
    case invalidWriteSet
    case unsupportedRow(Int)
    case staleReview(Int)
    case reasonRequired
    case verificationPending
    case injectedFailure
}

/// Draft only until the file-backed proof runs green. Do not expose a production caller before then.
/// Owns its model context. The app context and the source file are not accepted by this API.
@MainActor
enum CSVAtomicImportWriter {
    private struct Pending {
        let movement: TransactionRecord
        let audit: TransactionAmendmentRecord?
        let export: CSVTransactionExportRow
    }

    static func write(_ plan: CSVPreviewWriteSet, confirmedPlanID: UUID?, accountingDay: Int,
                      amendmentReason: String?, container: ModelContainer) throws -> CSVImportReceipt {
        try write(plan, confirmedPlanID: confirmedPlanID, accountingDay: accountingDay,
                  amendmentReason: amendmentReason, container: container, failAfter: nil)
    }

    #if DEBUG
    static func writeFailingFixture(_ plan: CSVPreviewWriteSet, confirmedPlanID: UUID?, accountingDay: Int,
                                    amendmentReason: String?, container: ModelContainer, failAfter: Int) throws -> CSVImportReceipt {
        try write(plan, confirmedPlanID: confirmedPlanID, accountingDay: accountingDay,
                  amendmentReason: amendmentReason, container: container, failAfter: failAfter)
    }
    #endif

    private static func write(_ plan: CSVPreviewWriteSet, confirmedPlanID: UUID?, accountingDay: Int,
                              amendmentReason: String?, container: ModelContainer, failAfter: Int?) throws -> CSVImportReceipt {
        guard plan.id == confirmedPlanID else { throw CSVAtomicImportError.notConfirmed }
        guard !plan.rows.isEmpty,
              Set(plan.rows.map(\.id)).count == plan.rows.count,
              Set(plan.rows.map(\.id)).isDisjoint(with: plan.excludedRecordNumbers) else {
            throw CSVAtomicImportError.invalidWriteSet
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let selectedAccountID = plan.accountID
        guard let account = try context.fetch(FetchDescriptor<FinancialAccountRecord>(
            predicate: #Predicate { $0.id == selectedAccountID }
        )).first, !account.isArchived, account.name == plan.accountName else {
            throw CSVAtomicImportError.invalidWriteSet
        }
        let reason: String?
        if plan.rows.contains(where: { $0.completedPeriod != nil }) {
            guard let amendmentReason, let valid = try? TransactionAmendmentRules.validatedReason(amendmentReason) else {
                throw CSVAtomicImportError.reasonRequired
            }
            reason = valid
        } else {
            reason = nil
        }

        // One duplicate lookup for the selected account, followed by O(1) matches in preflight.
        // The exact preview and writer use the same fingerprint of movement fields in memory only.
        let accountKey: UUID? = selectedAccountID
        let existing = try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.accountID == accountKey }
        )).compactMap { CSVPreviewDuplicateKey.indexedRecord($0) }
        let duplicates = Dictionary(grouping: existing, by: \.key)
        var closedPeriods: [CivilDate: Bool] = [:]
        let now = Date.now
        let pending = try plan.rows.map { row -> Pending in
            let candidate = row.candidate
            guard candidate.kind == .income || candidate.kind == .expense else {
                throw CSVAtomicImportError.unsupportedRow(row.id)
            }
            guard Set(duplicates[CSVPreviewDuplicateKey(candidate)]?.map(\.id) ?? [])
                .isSubset(of: Set(row.existingDuplicateIDs)) else {
                throw CSVAtomicImportError.staleReview(row.id)
            }
            var draft = TransactionDraft()
            draft.kind = candidate.kind
            draft.amount = candidate.amount
            draft.date = candidate.date
            draft.descriptionText = candidate.descriptionText
            draft.categoryID = candidate.categoryID
            draft.note = candidate.note ?? ""
            draft.accountID = selectedAccountID

            let validated: TransactionManagement.ValidatedTransaction
            let completed: Bool
            do {
                validated = try TransactionManagement.validate(draft, accountingDay: accountingDay,
                                                              allowsCompletedPeriod: true, in: context)
                let period = validated.period
                if let cached = closedPeriods[period.startDate] {
                    completed = cached
                } else {
                    completed = try IncomeManagement.isCompleted(period, in: context)
                    closedPeriods[period.startDate] = completed
                }
            } catch {
                throw CSVAtomicImportError.staleReview(row.id)
            }
            guard (completed ? validated.period : nil) == row.completedPeriod else {
                throw CSVAtomicImportError.staleReview(row.id)
            }
            let movement = TransactionRecord(
                kindRawValue: validated.kind.rawValue, amountCanonical: validated.amount.canonicalValue,
                currencyCode: validated.amount.currencyCode, dateISO: validated.date.iso8601,
                periodStartISO: validated.period.startDate.iso8601, periodEndISO: validated.period.endDate.iso8601,
                accountID: validated.accountID, categoryID: validated.categoryID,
                linkedExpectedEventID: validated.linkedExpectedEventID, linkedCommitmentID: validated.linkedCommitmentID,
                linkedSavingsGoalID: validated.linkedSavingsGoalID, linkedTransactionID: validated.refundedTransactionID,
                descriptionText: validated.descriptionText, note: validated.note, createdAt: now, updatedAt: now
            )
            let category: String?
            if let id = validated.categoryID {
                category = try FinancialCategoryManagement.label(for: id, in: context)
                guard category != nil, category == candidate.categoryLabel else {
                    throw CSVAtomicImportError.staleReview(row.id)
                }
            } else {
                category = nil
            }
            let audit: TransactionAmendmentRecord?
            if completed, let reason {
                let after = try TransactionSnapshot.jsonString(TransactionSnapshot(validated: validated, id: movement.id))
                audit = TransactionAmendmentRecord(transactionID: movement.id, periodStartISO: movement.periodStartISO,
                    periodEndISO: movement.periodEndISO, kindRawValue: TransactionAmendmentKind.created.rawValue,
                    reason: reason, occurredAt: now, beforeJSON: nil, afterJSON: after, changedFieldsJSON: nil)
            } else {
                audit = nil
            }
            return Pending(movement: movement, audit: audit, export: CSVTransactionExportRow(date: validated.date,
                kind: validated.kind, amount: validated.amount, description: validated.descriptionText, category: category,
                note: validated.note, account: account.name))
        }

        do {
            try context.transaction {
                for (index, row) in pending.enumerated() {
                    context.insert(row.movement)
                    if let audit = row.audit { context.insert(audit) }
                    if failAfter == index + 1 { throw CSVAtomicImportError.injectedFailure }
                }
            }
        } catch {
            context.rollback()
            // Do not tell the person to retry if the framework threw but any prepared ID is
            // already visible in a fresh context, or if a read could not verify its absence.
            let failure = error
            do {
                let observer = ModelContext(container)
                for row in pending {
                    if try TransactionManagement.transaction(id: row.movement.id, in: observer) != nil {
                        throw CSVAtomicImportError.verificationPending
                    }
                    if let audit = row.audit, try readAudit(id: audit.id, in: observer) != nil {
                        throw CSVAtomicImportError.verificationPending
                    }
                }
            } catch {
                throw CSVAtomicImportError.verificationPending
            }
            throw failure
        }

        do {
            let observer = ModelContext(container)
            for row in pending {
                guard let actual = try TransactionManagement.transaction(id: row.movement.id, in: observer),
                      TransactionSnapshot(actual) == TransactionSnapshot(row.movement) else {
                    throw CSVAtomicImportError.verificationPending
                }
                if let audit = row.audit {
                    guard let actual = try readAudit(id: audit.id, in: observer),
                          actual.transactionID == audit.transactionID,
                          actual.reason == audit.reason, actual.afterJSON == audit.afterJSON else {
                        throw CSVAtomicImportError.verificationPending
                    }
                }
            }
        } catch {
            throw CSVAtomicImportError.verificationPending
        }
        return CSVImportReceipt(rows: pending.map(\.export), transactionIDs: pending.map { $0.movement.id },
                                excludedRecordNumbers: plan.excludedRecordNumbers)
    }

    private static func readAudit(id: UUID, in context: ModelContext) throws -> TransactionAmendmentRecord? {
        try context.fetch(FetchDescriptor<TransactionAmendmentRecord>(predicate: #Predicate { $0.id == id })).first
    }
}
