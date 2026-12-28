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
    /// FIN-17: the import batch this movement came from, when it came from one. Defaulted, so the store
    /// climbs to schema V11 without a custom stage and every earlier movement reads back unchanged.
    var importBatchID: UUID?
    /// FIN-17: the record number of the source row in the file the batch names. With the batch's file
    /// hash this is the movement's source identity, which is what a re-import is matched on.
    var sourceRecordNumber: Int?
    /// FIN-17: what the file said for this row, and what the person corrected on it, as canonical JSON.
    /// Derived from the row as read; the file itself is never kept.
    var sourceValuesJSON: String?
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
        importBatchID: UUID? = nil,
        sourceRecordNumber: Int? = nil,
        sourceValuesJSON: String? = nil,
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
        self.importBatchID = importBatchID
        self.sourceRecordNumber = sourceRecordNumber
        self.sourceValuesJSON = sourceValuesJSON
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
    case ambiguousAmountSeparator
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

/// The dates a source's own schedule produces inside a period.
///
/// A source carries one next expected date and a frequency. The occurrences are that date and every
/// step of the frequency after it that still falls inside the period, so a weekly source is expected
/// once for each week it is due rather than only the first. An irregular source has no schedule
/// beyond the one date it names. Nothing here reads the store: this is the schedule, not what
/// happened, which is why an expectation built from it is never money.
enum IncomeSchedule {
    static func occurrences(
        of next: CivilDate,
        frequency: IncomeFrequency?,
        in period: AccountingPeriod
    ) -> [CivilDate] {
        guard next >= period.startDate, next <= period.endDate else { return [] }
        var result: [CivilDate] = []
        var index = 0
        // A period holds a few hundred days at most, so this bound cannot cut a real schedule short.
        while result.count < 400 {
            guard let date = occurrence(anchor: next, frequency: frequency, index: index) else { break }
            if date > period.endDate { break }
            result.append(date)
            index += 1
        }
        return result
    }

    /// The `index`th occurrence after the anchor. Every step is measured from the anchor rather than
    /// from the previous occurrence, which is what keeps a monthly source on the 31st on the 31st:
    /// the 31st of January is expected on 28 February and again on 31 March, rather than drifting to
    /// the 28th for the rest of the year.
    private static func occurrence(
        anchor: CivilDate,
        frequency: IncomeFrequency?,
        index: Int
    ) -> CivilDate? {
        switch frequency {
        case .weekly?: return anchor.addingDays(index * 7)
        case .fortnightly?: return anchor.addingDays(index * 14)
        case .monthly?: return shifted(anchor, months: index)
        case .yearly?: return shifted(anchor, months: index * 12)
        case .irregular?, nil: return index == 0 ? anchor : nil
        }
    }

    /// Whole months from the anchor, keeping the day where the month is long enough and clamping it
    /// where it is not, so the 31st becomes the 28th or the 30th rather than throwing.
    private static func shifted(_ anchor: CivilDate, months: Int) -> CivilDate? {
        let monthIndex = anchor.year * 12 + (anchor.month - 1) + months
        let year = monthIndex / 12
        let month = monthIndex % 12 + 1
        let day = min(anchor.day, daysInMonth(month: month, year: year))
        return try? CivilDate(year: year, month: month, day: day)
    }

    private static func daysInMonth(month: Int, year: Int) -> Int {
        switch month {
        case 2:
            return (year.isMultiple(of: 400) || (year.isMultiple(of: 4) && !year.isMultiple(of: 100))) ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }
}
