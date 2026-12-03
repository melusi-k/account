import SwiftUI

/// Minimal first-launch setup (Stage 2, owner-approved minimal scope): the essentials
/// Decision 91 requires before recording — the accounting day and the primary display
/// currency. Reminders, backup and other optional setup are Stage 3 and are not asked
/// for here. The resolution rules live in FirstLaunchSetup so they are unit-tested.
struct FirstLaunchSetupView: View {
    @AppStorage(FirstLaunchSetup.accountingDayKey) private var accountingDay = 1
    @AppStorage(FirstLaunchSetup.primaryCurrencyCodeKey) private var primaryCurrencyCode = ""

    let onFinished: () -> Void

    private var deviceRegionCurrency: String? {
        FirstLaunchSetup.deviceRegionCurrency()
    }

    private var canFinish: Bool {
        FirstLaunchSetup.canFinish(selection: primaryCurrencyCode, deviceRegion: deviceRegionCurrency)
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
                        guard let currency = FirstLaunchSetup.resolvedPrimaryCurrency(
                            selection: primaryCurrencyCode,
                            deviceRegion: deviceRegionCurrency
                        ) else { return }
                        primaryCurrencyCode = currency
                        onFinished()
                    }
                    .disabled(!canFinish)
                } footer: {
                    if !canFinish {
                        Text("Choose a currency to continue. Your device region does not provide a supported one.")
                    }
                }
            }
            .navigationTitle("Welcome")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
