import Foundation
import SwiftData

// FIN-03 (issue #78): where income is expected from, the receipts that are expected, and the
// record of what actually arrived. FIN-02 sections 5.1, 5.2 and 5.7 define the records; PRD-002
// rules 4.1 (period alignment) and 4.2 (income timing) define the behaviour. The one rule that
// governs this file: an expectation is never cash.

// MARK: - Records

/// A named place income is expected from (FIN-02 section 5.1). A non-irregular source carries an
/// expected amount; an irregular source may carry none, because what arrives varies. Pausing is
/// expressed as "no next expected date" (section 5.1 has no pause field): the source stays alive
/// with its history and simply stops producing expectations. Ending never deletes events or
/// receipts.
@Model
final class IncomeSourceRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var expectedAmountCanonical: String?
    var expectedCurrencyCode: String?
    var frequencyRawValue: String
    var nextExpectedDateISO: String?
    var isEnded: Bool
    var endedDateISO: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        expectedAmountCanonical: String? = nil,
        expectedCurrencyCode: String? = nil,
        frequencyRawValue: String,
        nextExpectedDateISO: String? = nil,
        isEnded: Bool = false,
        endedDateISO: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.expectedAmountCanonical = expectedAmountCanonical
        self.expectedCurrencyCode = expectedCurrencyCode
        self.frequencyRawValue = frequencyRawValue
        self.nextExpectedDateISO = nextExpectedDateISO
        self.isEnded = isEnded
        self.endedDateISO = endedDateISO
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var frequency: IncomeFrequency? { IncomeFrequency(rawValue: frequencyRawValue) }

    var expectedAmount: DecimalAmount? {
        guard let expectedAmountCanonical, let expectedCurrencyCode else { return nil }
        return try? DecimalAmount(value: expectedAmountCanonical, currencyCode: expectedCurrencyCode)
    }

    /// A source with no next expected date is paused: alive, with history, producing nothing new.
    var isPaused: Bool { !isEnded && nextExpectedDateISO == nil }
}

/// One expected receipt (FIN-02 section 5.2). The period pair is denormalised at write time from
/// the accounting calendar and re-derived only when the event is redated. Its state is derived,
/// never stored, so it cannot drift from the receipts.
@Model
final class ExpectedIncomeEventRecord {
    @Attribute(.unique) var id: UUID
    var sourceID: UUID?
    var expectedDateISO: String
    var periodStartISO: String
    var periodEndISO: String
    var expectedAmountCanonical: String?
    var currencyCode: String?
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        sourceID: UUID? = nil,
        expectedDateISO: String,
        periodStartISO: String,
        periodEndISO: String,
        expectedAmountCanonical: String? = nil,
        currencyCode: String? = nil,
        note: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.sourceID = sourceID
        self.expectedDateISO = expectedDateISO
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.expectedAmountCanonical = expectedAmountCanonical
        self.currencyCode = currencyCode
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var expectedDate: CivilDate? { try? CivilDate(iso8601: expectedDateISO) }

    var expectedAmount: DecimalAmount? {
        guard let expectedAmountCanonical, let currencyCode else { return nil }
        return try? DecimalAmount(value: expectedAmountCanonical, currencyCode: currencyCode)
    }
}

/// One actual financial movement (FIN-02 section 5.7). FIN-03 writes and reads the `income` kind
/// only, as the receipt of an expected event; FIN-07 owns the full register (expense, refund,
/// transfer, edits across periods). `accountID` is optional: a receipt can be recorded before the
/// user sets any accounts up (FIN-19).
@Model
final class TransactionRecord {
    @Attribute(.unique) var id: UUID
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
    var conversionEvidenceJSON: String?
    /// FIN-07: what the movement was, in the user's own words. A defaulted field, so the store
    /// migrates to schema V5 without a custom stage and an income receipt written by FIN-03 reads
    /// back unchanged.
    var descriptionText: String = ""
    /// FIN-19: which end of a transfer this record is, `debit` or `credit`. Nil for every other
    /// kind. A transfer pair is symmetric in shape, so this is what makes an account's balance a
    /// signed sum (FIN-02 sections 5.7 and 7). Defaulted, so it rides the V6 stage.
    var transferDirectionRawValue: String?
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        kindRawValue: String,
        amountCanonical: String,
        currencyCode: String,
        dateISO: String,
        periodStartISO: String,
        periodEndISO: String,
        accountID: UUID? = nil,
        categoryID: UUID? = nil,
        linkedExpectedEventID: UUID? = nil,
        linkedCommitmentID: UUID? = nil,
        linkedSavingsGoalID: UUID? = nil,
        linkedTransactionID: UUID? = nil,
        conversionEvidenceJSON: String? = nil,
        transferDirectionRawValue: String? = nil,
        descriptionText: String = "",
        note: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.kindRawValue = kindRawValue
        self.amountCanonical = amountCanonical
        self.currencyCode = currencyCode
        self.dateISO = dateISO
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.accountID = accountID
        self.categoryID = categoryID
        self.linkedExpectedEventID = linkedExpectedEventID
        self.linkedCommitmentID = linkedCommitmentID
        self.linkedSavingsGoalID = linkedSavingsGoalID
        self.linkedTransactionID = linkedTransactionID
        self.conversionEvidenceJSON = conversionEvidenceJSON
        self.transferDirectionRawValue = transferDirectionRawValue
        self.descriptionText = descriptionText
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var kind: TransactionKind? { TransactionKind(rawValue: kindRawValue) }

