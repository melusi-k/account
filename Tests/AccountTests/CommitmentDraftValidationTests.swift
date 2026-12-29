import Foundation
import Testing
@testable import Account

struct CommitmentDraftValidationTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    @Test("AC-005 missing name, category and type are each reported and values are retained")
    func missingRequiredFieldsAreReported() {
        let draft = CommitmentDraft()
        let issues = CommitmentDraftValidation.issues(in: draft)
        #expect(issues.map(\.field).contains(.name))
        #expect(issues.map(\.field).contains(.category))
        #expect(issues.map(\.field).contains(.kind))
        #expect(CommitmentDraftValidation.validated(draft) == nil)
        // The draft is a value type: nothing is cleared by validating it.
        #expect(draft == CommitmentDraft())
    }

    @Test("A separator that could be a decimal point or a thousands separator says what to type")
    func ambiguousSeparatorSaysWhatToType() throws {
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = UUID()
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")
        // A currency, or the first issue is the missing one and the separator is never reached:
        // the run on 29 December failed here with "Choose a currency for the amount." instead of
        // the guidance this test is about.
        draft.currencyCode = "ZAR"
        draft.amountText = "1234,567"

        let issues = CommitmentDraftValidation.issues(in: draft)
        #expect(issues.map(\.field) == [.amount])
        let message = try #require(issues.first?.message)
        // Not "enter it as a number": the text looks reasonable, so the line has to say what to type.
        #expect(message.contains("thousands separator"))
        #expect(message.contains("1,234,567"))
        #expect(CommitmentDraftValidation.validated(draft) == nil)
    }

    @Test("AC-005 a whitespace-only name is missing")
    func whitespaceNameIsMissing() throws {
        var draft = CommitmentDraft()
        draft.name = "   "
        draft.categoryID = UUID()
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")
        #expect(CommitmentDraftValidation.issues(in: draft).map(\.field) == [.name])
    }

    @Test("AC-007 recurring validation keeps activation and first due dates independent")
    func recurringDatesAreIndependent() throws {
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = UUID()
        draft.kind = .recurring
        draft.recurringActivationDate = try date("2027-01-01")
        draft.recurringFirstDueDate = try date("2027-01-05")
        draft.recurringFrequency = .monthly

        let validated = try #require(CommitmentDraftValidation.validated(draft))
        #expect(validated.dueDate.iso8601 == "2027-01-05")
        #expect(validated.activationDate?.iso8601 == "2027-01-01")
        #expect(validated.frequency == .monthly)
    }

    @Test("Recurring drafts require activation date, first due date and frequency")
    func recurringRequiredFields() throws {
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = UUID()
        draft.kind = .recurring
        let fields = CommitmentDraftValidation.issues(in: draft).map(\.field)
        #expect(fields.contains(.activationDate))
        #expect(fields.contains(.dueDate))
        #expect(fields.contains(.frequency))
    }

    @Test("AC-009 blank amount stays absent and explicit zero stays zero")
    func blankVersusZeroAmount() throws {
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = UUID()
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")

        let blank = try #require(CommitmentDraftValidation.validated(draft))
        #expect(blank.amount == nil)

        draft.amountText = "0"
        draft.currencyCode = "ZAR"
        let zero = try #require(CommitmentDraftValidation.validated(draft))
        #expect(zero.amount?.canonicalValue == "0")
        #expect(zero.amount?.currencyCode == "ZAR")
    }

    @Test("AC-009 precision follows the currency, never one universal rule")
    func currencySpecificPrecision() throws {
        func issuesFor(_ amount: String, _ currency: String) throws -> [CommitmentField] {
            var draft = CommitmentDraft()
            draft.name = "x"
            draft.categoryID = UUID()
            draft.kind = .onceOff
            draft.onceOffDueDate = try date("2027-01-15")
            draft.amountText = amount
            draft.currencyCode = currency
            return CommitmentDraftValidation.issues(in: draft).map(\.field)
        }

        // JPY has no minor units; KWD has three; ZAR has two.
        #expect(try issuesFor("100.5", "JPY") == [.amount])
        #expect(try issuesFor("100", "JPY").isEmpty)
        #expect(try issuesFor("12.345", "KWD").isEmpty)
        #expect(try issuesFor("12.3456", "KWD") == [.amount])
        #expect(try issuesFor("12.34", "ZAR").isEmpty)
        #expect(try issuesFor("12.345", "ZAR") == [.amount])
        // An unlisted currency is rejected rather than assigned a guessed precision.
        #expect(try issuesFor("12.34", "XXX") == [.currency])
        // An amount without a currency is invalid.
        var draft = CommitmentDraft()
        draft.name = "x"
        draft.categoryID = UUID()
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")
        draft.amountText = "12.34"
        #expect(CommitmentDraftValidation.issues(in: draft).map(\.field) == [.currency])
    }

    @Test("Optional note is absent when blank and preserved as entered otherwise")
    func noteHandling() throws {
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = UUID()
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")

        #expect(CommitmentDraftValidation.validated(draft)?.note == nil)
        draft.note = "   "
        #expect(CommitmentDraftValidation.validated(draft)?.note == nil)
        draft.note = "Pay before the 5th"
        #expect(CommitmentDraftValidation.validated(draft)?.note == "Pay before the 5th")
    }

    @Test("AC-431.1/AC-431.6 a negative amount is a field error and inserts nothing")
    func negativeAmountsAreRefused() throws {
        func issuesFor(_ amount: String, _ currency: String) throws -> [CommitmentDraftIssue] {
            var draft = CommitmentDraft()
            draft.name = "Rent"
            draft.categoryID = UUID()
            draft.kind = .onceOff
            draft.onceOffDueDate = try date("2027-01-15")
            draft.amountText = amount
            draft.currencyCode = currency
            return CommitmentDraftValidation.issues(in: draft)
        }

        // A plain negative, a negative with fraction digits, and a negative in a currency with
        // no minor units all report the amount field, and nothing else, with the same message.
        let cases = [("-50", "ZAR"), ("-1250.00", "ZAR"), ("-500", "JPY")]
        for (amount, currency) in cases {
            let issues = try issuesFor(amount, currency)
            #expect(issues.map(\.field) == [.amount])
            #expect(issues.first?.message == "Enter zero or a positive amount, for example 0 or 1250.50.")
        }

        // Nothing is inserted: a negative draft produces no validated commitment.
        var draft = CommitmentDraft()
        draft.name = "Rent"
        draft.categoryID = UUID()
        draft.kind = .onceOff
        draft.onceOffDueDate = try date("2027-01-15")
        draft.amountText = "-50"
        draft.currencyCode = "ZAR"
        #expect(CommitmentDraftValidation.validated(draft) == nil)
    }
}
