import CryptoKit
import Foundation
import SwiftData

enum ArchiveError: Error, Equatable {
    case malformed
    case unsupportedFormatVersion(Int)
    case checksumMismatch
    case integrity([String])
    case wrongPassphrase
    case wrongRecoveryKey
    case notEncrypted
    case encryptedNeedsSecret
    case invalidKeyDerivation
    case encryptionRequired
    case secretNotAccepted
    case safetyBackupRequired
}

/// Archive file format v1 (BL-09a). The file is canonical JSON: sorted keys, dates as seconds
/// since the 2001 reference date, a format version and a SHA-256 of the canonically encoded payload. A decode
/// recomputes the checksum and rejects the file when it differs, so a truncated or edited file
/// never reaches a restore.
enum ArchiveCodec {
    static let format = "account-archive"
    /// What each format carries: 1 the Phase 1 records; 2 the FIN-04 financial categories; 3 the
    /// FIN-03 income sources, expectations and receipts; 4 the FIN-05 budgets and allocations; 5 the
    /// FIN-07 register's description on every movement; 6 the FIN-07 amendment audit; 7 the FIN-19
    /// financial accounts and the transfer direction on each end of a pair. Older files stay
    /// readable; a file written by this version is rejected cleanly by an older app through the
    /// version check, not the checksum.
    /// 10 adds the #262 Category Intelligence records: learned rules, pending candidates and the
    /// suggestions made about them.
    /// 11 adds the #89 frozen period totals carried on each completed snapshot: the income, expense
    /// and allocation totals a period was closed with, which no later screen recomputes.
    static let currentFormatVersion = 11

    private struct File: Codable {
        var format: String
        var formatVersion: Int
        var payloadSHA256: String
        var payload: ArchivePayload
    }