    var amount: DecimalAmount? { try? DecimalAmount(value: amountCanonical, currencyCode: currencyCode) }

    var date: CivilDate? { try? CivilDate(iso8601: dateISO) }

    /// Which end of a transfer this record is, when it is one.
    var transferDirection: TransferDirection? {
        guard let raw = transferDirectionRawValue else { return nil }
        return TransferDirection(rawValue: raw)
    }

    /// The period the movement belongs to, as stored on the record (PRD-002 rule 4.1).
    var period: AccountingPeriod? {
        guard let start = try? CivilDate(iso8601: periodStartISO),
              let end = try? CivilDate(iso8601: periodEndISO) else { return nil }
        return try? AccountingPeriod(startDate: start, endDate: end)
    }
}

// MARK: - Kinds and frequencies

enum TransactionKind: String, CaseIterable, Sendable {
    case income
    case expense
    case refund
    case transfer
}

enum IncomeFrequency: String, CaseIterable, Sendable {
    case weekly
    case fortnightly
    case monthly
    case yearly
    case irregular

    /// Every frequency except `irregular` implies a known amount (FIN-02 section 5.1).
    var requiresExpectedAmount: Bool { self != .irregular }
}

// MARK: - Derived state

/// How an expected event stands, computed from its receipts and the period's end. Never stored:
/// storing it would drift (FIN-02 section 5.2).
enum ExpectedIncomeEventState: String, Equatable, Sendable {
    /// Nothing has arrived and the period has not ended.
    case expected
    /// Something arrived, less than expected.
    case partiallyReceived
    /// Exactly the expected amount arrived.
    case received
    /// More than the expected amount arrived.
    case overReceived
    /// Nothing arrived and the period has ended.
    case missed
}

/// When a receipt arrived relative to the expectation (PRD-002 rule 4.2: early, on time or late
/// are each stated factually).
enum ReceiptTiming: String, Equatable, Sendable {
    case early
    case onTime
    case late
}

/// What one event looks like now: the expectation, what arrived per currency, and the state.
struct ExpectedIncomeEventSummary: Equatable {
    var eventID: UUID
    var expectedAmount: DecimalAmount?
    var receivedTotals: [String: Decimal]
    var receiptCount: Int
    var state: ExpectedIncomeEventState

    /// Received in the event's own currency. A receipt in another currency is counted in
    /// `receivedTotals` and left out of the state comparison rather than converted with a rate
    /// this capability does not own.
    func received(in currencyCode: String) -> Decimal? {
        receivedTotals[currencyCode]
    }
}

// MARK: - Errors

enum IncomeError: Error, Equatable {
    case nameRequired
    case expectedAmountRequired
    case amountNotPositive
    case invalidAmountText
    case sourceNotFound
    case eventNotFound
    case receiptNotFound
    case sourceEnded
    case completedPeriodRequiresAmendment
    case notAnIncomeReceipt
    case eventHasReceipts
    case unsavedChangesMustBeSaved
}

// MARK: - Rules

enum IncomeRules {
    /// Trims and rejects an empty source name.
    static func validatedName(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IncomeError.nameRequired }
        return trimmed
    }

    /// A source that repeats needs a known amount; an irregular one may leave it out.
    static func validateAmount(
        _ amount: DecimalAmount?,
        frequency: IncomeFrequency
    ) throws -> DecimalAmount? {
        if let amount, amount.decimalValue <= 0 {
            throw IncomeError.amountNotPositive
        }
        if frequency.requiresExpectedAmount, amount == nil {
            throw IncomeError.expectedAmountRequired
        }
        return amount
    }

    /// Receipts are positive amounts; direction comes from the kind (FIN-02 section 5.7).
    static func validateReceiptAmount(_ amount: DecimalAmount) throws -> DecimalAmount {
        guard amount.decimalValue > 0 else { throw IncomeError.amountNotPositive }
        return amount
    }

    /// PRD-002 rule 4.1: every dated record belongs to the period the accounting calendar gives it.
    static func period(containing date: CivilDate, accountingDay: Int) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date, accountingDay: accountingDay)
    }

    /// Early, on time or late against the expected date.
    static func timing(receiptDate: CivilDate, expectedDate: CivilDate) -> ReceiptTiming {
        if receiptDate < expectedDate { return .early }
        if receiptDate > expectedDate { return .late }
        return .onTime
    }
}
