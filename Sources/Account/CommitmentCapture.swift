import Foundation
import SwiftData

// #158: daily capture, the app side. `CommitmentOccurrenceCapture` derives what an occurrence has
// settled and records a payment for it. This file answers the two questions the row and the detail
// need: which occurrence is being offered, and what each of the three answers does when chosen.

/// The occurrence a commitment offers to capture, with what the control may honestly offer.
struct CommitmentCaptureOffer: Equatable, Identifiable, Sendable {
    let commitmentID: UUID
    let commitmentName: String
    /// The occurrence being answered: the oldest one that is neither skipped nor paid.
    let date: CivilDate
    /// The commitment's amount for this occurrence, nil when it carries none.
    let amount: DecimalAmount?
    /// The currency the occurrence is recorded in, nil when the commitment names none.
    let currencyCode: String?
    /// What the occurrence still needs, nil when there is no amount to compare against.
    let outstanding: Decimal?
    /// What the period's payments already settle against this occurrence.
    let settled: Decimal
    /// True when this occurrence may be skipped. The existing skip only removes a day that has not
    /// passed, so an occurrence already behind us is answered with money, never with a skip.
    let canSkip: Bool

    var id: String { "\(commitmentID.uuidString).\(date.iso8601)" }

    /// Paid records the occurrence's outstanding amount, so it needs an amount to compare against.
    var canRecordPayment: Bool { amount != nil }

    /// A part payment is an amount the person enters in the commitment's currency.
    var canRecordPartPayment: Bool { currencyCode != nil }

    /// True when nothing at all is offered, which happens for a commitment with no amount and no
    /// currency: there is nothing to record and nothing to skip.
    var hasAnyAnswer: Bool { canRecordPayment || canRecordPartPayment || canSkip }
}

/// The three answers a capture offers (#158).
enum CommitmentCaptureAnswer: Equatable, Sendable {
    case paid
    case partPaid(DecimalAmount)
    case skipped
}

/// What a capture did, or the plain reason it did nothing. A refusal is shown to the person; the
/// store is unchanged when one comes back.
enum CommitmentCaptureOutcome: Equatable, Sendable {
    case recorded(CommitmentCaptureAnswer, commitmentName: String)
    case refused(String)
}

/// Why a capture could not be prepared, before any answer was applied.
enum CommitmentCaptureError: Error, Equatable {
    case commitmentNotFound
    case noFinancialCategory
}

/// Reads the occurrences a commitment's row may capture, and applies the answer that is chosen.
/// Every write goes through the existing paths: `CommitmentManagement.skipOccurrence` for a skip,
/// and `CommitmentManagement.recordOccurrencePayment` for money, which records an ordinary register
/// expense linked to the commitment. Nothing here stores a second copy of anything.
@MainActor
enum CommitmentCapture {
    // MARK: What a row offers

