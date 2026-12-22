import Foundation
import SwiftData

// FIN-04 (issue #79): the financial category record, its defaults, its validation rules and the
// management operations every later Stage 6 capability uses. FIN-02 section 5.3 defines the
// record and the separation from the Phase 1 `CategoryRecord`; the owner approved that document
// on 9 December 2026. This file implements it and adds nothing that contradicts it.

// MARK: - Record

/// A category for budgets, allocations and transactions (FIN-02 section 5.3). Deliberately a
/// separate record from the Phase 1 `CategoryRecord`: commitment categories carry the AC-011
/// rename and delete rules that protect commitment history, while a financial category must be
/// archivable without touching a completed budget or a recorded transaction. Merging the two
/// would couple two histories that freeze at different moments.
///
/// `canonicalKey` is set only on the seeded defaults and never changes, so an import, a restore or
/// a second device can recognise a default even after the user renames it. `sortOrder` is the
/// user's order inside one group (a kind, split by expense nature) in steps of
/// `FinancialCategoryRules.orderStep`.
@Model
final class FinancialCategoryRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var kindRawValue: String
    var expenseNatureRawValue: String?
    var canonicalKey: String?
    var isArchived: Bool
    var sortOrder: Int
    /// #262: the presentation a category carries. All three are optional so a store written before
    /// they existed opens without a migration of its own; nil means "use the default", which is what
    /// the picker and the archive both read.
    var colorTokenRawValue: String? = nil
    var symbolName: String? = nil
    var summary: String? = nil
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        kindRawValue: String,
        expenseNatureRawValue: String? = nil,
        canonicalKey: String? = nil,
        isArchived: Bool = false,
        sortOrder: Int,
        colorTokenRawValue: String? = nil,
        symbolName: String? = nil,
        summary: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.kindRawValue = kindRawValue
        self.expenseNatureRawValue = expenseNatureRawValue
        self.canonicalKey = canonicalKey
        self.isArchived = isArchived
        self.sortOrder = sortOrder
        self.colorTokenRawValue = colorTokenRawValue
        self.symbolName = symbolName
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var kind: FinancialCategoryKind? {
        FinancialCategoryKind(rawValue: kindRawValue)
    }

    var expenseNature: FinancialCategoryExpenseNature? {
        expenseNatureRawValue.flatMap(FinancialCategoryExpenseNature.init(rawValue:))
    }

    var isDefault: Bool { canonicalKey != nil }

    /// #262: the token the picker draws. An unset or unrecognised value falls back to the default
    /// rather than failing to draw, because a category restored from an older archive has neither.
    var colorToken: FinancialCategoryMetadata.ColorToken {
        FinancialCategoryMetadata.colorToken(rawValue: colorTokenRawValue) ?? FinancialCategoryMetadata.defaultColorToken
    }

    /// The symbol the picker draws, with the same fallback rule as the token.
    var displaySymbolName: String {
        FinancialCategoryMetadata.symbolName(rawValue: symbolName) ?? FinancialCategoryMetadata.defaultSymbolName
    }
}

// MARK: - Kinds, natures and uses

/// FIN-02 section 5.3 kinds. Fixed obligations and variable spending are both `expense`; the
/// nature below only labels the default set and the picker, it never changes how an amount counts.
enum FinancialCategoryKind: String, CaseIterable, Sendable {
    case expense
    case income
    case savings
}

enum FinancialCategoryExpenseNature: String, CaseIterable, Sendable {
    case fixed
    case variable
}

/// Where a category may be used. The transaction layer (FIN-07) and the budget layer (FIN-05)
/// call `FinancialCategoryRules.validate` before they accept a category, so an invalid pairing is
/// rejected at the boundary rather than stored.
enum FinancialCategoryUse: String, CaseIterable, Sendable {
    /// An `expense` or `refund` transaction (FIN-02 section 5.4: a category is required for both).
    case expenseTransaction
    /// An `income` transaction, when the user files income under a category.
    case incomeTransaction
    /// A contribution toward a savings goal.
    case savingsContribution
    /// A budget line for the period (any kind).
    case budgetAllocation
    /// A transfer never carries a category (FIN-02 section 5.4: "A transfer has no category"), so
    /// every kind rejects this use.
    case transfer
}

// MARK: - Errors

