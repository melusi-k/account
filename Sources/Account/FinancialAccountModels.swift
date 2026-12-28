import Foundation
import SwiftData

/// FIN-19 (issue #94): the accounts the user holds money in. A financial account is defined by the
/// user, in one currency, with an optional opening balance at a date. Nothing here talks to a bank:
/// every figure is calculated from what the user recorded (FIN-02 section 5.6, rule 4.6, FIN-D05).

// MARK: - Kind

enum FinancialAccountKind: String, CaseIterable, Sendable {
    case cash
    case bank
}

/// Which way the money went on one side of a transfer. A transfer is a pair of records and the pair
/// is symmetric in shape, so the direction is what makes a balance calculable: the `debit` side left
/// its account, the `credit` side arrived in its account (FIN-02 section 5.7, 6.1 and 7).
enum TransferDirection: String, CaseIterable, Sendable {
    case debit
    case credit
}

// MARK: - Record

@Model
final class FinancialAccountRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var kindRawValue: String
    var currencyCode: String
    /// Absent means no opening balance was recorded: shown as unavailable, never as zero.
    var openingBalanceCanonical: String?
    var openingBalanceDateISO: String?
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        kindRawValue: String,
        currencyCode: String,
        openingBalanceCanonical: String? = nil,
        openingBalanceDateISO: String? = nil,
        isArchived: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.kindRawValue = kindRawValue
        self.currencyCode = currencyCode
        self.openingBalanceCanonical = openingBalanceCanonical
        self.openingBalanceDateISO = openingBalanceDateISO
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var kind: FinancialAccountKind? { FinancialAccountKind(rawValue: kindRawValue) }

    var openingBalance: DecimalAmount? {
        guard let canonical = openingBalanceCanonical else { return nil }
        return try? DecimalAmount(value: canonical, currencyCode: currencyCode)
    }

    var openingBalanceDate: CivilDate? {
        guard let iso = openingBalanceDateISO else { return nil }
        return try? CivilDate(iso8601: iso)
    }
}

// MARK: - Balance

/// What an account holds, as far as the recorded activity can say. Always a calculation: there is no
/// stored balance and no live bank figure anywhere in this file (rule 4.6, FIN-D05).
struct FinancialAccountBalance: Equatable, Sendable {
    var accountID: UUID
    var currencyCode: String
    /// The recorded opening balance, or nil when none was recorded.
    var openingBalance: Decimal?
    var openingBalanceDateISO: String?
    var recordedIncome: Decimal = 0
    /// Expenses net of the refunds that offset them.
    var recordedExpenses: Decimal = 0
    var receivedTransfers: Decimal = 0
    var sentTransfers: Decimal = 0
    /// Movements on the account that were counted. Movements dated before the opening balance are
    /// not counted, because the opening balance already states the position on that date.
    var countedTransactions: Int = 0
    /// Movements dated before the opening balance, which the balance leaves out on purpose.
    var movementsBeforeOpeningBalance: Int = 0

    var hasOpeningBalance: Bool { openingBalance != nil }

    /// Opening balance plus signed recorded activity. With no opening balance this is the sum of
    /// recorded activity alone, which is what the view labels it as.
    var calculated: Decimal {
        (openingBalance ?? 0) + recordedIncome - recordedExpenses + receivedTransfers - sentTransfers
    }

    /// Nothing recorded and no opening balance: there is no figure to show, and zero would be a
    /// wrong one.
    var hasNothingToShow: Bool { openingBalance == nil && countedTransactions == 0 }
}

// MARK: - Errors

enum FinancialAccountError: Error, Equatable {
    case nameRequired
    case nameTooLong(max: Int)
    case duplicateName(String)
    case accountNotFound
    case accountArchived
    case unsupportedCurrency(String)
    case openingBalanceNeedsADate
    case openingBalanceDateWithoutBalance
    case invalidAmountText
    case ambiguousAmountSeparator
    case accountInUse(count: Int)
}

// MARK: - Rules

enum FinancialAccountRules {
    static let nameLimit = 60

    static func validatedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FinancialAccountError.nameRequired }
        guard trimmed.count <= nameLimit else { throw FinancialAccountError.nameTooLong(max: nameLimit) }
        return trimmed
    }

    static func validatedCurrency(_ code: String) throws -> String {
        guard CurrencyPrecision.minorUnit(for: code) != nil else {
            throw FinancialAccountError.unsupportedCurrency(code)
        }
        return code
    }

    /// An opening balance is a dated statement of what the account held, so the date travels with it
    /// and neither half is allowed on its own.
    static func validatedOpeningBalance(
        _ amount: DecimalAmount?,
        date: CivilDate?
    ) throws -> (amount: DecimalAmount?, date: CivilDate?) {
        switch (amount, date) {
        case (nil, nil):
            return (nil, nil)
        case (.some(let amount), .some(let date)):
            return (amount, date)
        case (.some, nil):
            throw FinancialAccountError.openingBalanceNeedsADate
        case (nil, .some):
            throw FinancialAccountError.openingBalanceDateWithoutBalance
        }
    }
}

// MARK: - Management

@MainActor
enum FinancialAccountManagement {
    // MARK: Reading

    static func account(id: UUID, in context: ModelContext) throws -> FinancialAccountRecord? {
        let target = id
        return try context.fetch(FetchDescriptor<FinancialAccountRecord>(
            predicate: #Predicate { $0.id == target }
        )).first
    }

    static func accounts(in context: ModelContext) throws -> [FinancialAccountRecord] {
        try context.fetch(FetchDescriptor<FinancialAccountRecord>(
            sortBy: [SortDescriptor(\.name, order: .forward)]
        ))
    }

    static func active(in context: ModelContext) throws -> [FinancialAccountRecord] {
        try accounts(in: context).filter { !$0.isArchived }
    }