    /// The occurrence each commitment's row offers, keyed by commitment id. A commitment with nothing
    /// due and unpaid is absent, so its row shows no control at all.
    ///
    /// "Due" means the oldest occurrence that is neither skipped nor paid and whose date has arrived.
    /// That is the same occurrence the ledger's money settles first, so the row can never offer to
    /// answer a later occurrence while an earlier one is still open.
    static func offers(
        commitments: [CommitmentRecord],
        accountingDay: Int,
        today: CivilDate,
        in context: ModelContext
    ) throws -> [UUID: CommitmentCaptureOffer] {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)
        let hasDueOnceOff = commitments.contains {
            CommitmentOccurrenceLedger.onceOffState(for: $0, payments: [], through: today) != nil
        }
        let lifetimePayments = hasDueOnceOff ? try CommitmentPayments.linkedPaymentsThrough(today, in: context) : [:]
        var offers: [UUID: CommitmentCaptureOffer] = [:]
        for record in commitments where !record.isEnded {
            let due: CommitmentOccurrenceState
            if record.kindRawValue == CommitmentKind.onceOff.rawValue {
                guard let single = CommitmentOccurrenceLedger.onceOffState(
                    for: record, payments: lifetimePayments[record.id] ?? [], through: today
                ), !single.isPaid else { continue }
                due = single
            } else if record.kindRawValue == CommitmentKind.recurring.rawValue {
                let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
                let states = try CommitmentOccurrenceLedger.states(
                    for: record,
                    pauses: pauses,
                    payments: payments[record.id] ?? [],
                    from: period.startDate,
                    count: 31
                )
                guard let next = states.first(where: { !$0.isSkipped && !$0.isPaid && $0.date <= today }) else { continue }
                due = next
            } else {
                continue
            }
            let offer = offer(for: record, state: due, today: today)
            if offer.hasAnyAnswer {
                offers[record.id] = offer
            }
        }
        return offers
    }

    /// The occurrences the detail lists from today on, each with what the register has settled
    /// against it, so the detail can show the same states the row acts on.
    static func states(
        for record: CommitmentRecord,
        accountingDay: Int,
        today: CivilDate,
        count: Int,
        in context: ModelContext
    ) throws -> [CommitmentOccurrenceState] {
        if record.kindRawValue == CommitmentKind.onceOff.rawValue {
            guard count > 0,
                  CommitmentOccurrenceLedger.onceOffState(for: record, payments: [], through: today) != nil else { return [] }
            let payments = try CommitmentPayments.linkedPaymentsThrough(today, in: context)[record.id] ?? []
            guard let single = CommitmentOccurrenceLedger.onceOffState(for: record, payments: payments, through: today) else { return [] }
            return [single]
        }
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)[record.id] ?? []
        let states = try CommitmentOccurrenceLedger.states(
            for: record,
            pauses: pauses,
            payments: payments,
            from: period.startDate,
            count: 31
        )
        return Array(states.filter { $0.date >= today }.prefix(count))
    }

    static func offer(
        for record: CommitmentRecord,
        state: CommitmentOccurrenceState,
        today: CivilDate
    ) -> CommitmentCaptureOffer {
        CommitmentCaptureOffer(
            commitmentID: record.id,
            commitmentName: record.name,
            date: state.date,
            amount: state.amount,
            currencyCode: state.amount?.currencyCode ?? record.currencyCode,
            outstanding: state.outstanding,
            settled: state.settled,
            canSkip: record.kindRawValue == CommitmentKind.recurring.rawValue && state.date >= today
        )
    }

    // MARK: The financial category a capture records under

    /// The financial category a capture records under: the commitment's own category, by name, so
    /// the register reads the same category the commitment is filed under. The register keeps its own
    /// category list (FIN-02 section 5.3), so a name that is not there yet is created once as an
    /// expense category rather than filed somewhere the person did not choose.
    static func financialCategoryID(for commitmentID: UUID, in context: ModelContext) throws -> UUID {
        let id = commitmentID
        guard let record = try context.fetch(FetchDescriptor<CommitmentRecord>(
            predicate: #Predicate { $0.id == id }
        )).first else {
            throw CommitmentCaptureError.commitmentNotFound
        }
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let categoryID = record.categoryID
        let commitmentCategoryName = try context.fetch(FetchDescriptor<CategoryRecord>(
            predicate: #Predicate { $0.id == categoryID }
        )).first?.name

        if let name = commitmentCategoryName {
            if let existing = try FinancialCategoryManagement.category(matchingImportedLabel: name, in: context) {
                return existing.id
            }
            let created = try FinancialCategoryManagement.create(
                kind: .expense,
                name: name,
                nature: .fixed,
                in: context
            )
            return created.id
        }

        // The commitment's own category has been deleted. Personal is the register's default for
        // spending that carries no better label; the payment is still recorded and still linked.
        guard let fallback = try FinancialCategoryManagement.category(
            matchingImportedLabel: "Personal",
            in: context
        ) else {
            throw CommitmentCaptureError.noFinancialCategory
        }
        return fallback.id
    }

    // MARK: Applying an answer

    /// Applies one answer to the offered occurrence. The store is either changed once, through the
    /// existing paths, or not at all.
    static func capture(
        _ answer: CommitmentCaptureAnswer,
        offer: CommitmentCaptureOffer,
        accountingDay: Int,
        today: CivilDate,
        in context: ModelContext
    ) -> CommitmentCaptureOutcome {
        do {
            switch answer {
            case .skipped:
                try CommitmentManagement.skipOccurrence(
                    commitmentID: offer.commitmentID,
                    on: offer.date,
                    today: today,
                    in: context
                )
            case .paid:
                let categoryID = try financialCategoryID(for: offer.commitmentID, in: context)
                try CommitmentManagement.recordOccurrencePayment(
                    commitmentID: offer.commitmentID,
                    occurrenceOn: offer.date,
                    amount: nil,
                    financialCategoryID: categoryID,
                    paidOn: today,
                    accountingDay: accountingDay,
                    in: context
                )
            case .partPaid(let amount):
                let categoryID = try financialCategoryID(for: offer.commitmentID, in: context)
                try CommitmentManagement.recordOccurrencePayment(
                    commitmentID: offer.commitmentID,
                    occurrenceOn: offer.date,
                    amount: amount,
                    financialCategoryID: categoryID,
                    paidOn: today,
                    accountingDay: accountingDay,
                    in: context
                )
            }
            try context.save()
            return .recorded(answer, commitmentName: offer.commitmentName)
        } catch let error as CommitmentOccurrenceCaptureError {
            return .refused(reason(for: error))
        } catch let error as CommitmentManagementError {
            return .refused(error.captureReason)
        } catch let error as CommitmentCaptureError {
            switch error {
            case .commitmentNotFound:
                return .refused("This commitment no longer exists.")
            case .noFinancialCategory:
                return .refused("There is no spending category to record this under.")
            }
        } catch {
            return .refused("The answer could not be recorded. Nothing changed. (\(error.localizedDescription))")
        }
    }

    /// What the person is told when the record refuses an answer. Each one says the record's fact,
    /// not a mistake.
    static func reason(for error: CommitmentOccurrenceCaptureError) -> String {
        switch error {
        case .commitmentNotFound:
            return "This commitment no longer exists."
        case .commitmentEnded:
            return "This commitment has ended, so its occurrences are not captured."
        case .occurrenceNotScheduled:
            return "That date is not one of this commitment's occurrences."
        case .occurrenceIsSkipped:
            return "That occurrence is skipped. Restore it first if it is due after all."
        case .occurrenceAlreadyPaid:
            return "That occurrence is already covered, so there is nothing left to record."
        case .amountRequired:
            return "This commitment carries no amount, so there is nothing to record as paid. Enter the amount with part paid."
        case .amountNotPositive:
            return "Enter an amount greater than zero."
        case .amountBeyondOutstanding:
            return "That is more than this occurrence still needs."
        case .currencyDoesNotMatchCommitment:
            return "The amount has to be in the commitment's currency."
        }
    }
}

extension CommitmentManagementError {
    /// The plain reason a capture did not apply. Anything not named here still says nothing changed.
    var captureReason: String {
        switch self {
        case .commitmentNotFound:
            return "This commitment no longer exists."
        case .notARecurringCommitment:
            return "Only a recurring commitment's occurrences are captured here."
        case .occurrenceAlreadyPassed:
            return "That occurrence has already passed, so it cannot be skipped. Record it as paid or part paid instead."
        case .notAScheduledOccurrence:
            return "That date is not one of this commitment's occurrences."
        case .commitmentEnded:
            return "This commitment has ended, so its occurrences are not captured."
        default:
            return "The answer no longer applies. Nothing changed."
        }
    }
}