    private struct Header: Codable {
        var format: String
        var formatVersion: Int
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Reference-date seconds are stored exactly. The 1970 variant adds an offset in floating
        // point, so a sub-second date would not round-trip and the checksum would then fail.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.timeIntervalSinceReferenceDate)
        }
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            return Date(timeIntervalSinceReferenceDate: try container.decode(Double.self))
        }
        return decoder
    }

    static func checksum(of payload: ArchivePayload) throws -> String {
        let bytes = try makeEncoder().encode(payload)
        return hex(SHA256.hash(data: bytes))
    }

    static func encode(_ payload: ArchivePayload) throws -> Data {
        let file = File(
            format: format,
            formatVersion: currentFormatVersion,
            payloadSHA256: try checksum(of: payload),
            payload: payload
        )
        return try makeEncoder().encode(file)
    }

    /// Decodes, checks the version, checks the checksum, then validates references.
    static func decode(_ data: Data) throws -> ArchivePayload {
        let decoder = makeDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == format else {
            throw ArchiveError.malformed
        }
        guard (1...currentFormatVersion).contains(header.formatVersion) else {
            throw ArchiveError.unsupportedFormatVersion(header.formatVersion)
        }
        guard let file = try? decoder.decode(File.self, from: data) else {
            throw ArchiveError.malformed
        }
        guard try checksum(of: file.payload) == file.payloadSHA256 else {
            throw ArchiveError.checksumMismatch
        }
        let problems = validate(file.payload)
        guard problems.isEmpty else { throw ArchiveError.integrity(problems) }
        return file.payload
    }

    /// Referential integrity. Returns one readable line per problem, empty when sound.
    static func validate(_ payload: ArchivePayload) -> [String] {
        var problems: [String] = []
        func duplicates(_ ids: [UUID], _ label: String) {
            if Set(ids).count != ids.count { problems.append("duplicate \(label) id") }
        }
        duplicates(payload.categories.map(\.id), "category")
        duplicates(payload.commitments.map(\.id), "commitment")
        duplicates(payload.workingAccounts.map(\.id), "working account")
        duplicates(payload.completedSnapshots.map(\.id), "completed snapshot")
        duplicates((payload.financialCategories ?? []).map(\.id), "financial category")
        duplicates((payload.incomeSources ?? []).map(\.id), "income source")
        duplicates((payload.expectedIncomeEvents ?? []).map(\.id), "expected income event")
        duplicates((payload.transactions ?? []).map(\.id), "transaction")
        duplicates((payload.budgets ?? []).map(\.id), "budget")
        duplicates((payload.budgetAllocations ?? []).map(\.id), "budget allocation")
        duplicates((payload.financialAccounts ?? []).map(\.id), "financial account")
        duplicates((payload.transactionAmendments ?? []).map(\.id), "transaction amendment")
        duplicates((payload.savingsGoals ?? []).map(\.id), "savings goal")
        duplicates((payload.rolloverRules ?? []).map(\.id), "rollover rule")
        // One rule per category: two rules for the same category would leave it unclear which one
        // the user meant, and the store keeps only one.
        duplicates((payload.rolloverRules ?? []).map(\.categoryID), "rollover rule category")
        duplicates((payload.reviewExplanations ?? []).map(\.id), "review explanation")
        duplicates((payload.completedReviews ?? []).map(\.id), "completed review")

        for item in payload.rolloverRules ?? [] where RolloverRule(rawValue: item.ruleRawValue) == nil {
            problems.append("rollover rule \(item.id) has an unknown rule")
        }

        for item in payload.financialCategories ?? [] where FinancialCategoryKind(rawValue: item.kindRawValue) == nil {
            problems.append("financial category \(item.id) has an unknown kind")
        }

        let incomeSourceIDs = Set((payload.incomeSources ?? []).map(\.id))
        let expectedEventIDs = Set((payload.expectedIncomeEvents ?? []).map(\.id))

        for item in payload.incomeSources ?? [] where IncomeFrequency(rawValue: item.frequencyRawValue) == nil {
            problems.append("income source \(item.id) has an unknown frequency")
        }
        for item in payload.expectedIncomeEvents ?? [] {
            if let source = item.sourceID, !incomeSourceIDs.contains(source) {
                problems.append("expected income event \(item.id) points at a missing income source")
            }
        }
        for item in payload.transactions ?? [] where TransactionKind(rawValue: item.kindRawValue) == nil {
            problems.append("transaction \(item.id) has an unknown kind")
        }
        let transactionIDs = Set((payload.transactions ?? []).map(\.id))
        let accountIDs = Set((payload.financialAccounts ?? []).map(\.id))
        for item in payload.transactions ?? [] {
            if let event = item.linkedExpectedEventID, !expectedEventIDs.contains(event) {
                problems.append("transaction \(item.id) points at a missing expected income event")
            }
            if let linked = item.linkedTransactionID, !transactionIDs.contains(linked) {
                problems.append("transaction \(item.id) points at a missing transaction")
            }
            if let account = item.accountID, !accountIDs.contains(account) {
                problems.append("transaction \(item.id) points at a missing financial account")
            }
            if item.kindRawValue == TransactionKind.transfer.rawValue {
                if let raw = item.transferDirectionRawValue {
                    if TransferDirection(rawValue: raw) == nil {
                        problems.append("transaction \(item.id) has an unknown transfer direction")
                    }
                } else {
                    problems.append("transfer \(item.id) has no direction")
                }
            } else if item.transferDirectionRawValue != nil {
                problems.append("transaction \(item.id) has a transfer direction but is not a transfer")
            }
        }

        // An amendment is the audit of a correction to a completed period: it must say what it did and
        // why, and a correction to a movement that is still in the register must point at one.
        for item in payload.transactionAmendments ?? [] {
            if TransactionAmendmentKind(rawValue: item.kindRawValue) == nil {
                problems.append("transaction amendment \(item.id) has an unknown kind")
            }
            if item.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problems.append("transaction amendment \(item.id) has no reason")
            }
            if item.kindRawValue != TransactionAmendmentKind.deleted.rawValue,
               !transactionIDs.contains(item.transactionID) {
                problems.append("transaction amendment \(item.id) points at a missing transaction")
            }
        }

        // A transfer is exactly two records that point at each other, one debit and one credit, in
        // two different accounts (FIN-02 sections 5.7 and 6.1). A file that carries half a pair is
        // refused rather than restored into a register that cannot balance it.
        var transactionsByID: [UUID: ArchiveTransaction] = [:]
        for item in payload.transactions ?? [] where transactionsByID[item.id] == nil {
            transactionsByID[item.id] = item
        }
        for item in payload.transactions ?? [] where item.kindRawValue == TransactionKind.transfer.rawValue {
            guard let linked = item.linkedTransactionID else {
                problems.append("transfer \(item.id) has no counterpart")
                continue
            }
            guard let counterpart = transactionsByID[linked] else {
                // Half a pair: the end that should be here is not. The missing id is reported above
                // as a dangling reference; this is the fact that matters about the pair itself.
                problems.append("transfer \(item.id) has no counterpart")
                continue
            }
            if counterpart.kindRawValue != TransactionKind.transfer.rawValue {
                problems.append("transfer \(item.id) points at a transaction that is not a transfer")
                continue
            }
            if counterpart.linkedTransactionID != item.id {
                problems.append("transfer \(item.id) and its counterpart do not point at each other")
            }
            if counterpart.transferDirectionRawValue == item.transferDirectionRawValue {
                problems.append("transfer \(item.id) and its counterpart have the same direction")
            }
            if let account = item.accountID, let other = counterpart.accountID, account == other {
                problems.append("transfer \(item.id) has both ends in one account")
            }
        }

        // A refund names the expense it offsets, and the register refuses a refund whose target is
        // not an expense, whose currency or category differs from it, or that would take the refunds
        // on it past what it cost. A file is held to the same rules, so a restore or a merge cannot
        // write a register the register itself would refuse (FIN-07 review, finding 2).
        var refundedByExpense: [UUID: Decimal] = [:]
        for item in payload.transactions ?? [] where item.kindRawValue == TransactionKind.refund.rawValue {
            guard let linked = item.linkedTransactionID else {
                problems.append("refund \(item.id) names no expense")
                continue
            }
            guard let target = transactionsByID[linked] else { continue }
            if target.kindRawValue != TransactionKind.expense.rawValue {
                problems.append("refund \(item.id) offsets a movement that is not an expense")
                continue
            }
            if item.currencyCode != target.currencyCode {
                problems.append("refund \(item.id) is in a different currency from the expense it offsets")
            }
            if item.categoryID != target.categoryID {
                problems.append("refund \(item.id) is in a different category from the expense it offsets")
            }
            refundedByExpense[linked, default: 0] += Decimal(string: item.amountCanonical) ?? 0
        }
        for (expenseID, total) in refundedByExpense.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let expense = transactionsByID[expenseID] else { continue }
            if total > (Decimal(string: expense.amountCanonical) ?? 0) {
                problems.append("refunds against \(expenseID) add up to more than the expense records")
            }
        }

        let budgetIDs = Set((payload.budgets ?? []).map(\.id))
        let budgetPeriodPairs = (payload.budgets ?? []).map { "\($0.periodStartISO)|\($0.periodEndISO)" }
        let budgetSnapshotIDs = Set(payload.completedSnapshots.map(\.id))
        let allocationCategoryIDs = Set(payload.categories.map(\.id))
        let allocationFinancialCategoryIDs = Set((payload.financialCategories ?? []).map(\.id))

        if Set(budgetPeriodPairs).count != budgetPeriodPairs.count {
            problems.append("two budgets share one accounting period")
        }
        for item in payload.budgets ?? [] where BudgetStatus(rawValue: item.statusRawValue) == nil {
            problems.append("budget \(item.id) has an unknown status")
        }
        for item in payload.budgets ?? [] {
            if let snapshot = item.completedSnapshotID, !budgetSnapshotIDs.contains(snapshot) {
                problems.append("budget \(item.id) points at a missing completed snapshot")
            }
        }
        for item in payload.budgetAllocations ?? [] {
            if !budgetIDs.contains(item.budgetID) {
                problems.append("budget allocation \(item.id) points at a missing budget")
            }
            if !allocationCategoryIDs.contains(item.categoryID)
                && !allocationFinancialCategoryIDs.contains(item.categoryID) {
                problems.append("budget allocation \(item.id) points at a missing category")
            }
        }

        let categoryIDs = Set(payload.categories.map(\.id))
        let commitmentIDs = Set(payload.commitments.map(\.id))
        let workingIDs = Set(payload.workingAccounts.map(\.id))
        let snapshotIDs = Set(payload.completedSnapshots.map(\.id))

        for item in payload.commitments where !categoryIDs.contains(item.categoryID) {
            problems.append("commitment \(item.id) points at a missing category")
        }
        for item in payload.pauseIntervals where !commitmentIDs.contains(item.commitmentID) {
            problems.append("pause interval \(item.id) points at a missing commitment")
        }
        for item in payload.workingAccounts {
            if let parent = item.parentSnapshotID, !snapshotIDs.contains(parent) {
                problems.append("working account \(item.id) points at a missing parent snapshot")
            }
            if let done = item.completedSnapshotID, !snapshotIDs.contains(done) {
                problems.append("working account \(item.id) points at a missing completed snapshot")
            }
        }
        for item in payload.workingEntries {
            if !workingIDs.contains(item.workingAccountID) {
                problems.append("working entry \(item.id) points at a missing working account")
            }
            if !commitmentIDs.contains(item.commitmentID) {
                problems.append("working entry \(item.id) points at a missing commitment")
            }
        }
        for item in payload.completedSnapshots {
            if let parent = item.parentSnapshotID, !snapshotIDs.contains(parent) {
                problems.append("snapshot \(item.id) points at a missing parent snapshot")
            }
        }
        for item in payload.completedEntries where !snapshotIDs.contains(item.snapshotID) {
            problems.append("completed entry \(item.id) points at a missing snapshot")
        }
        for item in payload.amendmentEvents {
            if let from = item.fromSnapshotID, !snapshotIDs.contains(from) {
                problems.append("amendment \(item.id) points at a missing from snapshot")
            }
            if let to = item.toSnapshotID, !snapshotIDs.contains(to) {
                problems.append("amendment \(item.id) points at a missing to snapshot")
            }
        }
        // #262: a rule carries its scope and the account that scope allows. An archive that names a
        // scope this build does not know, or a scope its account contradicts, is refused whole rather
        // than restored into a record nothing can read back. A suggestion must name a candidate the
        // same archive carries, so a restore never leaves a suggestion pointing at nothing.
        for rule in payload.categoryRules ?? [] {
            guard let scope = CategoryRuleScope(rawValue: rule.scopeRawValue) else {
                problems.append("category rule \(rule.id) names an unknown scope \(rule.scopeRawValue)")
                continue
            }
            if scope == .account, rule.accountID == nil {
                problems.append("category rule \(rule.id) is account-scoped but names no account")
            }
            if scope == .user, rule.accountID != nil {
                problems.append("category rule \(rule.id) is user-wide but names an account")
            }
            guard CategoryRuleProvenance(rawValue: rule.provenanceRawValue) != nil else {
                problems.append("category rule \(rule.id) names an unknown provenance \(rule.provenanceRawValue)")
                continue
            }
        }
        let candidateIDs = Set((payload.categoryCandidates ?? []).map(\.id))
        for suggestion in payload.categorySuggestions ?? [] {
            if !candidateIDs.contains(suggestion.candidateID) {
                problems.append("category suggestion \(suggestion.id) points at a candidate the archive does not carry")
            }
        }
        return problems
    }

    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Reads every record from a store into an archive payload. Nothing is modified.