    /// How many recorded movements reference the account, which is what decides archive-not-delete.
    static func usage(id: UUID, in context: ModelContext) throws -> Int {
        let target = id
        return try context.fetchCount(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.accountID == target }
        ))
    }

    // MARK: Writing

    @discardableResult
    static func create(
        name: String,
        kind: FinancialAccountKind,
        currencyCode: String,
        openingBalance: DecimalAmount? = nil,
        openingBalanceDate: CivilDate? = nil,
        in context: ModelContext,
        now: Date = .now
    ) throws -> FinancialAccountRecord {
        let validatedName = try FinancialAccountRules.validatedName(name)
        let currency = try FinancialAccountRules.validatedCurrency(currencyCode)
        let opening = try FinancialAccountRules.validatedOpeningBalance(openingBalance, date: openingBalanceDate)
        if let opening = opening.amount, opening.currencyCode != currency {
            throw FinancialAccountError.unsupportedCurrency(opening.currencyCode)
        }
        try requireUniqueName(validatedName, excluding: nil, in: context)

        let record = FinancialAccountRecord(
            name: validatedName,
            kindRawValue: kind.rawValue,
            currencyCode: currency,
            openingBalanceCanonical: opening.amount?.canonicalValue,
            openingBalanceDateISO: opening.date?.iso8601,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    static func rename(id: UUID, to newName: String, in context: ModelContext, now: Date = .now) throws {
        guard let record = try account(id: id, in: context) else {
            throw FinancialAccountError.accountNotFound
        }
        let validatedName = try FinancialAccountRules.validatedName(newName)
        try requireUniqueName(validatedName, excluding: id, in: context)
        try context.transaction {
            record.name = validatedName
            record.updatedAt = now
        }
    }

    /// Replaces the opening balance, or clears it by passing nil for both. The date moves with it.
    static func setOpeningBalance(
        id: UUID,
        amount: DecimalAmount?,
        date: CivilDate?,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard let record = try account(id: id, in: context) else {
            throw FinancialAccountError.accountNotFound
        }
        let opening = try FinancialAccountRules.validatedOpeningBalance(amount, date: date)
        if let opening = opening.amount, opening.currencyCode != record.currencyCode {
            throw FinancialAccountError.unsupportedCurrency(opening.currencyCode)
        }
        try context.transaction {
            record.openingBalanceCanonical = opening.amount?.canonicalValue
            record.openingBalanceDateISO = opening.date?.iso8601
            record.updatedAt = now
        }
    }

    static func archive(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let record = try account(id: id, in: context) else {
            throw FinancialAccountError.accountNotFound
        }
        guard !record.isArchived else { return }
        try context.transaction {
            record.isArchived = true
            record.updatedAt = now
        }
    }

    static func restore(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let record = try account(id: id, in: context) else {
            throw FinancialAccountError.accountNotFound
        }
        guard record.isArchived else { return }
        try requireUniqueName(record.name, excluding: id, in: context)
        try context.transaction {
            record.isArchived = false
            record.updatedAt = now
        }
    }

    /// An account with recorded movements is archived, never deleted, so no movement loses its
    /// account (FIN-02 section 6.2, rule 4.6).
    static func delete(id: UUID, in context: ModelContext) throws {
        guard let record = try account(id: id, in: context) else {
            throw FinancialAccountError.accountNotFound
        }
        let count = try usage(id: id, in: context)
        guard count == 0 else {
            throw FinancialAccountError.accountInUse(count: count)
        }
        try context.transaction {
            context.delete(record)
        }
    }

    private static func requireUniqueName(
        _ name: String,
        excluding id: UUID?,
        in context: ModelContext
    ) throws {
        let normalized = name.lowercased()
        let clash = try accounts(in: context).first { record in
            record.id != id && record.name.lowercased() == normalized
        }
        if clash != nil { throw FinancialAccountError.duplicateName(name) }
    }

    // MARK: Balances

    /// What the account holds, calculated from its opening balance and its recorded movements. A
    /// movement dated before the opening balance is left out: the opening balance already states the
    /// position on that date, and adding earlier movements would count them twice.
    static func balance(id: UUID, in context: ModelContext) throws -> FinancialAccountBalance {
        guard let record = try account(id: id, in: context) else {
            throw FinancialAccountError.accountNotFound
        }
        let target = id
        let rows = try context.fetch(FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.accountID == target }
        ))
        var balance = FinancialAccountBalance(
            accountID: record.id,
            currencyCode: record.currencyCode,
            openingBalance: record.openingBalance?.decimalValue,
            openingBalanceDateISO: record.openingBalanceDateISO
        )
        let openingDate = record.openingBalanceDateISO
        for row in rows {
            if let openingDate, row.dateISO < openingDate {
                balance.movementsBeforeOpeningBalance += 1
                continue
            }
            guard let amount = row.amount, let kind = row.kind else { continue }
            switch kind {
            case .income:
                balance.recordedIncome += amount.decimalValue
            case .expense:
                balance.recordedExpenses += amount.decimalValue
            case .refund:
                balance.recordedExpenses -= amount.decimalValue
            case .transfer:
                switch row.transferDirection {
                case .credit:
                    balance.receivedTransfers += amount.decimalValue
                case .debit:
                    balance.sentTransfers += amount.decimalValue
                case .none:
                    continue
                }
            }
            balance.countedTransactions += 1
        }
        return balance
    }

    static func balances(in context: ModelContext) throws -> [UUID: FinancialAccountBalance] {
        var result: [UUID: FinancialAccountBalance] = [:]
        for record in try accounts(in: context) {
            result[record.id] = try balance(id: record.id, in: context)
        }
        return result
    }
}
