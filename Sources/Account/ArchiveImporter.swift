import Foundation
import SwiftData

enum ArchiveItemKind: String, Hashable, Sendable {
    case category
    case financialCategory
    case incomeSource
    case expectedIncomeEvent
    case transaction
    case budget
    case budgetAllocation
    case financialAccount
    case transactionAmendment
    case savingsGoal
    case rolloverEvent
    case rolloverRule
    case reviewExplanation
    case completedReview
    case commitment
    case pauseInterval
    case workingAccount
    case workingEntry
    case completedSnapshot
    case completedEntry
    case amendmentEvent
    /// #262: learned rules, pending candidates and the suggestions made about them.
    case categoryRule
    case categoryCandidate
    case categorySuggestion
}

/// A per-record decision. `keepLocal` and `useImported` settle a same-ID conflict (the default is
/// keep local). `skipImported` leaves out an archive record that is only similar by name to a
/// local one; without it such a record is imported as a separate record. A record is never
/// replaced on name alone.
enum ArchiveConflictChoice: Hashable, Sendable {
    case keepLocal
    case useImported
    case skipImported
}

/// How a merge treats the archive's preferences. Local settings win by default (AC-036).
enum ArchiveSettingsChoice: Hashable, Sendable {
    case keepLocal
    case fillUnset
    case useImported
}

/// The same record ID exists locally and in the archive with different content.
struct ArchiveConflict: Hashable, Sendable, Identifiable {
    var kind: ArchiveItemKind
    var itemID: UUID
    var label: String
    var id: UUID { itemID }
}

/// What a merge would do (or did). `skippedDifferentIdentity` counts archive working accounts
/// and completed versions that cover the same period version as a local record under a
/// different ID. The local record always wins there, and everything hanging off the skipped
/// archive record is skipped with it, so no record is ever left pointing at nothing.
struct ArchiveMergeSummary: Hashable, Sendable {
    var inserted = 0
    var identical = 0
    var keptLocal = 0
    var replacedByImport = 0
    var skippedDifferentIdentity = 0
    var skippedChildren = 0
    var skippedByChoice = 0
    var conflicts: [ArchiveConflict] = []
    /// Archive records with a different ID but the same name as a local record (categories and
    /// commitments). Imported separately unless the caller chooses `skipImported`.
    var similarNames: [ArchiveConflict] = []
}

struct ArchiveRestoreSummary: Hashable, Sendable {
    var counts: ArchiveCounts
}

/// Restores an archive into a store. Replace makes the store match the archive. Merge keeps
/// both sides: new records are added, identical ones are skipped, and records with the same
/// ID but different content are conflicts the caller resolves one by one (default keep local).
/// Both validate the archive before touching the store and save once, so a failure leaves the
/// store as it was. Take a backup before a Replace: it cannot be undone.
enum ArchiveImporter {
    // MARK: Replace

