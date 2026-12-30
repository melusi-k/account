import Foundation
import Testing
@testable import Account

/// Entered amounts as a person types them (#326).
///
/// The owner could not enter the cents of a payslip: his decimal pad offers a comma, the field took
/// only a full stop, and the amount was refused. He then typed whole rand, which is why this is a
/// correctness defect and not a formatting preference.
///
/// One test per shape of entry, plus the shapes that must still be refused so the rule cannot be
/// satisfied by accepting everything.
struct AmountTextParsingTests {
    private func canonical(_ text: String, _ currencyCode: String = "ZAR") throws -> String? {
        switch CurrencyPrecision.validate(text, currencyCode: currencyCode) {
        case .success(let amount): return amount.canonicalValue
        case .failure(let error): throw error
        }
    }

    private func refused(_ text: String, _ currencyCode: String = "ZAR") -> Bool {
        if case .failure = CurrencyPrecision.validate(text, currencyCode: currencyCode) { return true }
        return false
    }

    @Test func aCommaDecimalSeparatorIsTheAmountThePersonTyped() throws {
        #expect(try canonical("67322,66") == "67322.66")
        #expect(try canonical("67322,6") == "67322.6")
        #expect(try canonical("0,99") == "0.99")
    }

    @Test func aFullStopStillWorks() throws {
        #expect(try canonical("67322.66") == "67322.66")
    }

    @Test func groupedEntryIsAcceptedInEitherConvention() throws {
        #expect(try canonical("67 322,66") == "67322.66")
        #expect(try canonical("67\u{00A0}322,66") == "67322.66")
        #expect(try canonical("1,234.56") == "1234.56")
        #expect(try canonical("1.234,56") == "1234.56")
        #expect(try canonical("1 234 567,89") == "1234567.89")
        #expect(try canonical("1,234") == "1234")
        #expect(try canonical("1.234.567") == "1234567")
    }

    @Test func aWholeAmountIsUnchanged() throws {
        #expect(try canonical("66323") == "66323")
        let amount = try CurrencyPrecision.validate("66323", currencyCode: "ZAR").get()
        #expect(amount.decimalValue == Decimal(66323))
    }

    @Test func theAmountStoredIsTheAmountShown() throws {
        let amount = try CurrencyPrecision.validate("67322,66", currencyCode: "ZAR").get()
        #expect(amount.decimalValue == Decimal(string: "67322.66", locale: Locale(identifier: "en_US_POSIX")))
        let shown = amount.decimalValue.formatted(.currency(code: "ZAR").locale(Locale(identifier: "en_ZA")))
        #expect(shown.contains("67"))
        #expect(shown.contains("322"))
        #expect(shown.contains("66"))
    }

    @Test func textThatIsNotANumberIsStillRefused() {
        #expect(refused(""))
        #expect(refused("   "))
        #expect(refused("abc"))
        #expect(refused("12,34,5"))
        #expect(refused("1,2,3"))
        #expect(refused("12."))
        #expect(refused(".5"))
        #expect(refused("R 1200"))
    }

    @Test func moreFractionDigitsThanTheCurrencyAllowsIsStillRefused() throws {
        #expect(refused("12.345"))
        #expect(refused("12,3456"))
        #expect(try canonical("12,34", "BHD") == "12.34")
    }

    @Test func anUnknownCurrencyIsStillRefused() {
        #expect(refused("100", "ZZZ"))
    }

    /// #467: a single comma that could be a thousands separator or a decimal point is refused rather than
    /// guessed at. `1234,567` reads as 1,234,567 one way and 1,234.567 the other, and the two answers
    /// differ by a factor of a thousand.
    @Test func anAmbiguousSingleSeparatorIsRefusedWithItsOwnReason() throws {
        #expect(refused("1234,567"))
        #expect(refused("12345,678"))
        // The specific refusal, not the generic one: the field uses it to say what to type.
        if case .failure(.ambiguousSeparator) = CurrencyPrecision.validate("1234,567", currencyCode: "ZAR") {
        } else {
            Issue.record("expected the ambiguous-separator refusal, not a different failure")
        }
        if case .failure(.ambiguousSeparator) = CurrencyPrecision.validate("12345,678", currencyCode: "ZAR") {
        } else {
            Issue.record("expected the ambiguous-separator refusal for a five-digit first group")
        }
        // Nothing that was readable before became ambiguous.
        #expect(try canonical("1,234") == "1234")
        #expect(try canonical("12,345") == "12345")
        #expect(try canonical("1234,56") == "1234.56")
        #expect(try canonical("1 234 567,89") == "1234567.89")
        #expect(try canonical("1,234.56") == "1234.56")
    }

    /// One rule, two paths: the importer refuses the same cell the amount field refuses, so the two cannot
    /// drift apart (#467 and #433).
    @Test func theImporterAndTheAmountFieldRefuseTheSameCell() {
        #expect(CurrencyPrecision.normalisedDecimalText("1234,567") == nil)
        #expect(CSVDecimalText.parse("1234,567", convention: .dotDecimalPoint) == nil)
        #expect(CurrencyPrecision.normalisedDecimalText("1,234") == "1234")
        #expect(CSVDecimalText.parse("1,234", convention: .dotDecimalPoint)
            == CSVDecimalText.Parsed(isNegative: false, magnitude: "1234"))
    }
}