enum FinancialCategoryError: Error, Equatable {
    case nameRequired
    case nameTooLong(max: Int)
    case duplicateName(String)
    case categoryNotFound
    case unknownKind(String)
    case invalidUse(use: FinancialCategoryUse, kind: String)
    case categoryArchived
    case categoryInUse
    case defaultCategoryIsArchiveOnly
    case categoriesFromDifferentGroups
    case unsavedChangesMustBeSaved
    /// #262: a colour token that is not one of the design system's tokens.
    case unknownColorToken(String)
    /// #262: a symbol that is not one of the symbols the app ships.
    case unknownSymbolName(String)
    /// #262: a summary longer than the field the picker and the archive both store.
    case summaryTooLong(max: Int)
}

// MARK: - Rules

/// The validation FIN-04 owns. Pure and main-actor free, so the budget and transaction layers can
/// call it from anywhere.
enum FinancialCategoryRules {
    static let maximumNameLength = 60
    static let orderStep = 10

    static func kind(rawValue: String) -> FinancialCategoryKind? {
        FinancialCategoryKind(rawValue: rawValue)
    }

    static func permittedUses(for kind: FinancialCategoryKind) -> Set<FinancialCategoryUse> {
        switch kind {
        case .expense:
            return [.expenseTransaction, .budgetAllocation]
        case .income:
            return [.incomeTransaction, .budgetAllocation]
        case .savings:
            return [.savingsContribution, .budgetAllocation]
        }
    }

    /// Rejects an unknown stored kind, then a use the kind does not permit.
    static func validate(kindRawValue: String, for use: FinancialCategoryUse) throws {
        guard let kind = kind(rawValue: kindRawValue) else {
            throw FinancialCategoryError.unknownKind(kindRawValue)
        }
        try validate(kind: kind, for: use)
    }

    static func validate(kind: FinancialCategoryKind, for use: FinancialCategoryUse) throws {
        guard permittedUses(for: kind).contains(use) else {
            throw FinancialCategoryError.invalidUse(use: use, kind: kind.rawValue)
        }
    }

    /// The check every caller that is about to store a reference makes: the category must exist,
    /// must not be archived, and must permit the use.
    static func validate(_ record: FinancialCategoryRecord, for use: FinancialCategoryUse) throws {
        guard !record.isArchived else { throw FinancialCategoryError.categoryArchived }
        try validate(kindRawValue: record.kindRawValue, for: use)
    }

    /// Trims, then rejects an empty or over-long name.
    static func validatedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FinancialCategoryError.nameRequired }
        guard trimmed.count <= maximumNameLength else {
            throw FinancialCategoryError.nameTooLong(max: maximumNameLength)
        }
        return trimmed
    }

    /// Case-, diacritic- and whitespace-insensitive form used for duplicate detection and import
    /// mapping. Two names that differ only in those ways are the same name.
    static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Expense categories are grouped by nature; every other kind is one group.
    static func groupKey(kind: FinancialCategoryKind, nature: FinancialCategoryExpenseNature?) -> String {
        switch kind {
        case .expense:
            return "expense.\((nature ?? .variable).rawValue)"
        case .income:
            return "income"
        case .savings:
            return "savings"
        }
    }
}

// MARK: - Defaults

struct FinancialCategoryDefault: Hashable, Sendable {
    var key: String
    var name: String
    var kind: FinancialCategoryKind
    var nature: FinancialCategoryExpenseNature?
    var order: Int
}