    /// `beforeSave` runs after every record is reconciled and before the single save.
    /// A throw rolls everything back; tests use it to simulate an interruption during
    /// replacement (AC-035).
    @MainActor
    static func replace(
        _ payload: ArchivePayload,
        into context: ModelContext,
        defaults: UserDefaults,
        beforeSave: (() throws -> Void)? = nil
    ) throws -> ArchiveRestoreSummary {
        let problems = ArchiveCodec.validate(payload)
        guard problems.isEmpty else { throw ArchiveError.integrity(problems) }
        do {
            try reconcile(payload.categories, in: context, id: \.id, localID: \CategoryRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            // A backup written before financial categories existed carries no opinion about them, so
            // a replace leaves them in place instead of clearing them.
            if let financialCategories = payload.financialCategories {
                try reconcile(financialCategories, in: context, id: \.id, localID: \FinancialCategoryRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // Same rule for the FIN-03 income records: a backup from before they existed leaves
            // the local sources, expectations and receipts alone.
            if let incomeSources = payload.incomeSources {
                try reconcile(incomeSources, in: context, id: \.id, localID: \IncomeSourceRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            if let expectedIncomeEvents = payload.expectedIncomeEvents {
                try reconcile(expectedIncomeEvents, in: context, id: \.id, localID: \ExpectedIncomeEventRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // Same rule for the FIN-19 accounts, and they come before the transactions that
            // reference them.
            if let financialAccounts = payload.financialAccounts {
                try reconcile(financialAccounts, in: context, id: \.id, localID: \FinancialAccountRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // FIN-11's goals come before the transactions that link to them, so a restored
            // contribution never points at a goal the archive did not carry.
            if let savingsGoals = payload.savingsGoals {
                try reconcile(savingsGoals, in: context, id: \.id, localID: \SavingsGoalRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            if let transactions = payload.transactions {
                try reconcile(transactions, in: context, id: \.id, localID: \TransactionRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // FIN-12's rollover events, which an older archive does not carry.
            if let rolloverEvents = payload.rolloverEvents {
                try reconcile(rolloverEvents, in: context, id: \.id, localID: \RolloverEventRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // FIN-12's rollover rules, which an older archive does not carry. They are matched by
            // category, not by record id, because the store keeps one rule per category.
            if let rolloverRules = payload.rolloverRules {
                try reconcile(rolloverRules, in: context, id: \.categoryID, localID: \RolloverRuleRecord.categoryID) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // FIN-10's review records, which an older archive does not carry.
            if let reviewExplanations = payload.reviewExplanations {
                try reconcile(reviewExplanations, in: context, id: \.id, localID: \ReviewExplanationRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            if let completedReviews = payload.completedReviews {
                try reconcile(completedReviews, in: context, id: \.id, localID: \CompletedReviewRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // #262: the Category Intelligence records, which an archive written before format 10 does
            // not carry. A rule's initialiser is where its scope is enforced, so it is built through
            // the throwing reconcile and a rule that cannot be built fails the whole restore rather
            // than being dropped on its own.
            if let categoryRules = payload.categoryRules {
                try reconcileThrowing(categoryRules, in: context, id: \.id, localID: \CategoryRuleRecord.id) { try $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // Candidates before suggestions: a suggestion names the candidate it is about.
            if let categoryCandidates = payload.categoryCandidates {
                try reconcile(categoryCandidates, in: context, id: \.id, localID: \CategoryCandidateRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            if let categorySuggestions = payload.categorySuggestions {
                try reconcile(categorySuggestions, in: context, id: \.id, localID: \CategorySuggestionRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // The amendment audit comes after the movements it describes, and a backup written before
            // the amendment path existed carries no opinion about it.
            if let transactionAmendments = payload.transactionAmendments {
                try reconcile(transactionAmendments, in: context, id: \.id, localID: \TransactionAmendmentRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            // Same rule for the FIN-05 plan: a backup from before budgets existed leaves the local
            // budgets and allocations alone.
            if let budgets = payload.budgets {
                try reconcile(budgets, in: context, id: \.id, localID: \BudgetRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            if let budgetAllocations = payload.budgetAllocations {
                try reconcile(budgetAllocations, in: context, id: \.id, localID: \BudgetAllocationRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            }
            try reconcile(payload.commitments, in: context, id: \.id, localID: \CommitmentRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try reconcile(payload.pauseIntervals, in: context, id: \.id, localID: \CommitmentPauseIntervalRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try reconcile(payload.workingAccounts, in: context, id: \.id, localID: \WorkingAccountRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try reconcile(payload.workingEntries, in: context, id: \.id, localID: \WorkingAccountEntryRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try reconcile(payload.completedSnapshots, in: context, id: \.id, localID: \CompletedAccountSnapshotRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try reconcile(payload.completedEntries, in: context, id: \.id, localID: \CompletedAccountEntrySnapshotRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try reconcile(payload.amendmentEvents, in: context, id: \.id, localID: \AmendmentEventRecord.id) { $0.makeRecord() } update: { $0.apply(to: $1) }
            try beforeSave?()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        apply(payload.settings, to: defaults, onlyWhereUnset: false)
        return ArchiveRestoreSummary(counts: payload.counts)
    }

    /// Makes the store's records of one type equal to the archive's: update matches, insert new,
    /// delete the rest.
    @MainActor
    private static func reconcile<DTO, Rec: PersistentModel>(
        _ items: [DTO],
        in context: ModelContext,
        id: KeyPath<DTO, UUID>,
        localID: KeyPath<Rec, UUID>,
        make: (DTO) -> Rec,
        update: (DTO, Rec) -> Void
    ) throws {
        let locals = try context.fetch(FetchDescriptor<Rec>())
        var byID: [UUID: Rec] = [:]
        for record in locals { byID[record[keyPath: localID]] = record }
        let incoming = Set(items.map { $0[keyPath: id] })
        for record in locals where !incoming.contains(record[keyPath: localID]) {
            context.delete(record)
        }
        for item in items {
            if let existing = byID[item[keyPath: id]] {
                update(item, existing)
            } else {
                context.insert(make(item))
            }
        }
    }

    /// `reconcile` for a record whose initialiser validates: the same matching and deletion, with a
    /// `make` that can refuse. One record that cannot be built rolls the whole restore back, which is
    /// the behaviour an archive with an unreadable record should have.
    @MainActor
    private static func reconcileThrowing<DTO, Rec: PersistentModel>(
        _ items: [DTO],
        in context: ModelContext,
        id: KeyPath<DTO, UUID>,
        localID: KeyPath<Rec, UUID>,
        make: (DTO) throws -> Rec,
        update: (DTO, Rec) -> Void
    ) throws {
        let locals = try context.fetch(FetchDescriptor<Rec>())
        var byID: [UUID: Rec] = [:]
        for record in locals { byID[record[keyPath: localID]] = record }
        let incoming = Set(items.map { $0[keyPath: id] })
        for record in locals where !incoming.contains(record[keyPath: localID]) {
            context.delete(record)
        }
        for item in items {
            if let existing = byID[item[keyPath: id]] {
                update(item, existing)
            } else {
                context.insert(try make(item))
            }
        }
    }

    // MARK: Merge

    /// What a merge would do, without changing anything.
    @MainActor
    static func previewMerge(_ payload: ArchivePayload, into context: ModelContext) throws -> ArchiveMergeSummary {
        // The refund check is a projection of the merge, not a dry run, so a preview can report it.
        try refuseRefundsTheMergeWouldOverdraw(payload, choices: [:], in: context)
        return try runMerge(payload, into: context, choices: [:], dryRun: true)
    }

    @MainActor
    static func merge(
        _ payload: ArchivePayload,
        into context: ModelContext,
        defaults: UserDefaults,
        choices: [UUID: ArchiveConflictChoice] = [:],
        settings: ArchiveSettingsChoice = .keepLocal
    ) throws -> ArchiveMergeSummary {
        let summary: ArchiveMergeSummary
        do {
            // A file can be sound on its own and still overdraw an expense the store already holds,
            // because a merge adds the file's refunds to the ones already there. That is checked
            // before the merge writes anything, not after: runMerge inserts as it goes, so a check
            // afterwards would already have changed the context and a refusal would depend on a
            // rollback discarding inserted objects.
            try refuseRefundsTheMergeWouldOverdraw(payload, choices: choices, in: context)
            summary = try runMerge(payload, into: context, choices: choices, dryRun: false)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        switch settings {
        case .keepLocal: break
        case .fillUnset: apply(payload.settings, to: defaults, onlyWhereUnset: true)
        case .useImported: apply(payload.settings, to: defaults, onlyWhereUnset: false)
        }
        return summary
    }

    /// The refunds a merge would leave in the store, against the expenses they name. Computed from
    /// the file and the store before anything is written, because `runMerge` inserts as it goes: a
    /// check afterwards would already have changed the context, and a refusal would then depend on a
    /// rollback discarding objects it has already inserted. Only the expenses the file touches are
    /// checked, so a merge cannot fail over a part of the store the file says nothing about
    /// (FIN-07 review, finding 2).
    ///
    /// A refund the merge would skip because its account was skipped still counts here, which can
    /// only refuse a merge, never let an overdraw through.
    private static func refuseRefundsTheMergeWouldOverdraw(
        _ payload: ArchivePayload,
        choices: [UUID: ArchiveConflictChoice],
        in context: ModelContext
    ) throws {
        var importedByID: [UUID: ArchiveTransaction] = [:]
        for item in payload.transactions ?? [] where importedByID[item.id] == nil {
            importedByID[item.id] = item
        }
        guard !importedByID.isEmpty else { return }

        let locals = try context.fetch(FetchDescriptor<TransactionRecord>())
        var localByID: [UUID: TransactionRecord] = [:]
        for record in locals { localByID[record.id] = record }

        var touched = Set(importedByID.keys)
        for item in importedByID.values where item.kindRawValue == TransactionKind.refund.rawValue {
            if let linked = item.linkedTransactionID { touched.insert(linked) }
        }

        // What each movement is once the merge is done: a movement with no local twin is inserted, an
        // identical twin keeps the local row, and a conflicting twin follows the caller's choice.
        var kindByID: [UUID: String] = [:]
        var amountByID: [UUID: Decimal] = [:]
        var linkedByID: [UUID: UUID] = [:]
        for record in locals {
            kindByID[record.id] = record.kindRawValue
            amountByID[record.id] = Decimal(string: record.amountCanonical) ?? 0
            if let linked = record.linkedTransactionID { linkedByID[record.id] = linked }
        }
        for item in importedByID.values {
            if let local = localByID[item.id],
               ArchiveTransaction(local) != item,
               choices[item.id] != .useImported {
                continue
            }
            kindByID[item.id] = item.kindRawValue
            amountByID[item.id] = Decimal(string: item.amountCanonical) ?? 0
            if let linked = item.linkedTransactionID {
                linkedByID[item.id] = linked
            } else {
                linkedByID.removeValue(forKey: item.id)
            }
        }

        var refunded: [UUID: Decimal] = [:]
        for (id, kind) in kindByID where kind == TransactionKind.refund.rawValue {
            guard let linked = linkedByID[id] else { continue }
            refunded[linked, default: 0] += amountByID[id] ?? 0
        }

        var problems: [String] = []
        for id in touched.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard kindByID[id] == TransactionKind.expense.rawValue, let total = refunded[id] else { continue }
            if total > (amountByID[id] ?? 0) {
                problems.append("refunds against \(id) add up to more than the expense records")
            }
        }
        guard problems.isEmpty else { throw ArchiveError.integrity(problems) }
    }

    private struct Tally {
        var summary = ArchiveMergeSummary()
        var skipped: Set<UUID> = []
    }

    @MainActor
    private static func runMerge(
        _ payload: ArchivePayload,
        into context: ModelContext,
        choices: [UUID: ArchiveConflictChoice],
        dryRun: Bool
    ) throws -> ArchiveMergeSummary {
        let problems = ArchiveCodec.validate(payload)
        guard problems.isEmpty else { throw ArchiveError.integrity(problems) }
        var tally = Tally()

        try mergeKind(
            payload.categories, kind: .category, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.name }, localID: \CategoryRecord.id,
            localDTO: { ArchiveCategory($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: { Self.normalized($0.name) }, localSimilar: { Self.normalized($0.name) },
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let afterCategories = tally.skipped
        try mergeKind(
            payload.financialCategories ?? [], kind: .financialCategory, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.name }, localID: \FinancialCategoryRecord.id,
            localDTO: { ArchiveFinancialCategory($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: { Self.normalized($0.name) }, localSimilar: { Self.normalized($0.name) },
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.incomeSources ?? [], kind: .incomeSource, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.name }, localID: \IncomeSourceRecord.id,
            localDTO: { ArchiveIncomeSource($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: { Self.normalized($0.name) }, localSimilar: { Self.normalized($0.name) },
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let incomeSourcesSkipped = tally.skipped
        try mergeKind(
            payload.expectedIncomeEvents ?? [], kind: .expectedIncomeEvent, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.expectedDateISO }, localID: \ExpectedIncomeEventRecord.id,
            localDTO: { ArchiveExpectedIncomeEvent($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { event in
                guard let source = event.sourceID else { return false }
                return incomeSourcesSkipped.contains(source)
            },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let expectedEventsSkipped = tally.skipped
        try mergeKind(
            payload.financialAccounts ?? [], kind: .financialAccount, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.name }, localID: \FinancialAccountRecord.id,
            localDTO: { ArchiveFinancialAccount($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: { Self.normalized($0.name) }, localSimilar: { Self.normalized($0.name) },
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let accountsSkipped = tally.skipped
        // Goals come before the contributions that name them, so a contribution whose goal was left
        // out can be left out with it rather than restored pointing at nothing (FIN-11).
        try mergeKind(
            payload.savingsGoals ?? [], kind: .savingsGoal, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.name }, localID: \SavingsGoalRecord.id,
            localDTO: { ArchiveSavingsGoal($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: { Self.normalized($0.name) }, localSimilar: { Self.normalized($0.name) },
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let goalsSkipped = tally.skipped
        // FIN-12's carried balances, which an older archive does not carry.
        try mergeKind(
            payload.rolloverEvents ?? [], kind: .rolloverEvent, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.fromPeriodStartISO }, localID: \RolloverEventRecord.id,
            localDTO: { ArchiveRolloverEvent($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        // FIN-12's rollover rules, matched by category because the store keeps one rule per category.
        // A conflict is shown to a person choosing between this device and the backup, so it is
        // labelled with the category's name, built once here: this device's name for the category
        // first, then the backup's, and a plain fallback for a category neither one carries.
        var categoryNames: [UUID: String] = [:]
        for item in payload.financialCategories ?? [] { categoryNames[item.id] = item.name }
        for record in try context.fetch(FetchDescriptor<FinancialCategoryRecord>()) { categoryNames[record.id] = record.name }
        try mergeKind(
            payload.rolloverRules ?? [], kind: .rolloverRule, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.categoryID, label: { categoryNames[$0.categoryID] ?? "Unnamed category" }, localID: \RolloverRuleRecord.categoryID,
            localDTO: { ArchiveRolloverRule($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.transactions ?? [], kind: .transaction, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.dateISO }, localID: \TransactionRecord.id,
            localDTO: { ArchiveTransaction($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { receipt in
                if let event = receipt.linkedExpectedEventID, expectedEventsSkipped.contains(event) {
                    return true
                }
                if let account = receipt.accountID, accountsSkipped.contains(account) {
                    return true
                }
                // A contribution whose goal was left out has nothing to point at, so it is left out
                // with it rather than restored pointing at a goal that is not there (FIN-11).
                if let goal = receipt.linkedSavingsGoalID, goalsSkipped.contains(goal) {
                    return true
                }
                return false
            },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let transactionsSkipped = tally.skipped
        try mergeKind(
            payload.transactionAmendments ?? [], kind: .transactionAmendment, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.reason }, localID: \TransactionAmendmentRecord.id,
            localDTO: { ArchiveTransactionAmendment($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { amendment in
                amendment.kindRawValue != TransactionAmendmentKind.deleted.rawValue
                    && transactionsSkipped.contains(amendment.transactionID)
            },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.reviewExplanations ?? [], kind: .reviewExplanation, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.lineKey }, localID: \ReviewExplanationRecord.id,
            localDTO: { ArchiveReviewExplanation($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil, parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.completedReviews ?? [], kind: .completedReview, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.periodStartISO }, localID: \CompletedReviewRecord.id,
            localDTO: { ArchiveCompletedReview($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil, parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.budgets ?? [], kind: .budget, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.periodStartISO }, localID: \BudgetRecord.id,
            localDTO: { ArchiveBudget($0) }, secondaryKey: { $0.periodStartISO },
            localSecondary: { $0.periodStartISO }, similarKey: nil, localSimilar: nil, parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let budgetsSkipped = tally.skipped
        try mergeKind(
            payload.budgetAllocations ?? [], kind: .budgetAllocation, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.amountCanonical }, localID: \BudgetAllocationRecord.id,
            localDTO: { ArchiveBudgetAllocation($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { allocation in budgetsSkipped.contains(allocation.budgetID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.commitments, kind: .commitment, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.name }, localID: \CommitmentRecord.id,
            localDTO: { ArchiveCommitment($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: { Self.normalized($0.name) }, localSimilar: { Self.normalized($0.name) },
            parentSkipped: { afterCategories.contains($0.categoryID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let afterCommitments = tally.skipped
        try mergeKind(
            payload.pauseIntervals, kind: .pauseInterval, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.startDateISO }, localID: \CommitmentPauseIntervalRecord.id,
            localDTO: { ArchivePauseInterval($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { afterCommitments.contains($0.commitmentID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.completedSnapshots, kind: .completedSnapshot, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.versionKey }, localID: \CompletedAccountSnapshotRecord.id,
            localDTO: { ArchiveCompletedSnapshot($0) }, secondaryKey: { $0.versionKey },
            localSecondary: { $0.versionKey }, similarKey: nil, localSimilar: nil, parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let snapshotsSkipped = tally.skipped
        try mergeKind(
            payload.completedEntries, kind: .completedEntry, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.commitmentName }, localID: \CompletedAccountEntrySnapshotRecord.id,
            localDTO: { ArchiveCompletedEntry($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { snapshotsSkipped.contains($0.snapshotID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.workingAccounts, kind: .workingAccount, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.versionKey }, localID: \WorkingAccountRecord.id,
            localDTO: { ArchiveWorkingAccount($0) }, secondaryKey: { $0.versionKey },
            localSecondary: { $0.versionKey }, similarKey: nil, localSimilar: nil,
            parentSkipped: { account in
                let references = [account.completedSnapshotID, account.parentSnapshotID].compactMap { $0 }
                return references.contains { snapshotsSkipped.contains($0) }
            },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let beforeEntries = tally.skipped
        try mergeKind(
            payload.workingEntries, kind: .workingEntry, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.entryKey }, localID: \WorkingAccountEntryRecord.id,
            localDTO: { ArchiveWorkingEntry($0) }, secondaryKey: { $0.entryKey },
            localSecondary: { $0.entryKey }, similarKey: nil, localSimilar: nil,
            parentSkipped: { beforeEntries.contains($0.workingAccountID) || beforeEntries.contains($0.commitmentID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        try mergeKind(
            payload.amendmentEvents, kind: .amendmentEvent, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.periodLineageKey }, localID: \AmendmentEventRecord.id,
            localDTO: { ArchiveAmendmentEvent($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { beforeEntries.contains($0.workingAccountID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        // #262: the Category Intelligence records. A rule is rebuilt through its validating
        // initialiser, so a rule the archive cannot describe stops the merge instead of being
        // stored unreadable. Candidates come before the suggestions that name them.
        try mergeKind(
            payload.categoryRules ?? [], kind: .categoryRule, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.matchPattern }, localID: \CategoryRuleRecord.id,
            localDTO: { ArchiveCategoryRule($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: nil,
            make: { try $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let skippedRules = tally.skipped
        try mergeKind(
            payload.categoryCandidates ?? [], kind: .categoryCandidate, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.descriptionText }, localID: \CategoryCandidateRecord.id,
            localDTO: { ArchiveCategoryCandidate($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: nil,
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        let skippedCandidates = tally.skipped.subtracting(skippedRules)
        try mergeKind(
            payload.categorySuggestions ?? [], kind: .categorySuggestion, context: context, choices: choices, dryRun: dryRun, tally: &tally,
            id: \.id, label: { $0.confidenceBandRawValue }, localID: \CategorySuggestionRecord.id,
            localDTO: { ArchiveCategorySuggestion($0) }, secondaryKey: nil, localSecondary: nil,
            similarKey: nil, localSimilar: nil,
            parentSkipped: { skippedCandidates.contains($0.candidateID) },
            make: { $0.makeRecord() }, update: { $0.apply(to: $1) }
        )
        return tally.summary
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    @MainActor
    private static func mergeKind<DTO: Hashable, Rec: PersistentModel>(
        _ items: [DTO],
        kind: ArchiveItemKind,
        context: ModelContext,
        choices: [UUID: ArchiveConflictChoice],
        dryRun: Bool,
        tally: inout Tally,
        id: KeyPath<DTO, UUID>,
        label: (DTO) -> String,
        localID: KeyPath<Rec, UUID>,
        localDTO: (Rec) -> DTO,
        secondaryKey: ((DTO) -> String)?,
        localSecondary: ((Rec) -> String)?,
        similarKey: ((DTO) -> String)?,
        localSimilar: ((Rec) -> String)?,
        parentSkipped: ((DTO) -> Bool)?,
        make: (DTO) throws -> Rec,
        update: (DTO, Rec) -> Void
    ) throws {
        let locals = try context.fetch(FetchDescriptor<Rec>())
        var byID: [UUID: Rec] = [:]
        var bySecondary: [String: Rec] = [:]
        var bySimilar: [String: Rec] = [:]
        for record in locals {
            byID[record[keyPath: localID]] = record
            if let localSecondary { bySecondary[localSecondary(record)] = record }
            if let localSimilar { bySimilar[localSimilar(record)] = record }
        }
        for item in items {
            let itemID = item[keyPath: id]
            if let parentSkipped, parentSkipped(item) {
                tally.summary.skippedChildren += 1
                tally.skipped.insert(itemID)
                continue
            }
            if let existing = byID[itemID] {
                if localDTO(existing) == item {
                    tally.summary.identical += 1
                    continue
                }
                tally.summary.conflicts.append(ArchiveConflict(kind: kind, itemID: itemID, label: label(item)))
                if choices[itemID] == .useImported {
                    tally.summary.replacedByImport += 1
                    if !dryRun { update(item, existing) }
                } else {
                    tally.summary.keptLocal += 1
                }
                continue
            }
            if let secondaryKey, bySecondary[secondaryKey(item)] != nil {
                tally.summary.skippedDifferentIdentity += 1
                tally.skipped.insert(itemID)
                continue
            }
            if let similarKey, bySimilar[similarKey(item)] != nil {
                tally.summary.similarNames.append(ArchiveConflict(kind: kind, itemID: itemID, label: label(item)))
                if choices[itemID] == .skipImported {
                    tally.summary.skippedByChoice += 1
                    tally.skipped.insert(itemID)
                    continue
                }
            }
            tally.summary.inserted += 1
            if !dryRun { context.insert(try make(item)) }
        }
    }

    // MARK: Settings

    /// Replace overwrites stored preferences with the archive's values (a value the archive
    /// does not carry is cleared). Merge only fills preferences that are not set locally.
    static func apply(_ settings: ArchiveSettings, to defaults: UserDefaults, onlyWhereUnset: Bool) {
        func put(_ value: Any?, _ key: String) {
            if onlyWhereUnset {
                guard let value, defaults.object(forKey: key) == nil else { return }
                defaults.set(value, forKey: key)
            } else if let value {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        put(settings.accountingDay, FirstLaunchSetup.accountingDayKey)
        put(settings.primaryCurrencyCode, FirstLaunchSetup.primaryCurrencyCodeKey)
        put(settings.monthEndReminderEnabled, ReminderPreferences.monthEndEnabledKey)
        put(settings.monthEndReminderTime, ReminderPreferences.monthEndTimeKey)
        put(settings.midMonthNudgeEnabled, ReminderPreferences.midMonthNudgeEnabledKey)
        put(settings.listGroupingEnabled, "listGroupingEnabled")
        put(settings.listSortPreference, "listSortPreference")
    }
}
