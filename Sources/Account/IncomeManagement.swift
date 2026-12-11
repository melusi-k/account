import Foundation
import SwiftData

/// FIN-03 (issue #78): the lifecycle of income sources, expected income events and the receipts
/// that arrive. Every operation is atomic and leaves the store consistent; the caller owns the
/// `ModelContext`. Two rules run through all of it:
/// - An expectation is never cash: an event's expected amount is stored on the event, and received
///   money exists only as a `TransactionRecord`.
/// - A completed period is history: nothing here creates, edits or deletes a record dated inside
///   a period that already has a completed account (PRD-002 rule 4.10).
@MainActor
enum IncomeManagement {
    // MARK: Reading

    static func sources(in context: ModelContext) throws -> [IncomeSourceRecord] {
        try context.fetch(FetchDescriptor<IncomeSourceRecord>())
            .sorted { lhs, rhs in
                if lhs.isEnded != rhs.isEnded { return !lhs.isEnded }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    static func source(id: UUID, in context: ModelContext) throws -> IncomeSourceRecord? {
        let sourceID = id
        let descriptor = FetchDescriptor<IncomeSourceRecord>(
            predicate: #Predicate { $0.id == sourceID }
        )
        return try context.fetch(descriptor).first
    }

    static func event(id: UUID, in context: ModelContext) throws -> ExpectedIncomeEventRecord? {
        let eventID = id
        let descriptor = FetchDescriptor<ExpectedIncomeEventRecord>(
            predicate: #Predicate { $0.id == eventID }
        )
        return try context.fetch(descriptor).first
    }

    static func receipt(id: UUID, in context: ModelContext) throws -> TransactionRecord? {
        let receiptID = id
        let descriptor = FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.id == receiptID }
        )
        return try context.fetch(descriptor).first
    }

    /// The period's expected events, in date order.
    static func events(in context: ModelContext, period: AccountingPeriod) throws -> [ExpectedIncomeEventRecord] {
        let start = period.startDate.iso8601
        let end = period.endDate.iso8601
        let descriptor = FetchDescriptor<ExpectedIncomeEventRecord>(
            predicate: #Predicate { $0.periodStartISO == start && $0.periodEndISO == end }
        )
        return try context.fetch(descriptor).sorted { $0.expectedDateISO < $1.expectedDateISO }
    }

