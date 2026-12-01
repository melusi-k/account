import SwiftUI

/// Settings tab (Decision 101). Holds the accounting-day preference that drives the
/// monthly period boundaries.
struct SettingsView: View {
    @AppStorage("accountingDay") private var accountingDay = 1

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
        }
        .navigationTitle("Settings")
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
}
