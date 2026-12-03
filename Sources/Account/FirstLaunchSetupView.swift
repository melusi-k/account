import SwiftUI

/// Minimal first-launch setup (Stage 2, owner-approved minimal scope): the essentials
/// Decision 91 requires before recording — the accounting day and the primary display
/// currency. Reminders, backup and other optional setup are Stage 3 and are not asked
/// for here.
struct FirstLaunchSetupView: View {
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("primaryCurrencyCode") private var primaryCurrencyCode = ""

    let onFinished: () -> Void

    private var deviceRegionCurrency: String? {
        guard let code = Locale.current.currency?.identifier,
              CurrencyPrecision.minorUnit(for: code) != nil else { return nil }
        return code
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Before you record your first commitment, set up the two essentials. Everything else can wait.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    Picker("Accounting day", selection: $accountingDay) {
                        ForEach(1...31, id: \.self) { day in
                            Text("\(day)").tag(day)
                        }
                    }
                } footer: {
                    Text("Each accounting period runs from this day to the day before it next month.")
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
                    Text("New commitments default to this currency; you can change it any time in Settings.")
                }
                Section {
                    Button("Save and start") {
                        if primaryCurrencyCode.isEmpty, let device = deviceRegionCurrency {
                            primaryCurrencyCode = device
                        }
                        onFinished()
                    }
                }
            }
            .navigationTitle("Welcome")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