    /// The period's income receipts, in date order.
    static func receipts(in context: ModelContext, period: AccountingPeriod) throws -> [TransactionRecord] {
        let start = period.startDate.iso8601
        let end = period.endDate.iso8601
        let income = TransactionKind.income.rawValue
        let descriptor = FetchDescriptor<TransactionRecord>(
            predicate: #Predicate {
                $0.kindRawValue == income && $0.periodStartISO == start && $0.periodEndISO == end
            }
        )
        return try context.fetch(descriptor).sorted { $0.dateISO < $1.dateISO }
    }

    /// Receipts linked to one expected event.
    static func receipts(forEventID id: UUID, in context: ModelContext) throws -> [TransactionRecord] {
        let eventID: UUID? = id
        let descriptor = FetchDescriptor<TransactionRecord>(
            predicate: #Predicate { $0.linkedExpectedEventID == eventID }
        )
        return try context.fetch(descriptor).sorted { $0.dateISO < $1.dateISO }
    }

    // MARK: Sources

    @discardableResult
    static func createSource(
        name: String,
        expectedAmount: DecimalAmount?,
        frequency: IncomeFrequency,
        nextExpectedDate: CivilDate? = nil,
        in context: ModelContext,
        now: Date = .now
    ) throws -> IncomeSourceRecord {
        let trimmed = try IncomeRules.validatedName(name)
        let amount = try IncomeRules.validateAmount(expectedAmount, frequency: frequency)
        let record = IncomeSourceRecord(
            name: trimmed,
            expectedAmountCanonical: amount?.canonicalValue,
            expectedCurrencyCode: amount?.currencyCode,
            frequencyRawValue: frequency.rawValue,
            nextExpectedDateISO: nextExpectedDate?.iso8601,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Edits the source itself. Existing events keep the amount they were created with, so a
    /// changed expectation never rewrites what was expected in a past period.
    static func updateSource(
        id: UUID,
        name: String,
        expectedAmount: DecimalAmount?,
        frequency: IncomeFrequency,
        nextExpectedDate: CivilDate?,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        let trimmed = try IncomeRules.validatedName(name)
        let amount = try IncomeRules.validateAmount(expectedAmount, frequency: frequency)
        guard let record = try source(id: id, in: context) else { throw IncomeError.sourceNotFound }
        try context.transaction {
            record.name = trimmed
            record.expectedAmountCanonical = amount?.canonicalValue
            record.expectedCurrencyCode = amount?.currencyCode
            record.frequencyRawValue = frequency.rawValue
            record.nextExpectedDateISO = nextExpectedDate?.iso8601
            record.updatedAt = now
        }
    }

    /// Pausing stops new expectations without touching the source's history: the next expected
    /// date is cleared, the source and its events stay.
    static func pauseSource(id: UUID, in context: ModelContext, now: Date = .now) throws {
        guard let record = try source(id: id, in: context) else { throw IncomeError.sourceNotFound }
        guard !record.isEnded else { throw IncomeError.sourceEnded }
        try context.transaction {
            record.nextExpectedDateISO = nil
            record.updatedAt = now
        }
    }

    static func resumeSource(id: UUID, nextExpectedDate: CivilDate, in context: ModelContext, now: Date = .now) throws {
        guard let record = try source(id: id, in: context) else { throw IncomeError.sourceNotFound }
        guard !record.isEnded else { throw IncomeError.sourceEnded }
        try context.transaction {
            record.nextExpectedDateISO = nextExpectedDate.iso8601
            record.updatedAt = now
        }
    }

    /// Ending keeps every event and receipt: it only stops the source producing more.
    static func endSource(id: UUID, on date: CivilDate, in context: ModelContext, now: Date = .now) throws {
        guard let record = try source(id: id, in: context) else { throw IncomeError.sourceNotFound }
        try context.transaction {
            record.isEnded = true
            record.endedDateISO = date.iso8601
            record.nextExpectedDateISO = nil
            record.updatedAt = now
        }
    }

    // MARK: Events

    /// Records one expected receipt. The period pair is derived from the accounting calendar at
    /// write time (PRD-002 rule 4.1). A once-off event has no source; an event from a source
    /// inherits the source's amount when none is given, and stores its own copy from then on.
    @discardableResult
    static func createEvent(
        sourceID: UUID?,
        expectedDate: CivilDate,
        amount: DecimalAmount? = nil,
        note: String? = nil,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> ExpectedIncomeEventRecord {
        var resolved = amount
        if let sourceID {
            guard let source = try source(id: sourceID, in: context) else { throw IncomeError.sourceNotFound }
            guard !source.isEnded else { throw IncomeError.sourceEnded }
            if resolved == nil {
                resolved = source.expectedAmount
            }
        }
        if let resolved, resolved.decimalValue <= 0 {
            throw IncomeError.amountNotPositive
        }
        let period = try IncomeRules.period(containing: expectedDate, accountingDay: accountingDay)
        guard try !isCompleted(period, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        let record = ExpectedIncomeEventRecord(
            sourceID: sourceID,
            expectedDateISO: expectedDate.iso8601,
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            expectedAmountCanonical: resolved?.canonicalValue,
            currencyCode: resolved?.currencyCode,
            note: note,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Edits an event in an open period. Redating re-derives the period pair (FIN-02 section 5.2).
    static func updateEvent(
        id: UUID,
        expectedDate: CivilDate,
        amount: DecimalAmount?,
        note: String?,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard let record = try event(id: id, in: context) else { throw IncomeError.eventNotFound }
        let current = try AccountingPeriod(
            startDate: try CivilDate(iso8601: record.periodStartISO),
            endDate: try CivilDate(iso8601: record.periodEndISO)
        )
        guard try !isCompleted(current, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        if let amount, amount.decimalValue <= 0 {
            throw IncomeError.amountNotPositive
        }
        let period = try IncomeRules.period(containing: expectedDate, accountingDay: accountingDay)
        guard try !isCompleted(period, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        try context.transaction {
            record.expectedDateISO = expectedDate.iso8601
            record.periodStartISO = period.startDate.iso8601
            record.periodEndISO = period.endDate.iso8601
            record.expectedAmountCanonical = amount?.canonicalValue
            record.currencyCode = amount?.currencyCode
            record.note = note
            record.updatedAt = now
        }
    }

    // MARK: Expectations from a source's own schedule

    /// An active source's schedule produces the period's expectations.
    ///
    /// Before this an expectation existed only if someone typed one in, so an active salary whose
    /// next date fell inside the period appeared under Sources and nothing appeared under Expected,
    /// while the screen's own footer promised that a missed expectation stays visible. This creates
    /// one expectation per scheduled occurrence inside the period, carrying the source's own amount
    /// and currency, and never a receipt: an expectation is not money.
    ///
    /// A paused source has no next expected date, so it produces nothing. An ended source produces
    /// nothing. A source whose next date falls outside the period produces nothing. It is
    /// idempotent, because an expectation already stored for that source and date is left alone, so
    /// calling it every time the screen appears creates nothing twice and never rewrites what a
    /// person entered by hand. A completed period is history and is left untouched.
    @discardableResult
    static func materialiseExpectations(
        for period: AccountingPeriod,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> [ExpectedIncomeEventRecord] {
        guard try !isCompleted(period, in: context) else { return [] }
        let stored = try context.fetch(FetchDescriptor<ExpectedIncomeEventRecord>())
        var created: [ExpectedIncomeEventRecord] = []
        for source in try sources(in: context) {
            guard !source.isEnded,
                  let nextISO = source.nextExpectedDateISO,
                  let next = try? CivilDate(iso8601: nextISO)
            else { continue }
            for date in IncomeSchedule.occurrences(of: next, frequency: source.frequency, in: period) {
                // A date is covered when an expectation for it already exists from this source, or
                // when someone typed one in for that date and currency for the same amount without
                // naming a source - the form defaults to "One-off", so a hand-entered expectation
                // usually has no source. Either way the schedule adds nothing, so the period's
                // expected total stays single.
                let alreadyStored = stored.contains {
                    $0.expectedDateISO == date.iso8601 && covers($0, source: source)
                } || created.contains {
                    $0.expectedDateISO == date.iso8601 && covers($0, source: source)
                }
                guard !alreadyStored else { continue }
                created.append(ExpectedIncomeEventRecord(
                    sourceID: source.id,
                    expectedDateISO: date.iso8601,
                    periodStartISO: period.startDate.iso8601,
                    periodEndISO: period.endDate.iso8601,
                    expectedAmountCanonical: source.expectedAmountCanonical,
                    currencyCode: source.expectedCurrencyCode,
                    createdAt: now,
                    updatedAt: now
                ))
            }
        }
        guard !created.isEmpty else { return [] }
        try context.transaction {
            for event in created { context.insert(event) }
        }
        return created
    }

    /// Whether a stored expectation already covers this source's date.
    ///
    /// A row that came from this source covers its own date. A row someone typed in has no source,
    /// because the form defaults to "One-off", so it is matched on the rest of what it says: the same
    /// date, the same currency and the same amount is almost certainly the same expectation and is
    /// left alone. A different amount is a different expectation - a gift on the day the salary is
    /// due, say - and both belong in the period, so the source's one is still created. Suppressing on
    /// date and currency alone would understate the period by the size of the salary.
    private static func covers(_ event: ExpectedIncomeEventRecord, source: IncomeSourceRecord) -> Bool {
        if event.sourceID == source.id { return true }
        guard event.sourceID == nil,
              event.currencyCode == source.expectedCurrencyCode
        else { return false }
        return event.expectedAmountCanonical == source.expectedAmountCanonical
    }

    /// Removes an expectation that never happened. Refused once a receipt points at it or the
    /// period is closed: the event is history then.
    static func deleteEvent(id: UUID, in context: ModelContext) throws {
        guard let record = try event(id: id, in: context) else { throw IncomeError.eventNotFound }
        let current = try AccountingPeriod(
            startDate: try CivilDate(iso8601: record.periodStartISO),
            endDate: try CivilDate(iso8601: record.periodEndISO)
        )
        guard try !isCompleted(current, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        guard try receipts(forEventID: id, in: context).isEmpty else {
            throw IncomeError.eventHasReceipts
        }
        try context.transaction {
            context.delete(record)
        }
    }

    // MARK: Receipts

    /// Records income that actually arrived, linked to the expectation it answers. The receipt's
    /// own period comes from its actual date, not the expected one (PRD-002 rule 4.2).
    @discardableResult
    static func recordReceipt(
        expectedEventID: UUID,
        amount: DecimalAmount,
        date: CivilDate,
        accountID: UUID? = nil,
        note: String? = nil,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> TransactionRecord {
        let validated = try IncomeRules.validateReceiptAmount(amount)
        guard try event(id: expectedEventID, in: context) != nil else { throw IncomeError.eventNotFound }
        let period = try IncomeRules.period(containing: date, accountingDay: accountingDay)
        guard try !isCompleted(period, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        let record = TransactionRecord(
            kindRawValue: TransactionKind.income.rawValue,
            amountCanonical: validated.canonicalValue,
            currencyCode: validated.currencyCode,
            dateISO: date.iso8601,
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            accountID: accountID,
            linkedExpectedEventID: expectedEventID,
            note: note,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    /// Records income that no expectation covers (unexpected or once-off money).
    @discardableResult
    static func recordUnlinkedReceipt(
        amount: DecimalAmount,
        date: CivilDate,
        accountID: UUID? = nil,
        note: String? = nil,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws -> TransactionRecord {
        let validated = try IncomeRules.validateReceiptAmount(amount)
        let period = try IncomeRules.period(containing: date, accountingDay: accountingDay)
        guard try !isCompleted(period, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        let record = TransactionRecord(
            kindRawValue: TransactionKind.income.rawValue,
            amountCanonical: validated.canonicalValue,
            currencyCode: validated.currencyCode,
            dateISO: date.iso8601,
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            accountID: accountID,
            note: note,
            createdAt: now,
            updatedAt: now
        )
        try context.transaction {
            context.insert(record)
        }
        return record
    }

    static func updateReceipt(
        id: UUID,
        amount: DecimalAmount,
        date: CivilDate,
        note: String?,
        accountingDay: Int,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard let record = try receipt(id: id, in: context) else { throw IncomeError.receiptNotFound }
        guard record.kindRawValue == TransactionKind.income.rawValue else {
            throw IncomeError.notAnIncomeReceipt
        }
        let current = try AccountingPeriod(
            startDate: try CivilDate(iso8601: record.periodStartISO),
            endDate: try CivilDate(iso8601: record.periodEndISO)
        )
        guard try !isCompleted(current, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        let validated = try IncomeRules.validateReceiptAmount(amount)
        let period = try IncomeRules.period(containing: date, accountingDay: accountingDay)
        guard try !isCompleted(period, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        try context.transaction {
            record.amountCanonical = validated.canonicalValue
            record.currencyCode = validated.currencyCode
            record.dateISO = date.iso8601
            record.periodStartISO = period.startDate.iso8601
            record.periodEndISO = period.endDate.iso8601
            record.note = note
            record.updatedAt = now
        }
    }

    static func deleteReceipt(id: UUID, in context: ModelContext) throws {
        guard let record = try receipt(id: id, in: context) else { throw IncomeError.receiptNotFound }
        guard record.kindRawValue == TransactionKind.income.rawValue else {
            throw IncomeError.notAnIncomeReceipt
        }
        let current = try AccountingPeriod(
            startDate: try CivilDate(iso8601: record.periodStartISO),
            endDate: try CivilDate(iso8601: record.periodEndISO)
        )
        guard try !isCompleted(current, in: context) else {
            throw IncomeError.completedPeriodRequiresAmendment
        }
        try context.transaction {
            context.delete(record)
        }
    }

    // MARK: Derived state

    /// What one event looks like now: the expectation, the receipts per currency, and the state.
    static func summary(
        forEventID id: UUID,
        today: CivilDate,
        in context: ModelContext
    ) throws -> ExpectedIncomeEventSummary {
        guard let event = try event(id: id, in: context) else { throw IncomeError.eventNotFound }
        let receipts = try receipts(forEventID: id, in: context)
        var totals: [String: Decimal] = [:]
        for receipt in receipts {
            guard let amount = receipt.amount else { continue }
            totals[amount.currencyCode, default: 0] += amount.decimalValue
        }
        let expected = event.expectedAmount
        let periodEnd = try CivilDate(iso8601: event.periodEndISO)
        let periodEnded = today > periodEnd
        let state: ExpectedIncomeEventState
        if receipts.isEmpty {
            state = periodEnded ? .missed : .expected
        } else if let expected {
            let received = totals[expected.currencyCode] ?? 0
            if received < expected.decimalValue {
                state = .partiallyReceived
            } else if received == expected.decimalValue {
                state = .received
            } else {
                state = .overReceived
            }
        } else {
            state = .received
        }
        return ExpectedIncomeEventSummary(
            eventID: event.id,
            expectedAmount: expected,
            receivedTotals: totals,
            receiptCount: receipts.count,
            state: state
        )
    }

    /// When a receipt arrived relative to its expectation; nil when it answers no expectation.
    static func timing(of receipt: TransactionRecord, in context: ModelContext) throws -> ReceiptTiming? {
        guard let eventID = receipt.linkedExpectedEventID,
              let event = try event(id: eventID, in: context),
              let expectedDate = event.expectedDate,
              let receiptDate = receipt.date else { return nil }
        return IncomeRules.timing(receiptDate: receiptDate, expectedDate: expectedDate)
    }

    /// The period's expected total per currency, excluding anything that is only an expectation
    /// from being counted as received. Absent means nothing is expected, which callers must show
    /// as unavailable rather than zero (PRD-002 rule 4.4).
    static func expectedTotals(in context: ModelContext, period: AccountingPeriod) throws -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for event in try events(in: context, period: period) {
            guard let amount = event.expectedAmount else { continue }
            totals[amount.currencyCode, default: 0] += amount.decimalValue
        }
        return totals
    }

    /// What actually arrived in the period, per currency. Transfers and refunds are not income and
    /// are never counted here (PRD-002 rule 4.7).
    static func receivedTotals(in context: ModelContext, period: AccountingPeriod) throws -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for receipt in try receipts(in: context, period: period) {
            guard let amount = receipt.amount else { continue }
            totals[amount.currencyCode, default: 0] += amount.decimalValue
        }
        return totals
    }

    // MARK: History guard

    /// True when the period already has a completed account: its records are frozen and only the
    /// amendment flow may change them (PRD-002 rule 4.10).
    static func isCompleted(_ period: AccountingPeriod, in context: ModelContext) throws -> Bool {
        let start = period.startDate.iso8601
        let end = period.endDate.iso8601
        let descriptor = FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.periodStartDateISO == start && $0.periodEndDateISO == end }
        )
        return try !context.fetch(descriptor).isEmpty
    }
}
