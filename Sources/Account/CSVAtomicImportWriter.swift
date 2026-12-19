import Foundation
import SwiftData

struct CSVImportReceipt: Sendable, Equatable {
    /// The import's identity. The entries it created are named by `transactionIDs`; the identity stays
    /// with the receipt and is never written onto a movement, so the record stays append-only.
    let id: UUID
    let accountID: UUID
    let accountName: String
    let rows: [CSVTransactionExportRow]
    let transactionIDs: [UUID]
    let excludedRecordNumbers: [Int]
    /// FIN-17: the batch this import recorded, so the receipt can name the import it belongs to.
    let batchID: UUID
}

/// FIN-17: what a movement keeps about the row it came from. The raw cells and the corrections the
/// person made are written with the entry; the file itself is not, and never was.
enum CSVImportProvenance {
    /// The reader's version, written onto every batch so a later reader can tell which rules produced
    /// these rows.
    static let parserVersion = "csv-record-parser/1"

    static func json(rawFields: [String], corrections: [CSVImportField: String]) -> String {
        var payload: [String: Any] = ["rawFields": rawFields]
        if !corrections.isEmpty {
            var map: [String: String] = [:]
            for (field, value) in corrections { map[field.rawValue] = value }
            payload["corrections"] = map
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}

enum CSVAtomicImportError: Error, Equatable {
    case notConfirmed
    case invalidWriteSet
    /// The plan carried rows the preview still reported as unresolved.
    case unresolvedRows([Int])
    /// A row would add a movement the account already has, and it was not explicitly kept.
    case duplicateNotResolved(Int)
    /// The account the plan names is not in the store any more.
    case accountMissing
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
        // The writer enforces the review on its own terms, not on the screen's: an unresolved row or an
        // undecided duplicate refuses the whole plan, whatever the caller believed it had resolved.
        guard plan.unresolvedRecordNumbers.isEmpty else {
            throw CSVAtomicImportError.unresolvedRows(plan.unresolvedRecordNumbers)
        }
        guard !plan.rows.isEmpty,
              Set(plan.rows.map(\.id)).count == plan.rows.count,
              Set(plan.rows.map(\.id)).isDisjoint(with: plan.excludedRecordNumbers) else {
            throw CSVAtomicImportError.invalidWriteSet
        }
        if let undecided = plan.rows.first(where: {
            !$0.existingDuplicateIDs.isEmpty && !plan.keptDuplicateRecordNumbers.contains($0.id)
        }) {
            throw CSVAtomicImportError.duplicateNotResolved(undecided.id)
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let selectedAccountID = plan.accountID
        let account: FinancialAccountRecord
        if let draft = plan.newAccount {
            // FIN-17: the account is created here, inside the import's own context, and is saved by the
            // same transaction as the batch and the entries. Nothing else may create it, so a cancel, a
            // rollback or a failed verification leaves no account behind, and an import can never leave
            // an empty account for someone to find later.
            account = FinancialAccountRecord(id: selectedAccountID, name: draft.name,
                                             kindRawValue: draft.kind.rawValue, currencyCode: draft.currencyCode)
            context.insert(account)
        } else {
            guard let existingAccount = try context.fetch(FetchDescriptor<FinancialAccountRecord>(
                predicate: #Predicate { $0.id == selectedAccountID }
            )).first else {
                throw CSVAtomicImportError.accountMissing
            }
            guard !existingAccount.isArchived, existingAccount.name == plan.accountName else {
                throw CSVAtomicImportError.invalidWriteSet
            }
            account = existingAccount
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
        // The batch is built before the entries so every entry can name it, and it is inserted in the
        // same transaction: a batch with no entries, or entries with no batch, cannot be left behind.
        let batch = ImportBatchRecord(
            fileSHA256: plan.source.sha256,
            fileByteCount: plan.source.byteCount,
            parserVersion: plan.parserVersion,
            adapterIdentifier: plan.adapterIdentifier,
            rowCount: plan.rowCount,
            importedRowCount: plan.rows.count,
            accountID: selectedAccountID,
            importedAt: now
        )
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
                descriptionText: validated.descriptionText, note: validated.note,
                importBatchID: batch.id, sourceRecordNumber: row.id, sourceValuesJSON: row.sourceValuesJSON,
                createdAt: now, updatedAt: now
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
                context.insert(batch)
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
                // An account this import was creating is part of the same write: if it is visible in a
                // fresh context, the rollback did not take, and the person must not be told to retry.
                if plan.newAccount != nil {
                    let accounts = try observer.fetch(FetchDescriptor<FinancialAccountRecord>(
                        predicate: #Predicate { $0.id == selectedAccountID }))
                    if !accounts.isEmpty { throw CSVAtomicImportError.verificationPending }
                }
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
        return CSVImportReceipt(id: UUID(), accountID: selectedAccountID, accountName: account.name,
                                rows: pending.map(\.export), transactionIDs: pending.map { $0.movement.id },
                                excludedRecordNumbers: plan.excludedRecordNumbers, batchID: batch.id)
    }

    /// The entries this import added, read back from the store by the identity the receipt carries. An
    /// import only ever adds entries, so this is also how a correction is checked later: the receipt
    /// names exactly what the import put in, and nothing here reads or rewrites anything else.
    static func exportEntries(of receipt: CSVImportReceipt, container: ModelContainer) throws -> [CSVTransactionExportRow] {
        let context = ModelContext(container)
        return try receipt.transactionIDs.map { id in
            guard let record = try TransactionManagement.transaction(id: id, in: context),
                  let date = record.date, let kind = record.kind, let amount = record.amount else {
                throw CSVAtomicImportError.verificationPending
            }
            let category = try record.categoryID.flatMap { try FinancialCategoryManagement.label(for: $0, in: context) }
            return CSVTransactionExportRow(date: date, kind: kind, amount: amount, description: record.descriptionText,
                                           category: category, note: record.note, account: receipt.accountName)
        }
    }

    private static func readAudit(id: UUID, in context: ModelContext) throws -> TransactionAmendmentRecord? {
        try context.fetch(FetchDescriptor<TransactionAmendmentRecord>(predicate: #Predicate { $0.id == id })).first
    }
}