enum ArchiveExporter {
    @MainActor
    static func export(
        from context: ModelContext,
        defaults: UserDefaults,
        appVersion: String? = nil,
        now: Date = .now
    ) throws -> ArchivePayload {
        // #262: every family is read into its own local. Inline, the call carries twenty-five
        // fetch-map-sort expressions and the type checker gives up on it ("unable to type-check this
        // expression in reasonable time"), so the reading is spelled out and the payload below is
        // nothing but names.
        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
            .map(ArchiveCategory.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
            .map(ArchiveCommitment.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let pauseIntervals = try context.fetch(FetchDescriptor<CommitmentPauseIntervalRecord>())
            .map(ArchivePauseInterval.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let workingAccounts = try context.fetch(FetchDescriptor<WorkingAccountRecord>())
            .map(ArchiveWorkingAccount.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let workingEntries = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
            .map(ArchiveWorkingEntry.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let completedSnapshots = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>())
            .map(ArchiveCompletedSnapshot.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let completedEntries = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>())
            .map(ArchiveCompletedEntry.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let amendmentEvents = try context.fetch(FetchDescriptor<AmendmentEventRecord>())
            .map(ArchiveAmendmentEvent.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let financialCategories = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
            .map(ArchiveFinancialCategory.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let incomeSources = try context.fetch(FetchDescriptor<IncomeSourceRecord>())
            .map(ArchiveIncomeSource.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let expectedIncomeEvents = try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>())
            .map(ArchiveExpectedIncomeEvent.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let transactions = try context.fetch(FetchDescriptor<TransactionRecord>())
            .map(ArchiveTransaction.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let budgets = try context.fetch(FetchDescriptor<BudgetRecord>())
            .map(ArchiveBudget.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let budgetAllocations = try context.fetch(FetchDescriptor<BudgetAllocationRecord>())
            .map(ArchiveBudgetAllocation.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let financialAccounts = try context.fetch(FetchDescriptor<FinancialAccountRecord>())
            .map(ArchiveFinancialAccount.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let transactionAmendments = try context.fetch(FetchDescriptor<TransactionAmendmentRecord>())
            .map(ArchiveTransactionAmendment.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let savingsGoals = try context.fetch(FetchDescriptor<SavingsGoalRecord>())
            .map(ArchiveSavingsGoal.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let rolloverEvents = try context.fetch(FetchDescriptor<RolloverEventRecord>())
            .map(ArchiveRolloverEvent.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let rolloverRules = try context.fetch(FetchDescriptor<RolloverRuleRecord>())
            .map(ArchiveRolloverRule.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let reviewExplanations = try context.fetch(FetchDescriptor<ReviewExplanationRecord>())
            .map(ArchiveReviewExplanation.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let completedReviews = try context.fetch(FetchDescriptor<CompletedReviewRecord>())
            .map(ArchiveCompletedReview.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let categoryRules = try context.fetch(FetchDescriptor<CategoryRuleRecord>())
            .map(ArchiveCategoryRule.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let categoryCandidates = try context.fetch(FetchDescriptor<CategoryCandidateRecord>())
            .map(ArchiveCategoryCandidate.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let categorySuggestions = try context.fetch(FetchDescriptor<CategorySuggestionRecord>())
            .map(ArchiveCategorySuggestion.init).sorted { $0.id.uuidString < $1.id.uuidString }

        return ArchivePayload(
            createdAt: now,
            appVersion: appVersion,
            schemaVersion: "2.0.0",
            settings: ArchiveSettings.capture(from: defaults),
            categories: categories,
            commitments: commitments,
            pauseIntervals: pauseIntervals,
            workingAccounts: workingAccounts,
            workingEntries: workingEntries,
            completedSnapshots: completedSnapshots,
            completedEntries: completedEntries,
            amendmentEvents: amendmentEvents,
            financialCategories: financialCategories,
            incomeSources: incomeSources,
            expectedIncomeEvents: expectedIncomeEvents,
            transactions: transactions,
            budgets: budgets,
            budgetAllocations: budgetAllocations,
            financialAccounts: financialAccounts,
            transactionAmendments: transactionAmendments,
            savingsGoals: savingsGoals,
            rolloverEvents: rolloverEvents,
            rolloverRules: rolloverRules,
            // #262's three families sit before the review records in the payload's own declaration,
            // and the memberwise initialiser follows that order.
            categoryRules: categoryRules,
            categoryCandidates: categoryCandidates,
            categorySuggestions: categorySuggestions,
            reviewExplanations: reviewExplanations,
            completedReviews: completedReviews
        )
    }
}
