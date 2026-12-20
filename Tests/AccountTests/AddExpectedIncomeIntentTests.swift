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
        #expect(AddExpectedIncomeIntent.canonicalAmountText(67322.66) == "67322.66")
        #expect(AddExpectedIncomeIntent.canonicalAmountText(66323) == "66323.00")
        let amount = try DecimalAmount(
            value: AddExpectedIncomeIntent.canonicalAmountText(67322.66),
            currencyCode: "ZAR"
        )
        #expect(amount.canonicalValue == "67322.66")
        #expect(amount.decimalValue == Decimal(string: "67322.66", locale: Locale(identifier: "en_US_POSIX")))
    }
}
