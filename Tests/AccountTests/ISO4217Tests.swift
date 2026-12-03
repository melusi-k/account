import Testing
@testable import Account

/// The bundled ISO 4217 table (Stage 4 product call) agrees with the picker list and
/// carries the non-two-decimal currencies.
struct ISO4217Tests {
    @Test
    func knownMinorUnitExceptions() {
        #expect(ISO4217.minorUnit(for: "JPY") == 0)
        #expect(ISO4217.minorUnit(for: "KRW") == 0)
        #expect(ISO4217.minorUnit(for: "BHD") == 3)
        #expect(ISO4217.minorUnit(for: "KWD") == 3)
        #expect(ISO4217.minorUnit(for: "ZAR") == 2)
        #expect(ISO4217.minorUnit(for: "EUR") == 2)
        #expect(ISO4217.minorUnit(for: "ZZZ") == nil)
    }

    @Test
    func everyPickerCurrencyAgreesWithTheBundledTable() {
        for (code, units) in CurrencyPrecision.minorUnits {
            #expect(ISO4217.minorUnit(for: code) == units, "minor units differ for \(code)")
        }
    }

    @Test
    func tableCoversTheActiveCurrencies() {
        #expect(ISO4217.minorUnits.count > 150)
        #expect(ISO4217.minorUnits.keys.allSatisfy { $0.count == 3 })
    }
}
