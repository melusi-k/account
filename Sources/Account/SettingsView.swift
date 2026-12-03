import SwiftUI

/// Settings tab (Decision 101). Holds the accounting-day preference that drives the
/// monthly period boundaries, and the primary display currency (Decision 21): it
/// defaults from the device region on first launch and can be changed at any time.
/// Conversion of totals into the primary currency arrives with the Stage 4 currency
/// work; amounts are always stored in their own currency.
struct SettingsView: View {
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""

    private var deviceRegionCurrency: String? {
        guard let code = Locale.current.currency?.identifier,
              CurrencyPrecision.minorUnit(for: code) != nil else { return nil }
        return code
    }

    var body: some View {
        Form {
            Section {
                Picker("Accounting day", selection: $accountingDay) {
                    ForEach(1...31, id: \.self) { day in
                        Text("\(day)").tag(day)
                    }
                }
            } footer: {
                Text("Each accounting period runs from this day to the day before it next month. Changing it takes effect from the next period; the current period stays as it is.")
            }
            Section {
                Picker("Primary display currency", selection: $primaryCurrencyCode) {
                    if let device = deviceRegionCurrency {
                        Text("Device region (\(device))").tag("")
                    } else {
                        Text("Not set").tag("")
                    }
                    ForEach(CurrencyPrecision.supportedCodes, id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
            } footer: {
                Text("New commitments default to this currency. Totals converted into this currency arrive with the later currency stage; every amount stays stored in its own currency.")
            }
        }
        .navigationTitle("Settings")
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
}
