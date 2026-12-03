import Foundation

/// Bundled ISO 4217 table of active currency codes and their minor units (Stage 4
/// product call: the table ships with the app, so conversion never depends on a network
/// lookup to know how many decimals a currency has). Funds and precious-metal codes are
/// not currencies a person owes in and are left out.
///
/// `CurrencyPrecision.minorUnits` stays the curated list offered in pickers; every code in
/// it must agree with this table (asserted by a test).
enum ISO4217 {
    static let minorUnits: [String: Int] = {
        var table: [String: Int] = [:]
        let zero = "BIF CLP DJF GNF ISK JPY KMF KRW PYG RWF UGX VND VUV XAF XOF XPF"
        let three = "BHD IQD JOD KWD LYD OMR TND"
        let two = """
        AED AFN ALL AMD ANG AOA ARS AUD AWG AZN BAM BBD BDT BGN BMD BND BOB BRL BSD BTN BWP \
        BYN BZD CAD CDF CHF CNY COP CRC CUP CVE CZK DKK DOP DZD EGP ERN ETB EUR FJD FKP GBP \
        GEL GHS GIP GMD GTQ GYD HKD HNL HTG HUF IDR ILS INR IRR JMD KES KGS KHR KPW KYD KZT \
        LAK LBP LKR LRD LSL MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MYR MZN NAD NGN \
        NIO NOK NPR NZD PAB PEN PGK PHP PKR PLN QAR RON RSD RUB SAR SBD SCR SDG SEK SGD SHP \
        SLE SOS SRD SSP STN SVC SYP SZL THB TJS TMT TOP TRY TTD TWD TZS UAH USD UYU UZS VES \
        WST XCD YER ZAR ZMW ZWG
        """
        for code in zero.split(separator: " ") { table[String(code)] = 0 }
        for code in three.split(separator: " ") { table[String(code)] = 3 }
        for code in two.split(separator: " ") { table[String(code)] = 2 }
        return table
    }()

    static func minorUnit(for currencyCode: String) -> Int? {
        minorUnits[currencyCode]
    }

    static func isKnown(_ currencyCode: String) -> Bool {
        minorUnits[currencyCode] != nil
    }
}