/// The default set FIN-04 ships: income, fixed obligations, variable spending and savings. Every
/// default is an ordinary record the user can rename, reorder or archive; the fixed identifier
/// and the `canonicalKey` are what keep it recognisable afterwards.
///
/// Transfers are deliberately absent: FIN-02 section 5.4 says a transfer has no category and
/// counts as neither income nor expense, so a transfer default would be a category nothing may
/// use. Issue #79's "transfers" bullet is met by rejecting the transfer use for every kind.
enum FinancialCategoryDefaults {
    static let all: [FinancialCategoryDefault] = [
        FinancialCategoryDefault(key: "salary", name: "Salary", kind: .income, nature: nil, order: 10),
        FinancialCategoryDefault(key: "other-income", name: "Other income", kind: .income, nature: nil, order: 20),

        FinancialCategoryDefault(key: "housing", name: "Housing", kind: .expense, nature: .fixed, order: 10),
        FinancialCategoryDefault(key: "utilities", name: "Utilities", kind: .expense, nature: .fixed, order: 20),
        FinancialCategoryDefault(key: "insurance", name: "Insurance", kind: .expense, nature: .fixed, order: 30),
        FinancialCategoryDefault(key: "debt-payments", name: "Debt repayments", kind: .expense, nature: .fixed, order: 40),

        FinancialCategoryDefault(key: "groceries", name: "Groceries", kind: .expense, nature: .variable, order: 10),
        FinancialCategoryDefault(key: "transport", name: "Transport", kind: .expense, nature: .variable, order: 20),
        FinancialCategoryDefault(key: "eating-out", name: "Eating out", kind: .expense, nature: .variable, order: 30),
        FinancialCategoryDefault(key: "health", name: "Health", kind: .expense, nature: .variable, order: 40),
        FinancialCategoryDefault(key: "personal", name: "Personal", kind: .expense, nature: .variable, order: 50),
        FinancialCategoryDefault(key: "giving", name: "Giving", kind: .expense, nature: .variable, order: 60),

        FinancialCategoryDefault(key: "emergency-fund", name: "Emergency fund", kind: .savings, nature: nil, order: 10),
        FinancialCategoryDefault(key: "investments", name: "Investments", kind: .savings, nature: nil, order: 20)
    ]

    /// Fixed identifiers keep the seeded set identical on every device and across a restore, so a
    /// reference to a default survives a backup and a merge.
    static func id(forKey key: String) -> UUID? {
        guard let suffix = suffix(forKey: key) else { return nil }
        return UUID(uuid: (0xF0, 0xFF, 0xEE, 0x04, 0x00, 0x00, 0x40, 0x00,
                           0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, suffix))
    }

    private static func suffix(forKey key: String) -> UInt8? {
        switch key {
        case "salary": return 0x01
        case "other-income": return 0x02
        case "housing": return 0x03
        case "utilities": return 0x04
        case "insurance": return 0x05
        case "debt-payments": return 0x06
        case "groceries": return 0x07
        case "transport": return 0x08
        case "eating-out": return 0x09
        case "health": return 0x0A
        case "personal": return 0x0B
        case "giving": return 0x0C
        case "emergency-fund": return 0x0D
        case "investments": return 0x0E
        default: return nil
        }
    }
}

// MARK: - Usage

/// How many stored records depend on a category. FIN-04 ships the rule that a referenced category
/// is archived, never deleted. FIN-05 counts budget lines here and FIN-07 counts transactions.
struct FinancialCategoryUsage: Equatable, Sendable {
    var transactionCount: Int
    var budgetLineCount: Int

    init(transactionCount: Int = 0, budgetLineCount: Int = 0) {
        self.transactionCount = transactionCount
        self.budgetLineCount = budgetLineCount
    }

    static let none = FinancialCategoryUsage()

    var isReferenced: Bool { transactionCount > 0 || budgetLineCount > 0 }

    /// What currently depends on a category: the budget lines planned against it (FIN-05), and the
    /// transactions filed under it (FIN-07). A category that any of these
    /// reference is archived rather than deleted, so a plan or a record never loses its label.
    @MainActor
    static func current(for categoryID: UUID, in context: ModelContext) throws -> FinancialCategoryUsage {
        guard try FinancialCategoryManagement.record(id: categoryID, in: context) != nil else {
            throw FinancialCategoryError.categoryNotFound
        }
        let category = categoryID
        let budgetLines = try context.fetchCount(FetchDescriptor<BudgetAllocationRecord>(
            predicate: #Predicate { $0.categoryID == category }
        ))
        let transactions = try context.fetchCount(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.categoryID == category }
        ))
        return FinancialCategoryUsage(transactionCount: transactions, budgetLineCount: budgetLines)
    }
}

// MARK: - Management

/// Category lifecycle: the defaults, create, rename, archive, restore, reorder, guarded delete and
/// the import mapping. The caller owns the `ModelContext`; each operation commits on its own.
@MainActor
enum FinancialCategoryManagement {
    // MARK: Seeding

