import Foundation
import Testing
@testable import Account

/// The parts of the voice intent that can be checked without a device: which source it picks, which
/// currency it lands in, and the text it hands to `DecimalAmount`.
///
/// The intent itself, and Siri's phrase, are proved on his phone. Nothing here claims otherwise.
struct AddExpectedIncomeIntentTests {
    private func entity(_ name: String) -> IncomeSourceEntity {
        IncomeSourceEntity(id: UUID(), name: name)
    }

    @Test func oneLiveSourceIsUsedWithoutBeingNamed() throws {
        let salary = entity("Salary")
        let resolved = try AddExpectedIncomeIntent.resolve(chosen: nil, active: [salary])
        #expect(resolved?.id == salary.id)
    }

    @Test func moreThanOneSourceHasToBeNamed() {
        let active = [entity("Salary"), entity("Freelance")]
        #expect(throws: AddExpectedIncomeError.self) {
            _ = try AddExpectedIncomeIntent.resolve(chosen: nil, active: active)
        }
    }

    @Test func aPeriodWithNoSourceRecordsTheExpectationWithoutOne() throws {
        let resolved = try AddExpectedIncomeIntent.resolve(chosen: nil, active: [])
        #expect(resolved?.id == nil)
    }

    @Test func aSourceThatIsNoLongerActiveIsRefused() {
        let gone = entity("Old job")
        #expect(throws: AddExpectedIncomeError.self) {
            _ = try AddExpectedIncomeIntent.resolve(chosen: gone, active: [entity("Salary")])
        }
    }

    @Test func theCurrencyFollowsTheAppsOwnFallback() {
        #expect(AddExpectedIncomeIntent.currencyCode(primary: "USD", firstSourceCurrency: "ZAR") == "USD")
        #expect(AddExpectedIncomeIntent.currencyCode(primary: "", firstSourceCurrency: "ZAR") == "ZAR")
        #expect(AddExpectedIncomeIntent.currencyCode(primary: "", firstSourceCurrency: nil) == "ZAR")
        #expect(AddExpectedIncomeIntent.currencyCode(primary: "", firstSourceCurrency: "") == "ZAR")
    }

    @Test func theSpokenAmountBecomesTheTextDecimalAmountTakes() throws {
        let posix = Locale(identifier: "en_US_POSIX")
        #expect(
            AddExpectedIncomeIntent.amountValue(from: "67322.66", currencyCode: "ZAR")
                == Decimal(string: "67322.66", locale: posix)
        )
        #expect(AddExpectedIncomeIntent.amountValue(from: "66323", currencyCode: "ZAR") == Decimal(66323))
        let value = try #require(AddExpectedIncomeIntent.amountValue(from: "67322.66", currencyCode: "ZAR"))
        let amount = try DecimalAmount(
            value: AddExpectedIncomeIntent.canonicalAmountText(value),
            currencyCode: "ZAR"
        )
        #expect(amount.canonicalValue == "67322.66")
        #expect(amount.decimalValue == Decimal(string: "67322.66", locale: posix))
    }

    @Test func aCommaOrAGroupingSpaceIsReadTheWayTheAmountFieldReadsIt() throws {
        // The text comes from Shortcuts or from Siri's transcription, so it can arrive the way a
        // person writes an amount: a comma separator, a grouping space, an English grouping comma.
        for text in ["67322,66", "67 322,66", "67,322.66"] {
            let value = try #require(AddExpectedIncomeIntent.amountValue(from: text, currencyCode: "ZAR"))
            #expect(AddExpectedIncomeIntent.canonicalAmountText(value) == "67322.66")
        }
    }

    @Test func theSpokenAmountRoundsToTheCurrencysOwnMinorUnits() throws {
        // Two digits for rand: half a cent cannot be recorded, so the amount is rounded once, here.
        let rand = try #require(AddExpectedIncomeIntent.amountValue(from: "66323.456", currencyCode: "ZAR"))
        #expect(AddExpectedIncomeIntent.canonicalAmountText(rand) == "66323.46")
        // A currency with no minor units keeps none.
        let yen = try #require(AddExpectedIncomeIntent.amountValue(from: "66323.6", currencyCode: "JPY"))
        #expect(AddExpectedIncomeIntent.canonicalAmountText(yen) == "66324")
        // Three digits where the currency has them.
        let dinar = try #require(AddExpectedIncomeIntent.amountValue(from: "1.23456", currencyCode: "KWD"))
        #expect(AddExpectedIncomeIntent.canonicalAmountText(dinar) == "1.235")
        // A code the app does not list falls back to two, which is what `DecimalAmount` assumes too.
        let unlisted = try #require(AddExpectedIncomeIntent.amountValue(from: "1.239", currencyCode: "ZZZ"))
        #expect(AddExpectedIncomeIntent.canonicalAmountText(unlisted) == "1.24")
    }

    @Test func textThatIsNotANumberIsRefused() {
        #expect(AddExpectedIncomeIntent.amountValue(from: "abc", currencyCode: "ZAR") == nil)
        #expect(AddExpectedIncomeIntent.amountValue(from: "", currencyCode: "ZAR") == nil)
        #expect(AddExpectedIncomeIntent.amountValue(from: "   ", currencyCode: "ZAR") == nil)
        #expect(AddExpectedIncomeIntent.amountValue(from: "1.2.3", currencyCode: "ZAR") == nil)
        #expect(AddExpectedIncomeIntent.amountValue(from: "12,34,567", currencyCode: "ZAR") == nil)
    }

    @Test func aNegativeAmountIsReadAndRefusedOnItsValueNotItsText() throws {
        // The text parses; what refuses it is the sign, which is checked after the currency is known
        // and before anything is written.
        let value = try #require(AddExpectedIncomeIntent.amountValue(from: "-5", currencyCode: "ZAR"))
        #expect(value == Decimal(-5))
        #expect(value <= 0)
        // A zero is read the same way, and refused for the same reason.
        let zero = try #require(AddExpectedIncomeIntent.amountValue(from: "0", currencyCode: "ZAR"))
        #expect(zero == 0)
    }
}