    /// Inserts the defaults that are missing, once. A default the user archived keeps its
    /// `canonicalKey`, so it is never re-created behind the user's back.
    static func seedDefaultsIfNeeded(in context: ModelContext, now: Date = .now) throws {
        let existing = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
        let existingKeys = Set(existing.compactMap(\.canonicalKey))
        let missing = FinancialCategoryDefaults.all.filter { !existingKeys.contains($0.key) }
        guard !missing.isEmpty else { return }
        try context.transaction {
            for item in missing {
                guard let id = FinancialCategoryDefaults.id(forKey: item.key) else { continue }
                context.insert(FinancialCategoryRecord(
                    id: id,
                    name: item.name,
                    kindRawValue: item.kind.rawValue,
                    expenseNatureRawValue: item.kind == .expense ? (item.nature ?? .variable).rawValue : nil,
                    canonicalKey: item.key,
                    sortOrder: item.order,
                    createdAt: now,
                    updatedAt: now
                ))
            }
        }
    }

    // MARK: Reading

    static func record(id: UUID, in context: ModelContext) throws -> FinancialCategoryRecord? {
        let categoryID = id
        let descriptor = FetchDescriptor<FinancialCategoryRecord>(
            predicate: #Predicate { $0.id == categoryID }
        )
        return try context.fetch(descriptor).first
    }

    /// Every category, ordered for display: by group, then the user's order, then name.
    static func all(in context: ModelContext) throws -> [FinancialCategoryRecord] {
        try ordered(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()))
    }

    static func active(in context: ModelContext, kind: FinancialCategoryKind? = nil) throws -> [FinancialCategoryRecord] {
        try all(in: context).filter { record in
            guard !record.isArchived else { return false }
            guard let kind else { return true }
            return record.kindRawValue == kind.rawValue
        }
    }

    /// The categories a picker may offer for a use: active, and permitted by the kind.
    static func selectable(in context: ModelContext, for use: FinancialCategoryUse) throws -> [FinancialCategoryRecord] {
        try all(in: context).filter { record in
            guard !record.isArchived else { return false }
            guard let kind = record.kind else { return false }
            return FinancialCategoryRules.permittedUses(for: kind).contains(use)
        }
    }

    /// The name to show for a category reference, archived included, so a historical row keeps its
    /// label after the category is archived.
    static func label(for id: UUID, in context: ModelContext) throws -> String? {
        try record(id: id, in: context)?.name
    }

    // MARK: Create and rename

    @discardableResult
    static func create(
        kind: FinancialCategoryKind,
        name: String,
        nature: FinancialCategoryExpenseNature? = nil,
        in context: ModelContext,
        now: Date = .now
    ) throws -> FinancialCategoryRecord {
        let trimmed = try FinancialCategoryRules.validatedName(name)
        let storedNature = kind == .expense ? (nature ?? .variable) : nil
        let peers = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
        try requireUniqueName(trimmed, kind: kind, among: peers, excluding: nil)
        let group = FinancialCategoryRules.groupKey(kind: kind, nature: storedNature)
        let nextOrder = (peers
            .filter { FinancialCategoryRules.groupKey(kind: $0.kind ?? kind, nature: $0.expenseNature) == group }
            .map(\.sortOrder)
            .max() ?? 0) + FinancialCategoryRules.orderStep
        let record = FinancialCategoryRecord(
            name: trimmed,
            kindRawValue: kind.rawValue,
            expenseNatureRawValue: storedNature?.rawValue,
            canonicalKey: nil,
            sortOrder: nextOrder,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Renames any category, defaults included: FIN-04's defaults are editable. The kind and the
    /// canonical key never change, so history and imports keep resolving.
    static func rename(id: UUID, to newName: String, in context: ModelContext, now: Date = .now) throws {
        let trimmed = try FinancialCategoryRules.validatedName(newName)
        guard let target = try record(id: id, in: context) else {
            throw FinancialCategoryError.categoryNotFound
        }
        let peers = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
        guard let kind = target.kind else { throw FinancialCategoryError.unknownKind(target.kindRawValue) }
        try requireUniqueName(trimmed, kind: kind, among: peers, excluding: id)
        try context.transaction {
            target.name = trimmed
            target.updatedAt = now
        }
    }

    // MARK: Archive and restore

    /// Archiving keeps the record, its name and its order: historical rows keep their label and
    /// the category simply stops being offered for new use.
    static func archive(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let target = try record(id: id, in: context) else {
            throw FinancialCategoryError.categoryNotFound
        }
        guard !target.isArchived else { return }
        try context.transaction {
            target.isArchived = true
            target.updatedAt = now
        }
    }

    static func restore(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let target = try record(id: id, in: context) else {
            throw FinancialCategoryError.categoryNotFound
        }
        guard target.isArchived else { return }
        let peers = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
        guard let kind = target.kind else { throw FinancialCategoryError.unknownKind(target.kindRawValue) }
        try requireUniqueName(target.name, kind: kind, among: peers, excluding: id)
        try context.transaction {
            target.isArchived = false
            target.updatedAt = now
        }
    }

    // MARK: Order

    /// Sets the order of one group (a kind, split by expense nature). The caller passes every
    /// active member of that group in its new order; the result is 10, 20, 30 in that order.
    static func reorder(_ orderedIDs: [UUID], in context: ModelContext, now: Date = .now) throws {
        guard !orderedIDs.isEmpty else { return }
        let records = try context.fetch(FetchDescriptor<FinancialCategoryRecord>())
        var byID: [UUID: FinancialCategoryRecord] = [:]
        for record in records { byID[record.id] = record }
        let group = try orderedIDs.map { id -> FinancialCategoryRecord in
            guard let record = byID[id] else { throw FinancialCategoryError.categoryNotFound }
            guard let kind = record.kind else { throw FinancialCategoryError.unknownKind(record.kindRawValue) }
            return record
        }
        let keys = Set(group.map { FinancialCategoryRules.groupKey(kind: $0.kind ?? .expense, nature: $0.expenseNature) })
        guard keys.count == 1 else { throw FinancialCategoryError.categoriesFromDifferentGroups }
        try context.transaction {
            for (index, record) in group.enumerated() {
                record.sortOrder = (index + 1) * FinancialCategoryRules.orderStep
                record.updatedAt = now
            }
        }
    }

    // MARK: Delete

    /// Deletes a custom category only when nothing depends on it. A referenced category is
    /// archived instead, and a default is never deleted: archiving is how a default leaves the
    /// picker, which also stops a deleted default from being re-seeded on the next launch.
    static func delete(
        id: UUID,
        in context: ModelContext,
        usage: FinancialCategoryUsage
    ) throws {
        guard let target = try record(id: id, in: context) else {
            throw FinancialCategoryError.categoryNotFound
        }
        guard !usage.isReferenced else { throw FinancialCategoryError.categoryInUse }
        guard !target.isDefault else { throw FinancialCategoryError.defaultCategoryIsArchiveOnly }
        try context.transaction {
            context.delete(target)
        }
    }

    // MARK: Import mapping

    /// Maps a label from an import file to a category: an exact normalized name first, then a
    /// default's canonical key. Archived categories are included, so an old export still maps.
    /// `nil` means the import has to ask the user rather than guess.
    static func category(matchingImportedLabel label: String, in context: ModelContext) throws -> FinancialCategoryRecord? {
        let normalized = FinancialCategoryRules.normalized(label)
        guard !normalized.isEmpty else { return nil }
        let records = try all(in: context)
        if let exact = records.first(where: { FinancialCategoryRules.normalized($0.name) == normalized }) {
            return exact
        }
        return records.first { record in
            guard let key = record.canonicalKey else { return false }
            return FinancialCategoryRules.normalized(key) == normalized
        }
    }

    // MARK: Helpers

    private static func ordered(_ records: [FinancialCategoryRecord]) -> [FinancialCategoryRecord] {
        let groupOrder = ["income", "expense.fixed", "expense.variable", "savings"]
        return records.sorted { lhs, rhs in
            let lhsGroup = FinancialCategoryRules.groupKey(kind: lhs.kind ?? .expense, nature: lhs.expenseNature)
            let rhsGroup = FinancialCategoryRules.groupKey(kind: rhs.kind ?? .expense, nature: rhs.expenseNature)
            let lhsIndex = groupOrder.firstIndex(of: lhsGroup) ?? groupOrder.count
            let rhsIndex = groupOrder.firstIndex(of: rhsGroup) ?? groupOrder.count
            if lhsIndex != rhsIndex { return lhsIndex < rhsIndex }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func requireUniqueName(
        _ name: String,
        kind: FinancialCategoryKind,
        among peers: [FinancialCategoryRecord],
        excluding excludedID: UUID?
    ) throws {
        let target = FinancialCategoryRules.normalized(name)
        let clash = peers.first { peer in
            guard peer.id != excludedID else { return false }
            guard peer.kindRawValue == kind.rawValue else { return false }
            return FinancialCategoryRules.normalized(peer.name) == target
        }
        if let clash {
            throw FinancialCategoryError.duplicateName(clash.name)
        }
    }
}

// MARK: - Metadata (#262)

/// #262 — the presentation a financial category carries: a colour token, a symbol and an optional
/// summary. The token and the symbol are fixed sets rather than free values, because a colour here is
/// a design token the app already ships and a symbol has to be one the app ships too; an edited
/// archive or a record from another device must not be able to put an arbitrary name or colour into
/// the picker.
///
/// A category created before these fields existed carries nil for all three and draws with
/// `defaultColorToken` and `defaultSymbolName`. Nothing is backfilled for it to render, and an archive
/// written before format 10 restores to nil rather than to a value nobody chose.
enum FinancialCategoryMetadata {
    /// The tokens the picker can draw. These are the design system's category colours; a new one is
    /// added here first, never supplied by a caller.
    enum ColorToken: String, CaseIterable, Sendable {
        case slate
        case sky
        case mint
        case amber
        case rose
        case violet
        case teal
        case sand
    }

    static let defaultColorToken = ColorToken.slate
    static let defaultSymbolName = "tag"
    static let maximumSummaryLength = 140

    /// The symbols a category may carry. Small on purpose: every one is a symbol the app already
    /// draws, and `symbolName(rawValue:)` treats anything else as unset.
    static let symbolNames: [String] = [
        "tag", "house", "cart", "car", "fork.knife", "bolt", "drop", "flame",
        "heart", "cross.case", "graduationcap", "book", "banknote", "creditcard",
        "piggybank", "gift", "airplane", "wifi", "phone", "pawprint"
    ]

    static func colorToken(rawValue: String?) -> ColorToken? {
        guard let rawValue, !rawValue.isEmpty else { return nil }
        return ColorToken(rawValue: rawValue)
    }

    static func symbolName(rawValue: String?) -> String? {
        guard let rawValue, symbolNames.contains(rawValue) else { return nil }
        return rawValue
    }

    /// Validates the three fields together, so a caller cannot store a token while the symbol beside
    /// it goes unchecked. Nil and the empty string both mean "not set", which keeps the default.
    static func validated(
        colorToken: String?,
        symbolName: String?,
        summary: String?
    ) throws -> (colorToken: String?, symbolName: String?, summary: String?) {
        let token = colorToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        let symbol = symbolName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = summary?.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedToken: String?
        if let token, !token.isEmpty {
            guard ColorToken(rawValue: token) != nil else { throw FinancialCategoryError.unknownColorToken(token) }
            resolvedToken = token
        } else {
            resolvedToken = nil
        }

        let resolvedSymbol: String?
        if let symbol, !symbol.isEmpty {
            guard symbolNames.contains(symbol) else { throw FinancialCategoryError.unknownSymbolName(symbol) }
            resolvedSymbol = symbol
        } else {
            resolvedSymbol = nil
        }

        let resolvedSummary: String?
        if let text, !text.isEmpty {
            guard text.count <= maximumSummaryLength else {
                throw FinancialCategoryError.summaryTooLong(max: maximumSummaryLength)
            }
            resolvedSummary = text
        } else {
            resolvedSummary = nil
        }

        return (resolvedToken, resolvedSymbol, resolvedSummary)
    }
}

extension FinancialCategoryManagement {
    /// #262: sets the presentation fields on one category. Validated as a set, so a bad symbol cannot
    /// land beside a good token, and a value that is cleared goes back to nil, which is the default.
    @MainActor
    static func setMetadata(
        id: UUID,
        colorToken: String?,
        symbolName: String?,
        summary: String?,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard let record = try record(id: id, in: context) else {
            throw FinancialCategoryError.categoryNotFound
        }
        let validated = try FinancialCategoryMetadata.validated(
            colorToken: colorToken,
            symbolName: symbolName,
            summary: summary
        )
        try context.transaction {
            record.colorTokenRawValue = validated.colorToken
            record.symbolName = validated.symbolName
            record.summary = validated.summary
            record.updatedAt = now
        }
    }
}
