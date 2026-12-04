import SwiftData
import SwiftUI

/// Read-only view of what is scheduled in the next three accounting periods. It shows what
/// is scheduled, not what is predicted: dates follow each commitment's schedule and amounts
/// are only those recorded (PRD-001 section 5, PHASE-2-PLAN.md).
struct ComingUpView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1
    @AppStorage("forecastHideAmounts") private var hideAmounts = false

    @State private var periods: [ForecastPeriod] = []
    @State private var loadError: String?

    private var hasAnyItem: Bool {
        periods.contains { !$0.items.isEmpty }
    }

    var body: some View {
        List {
            Section {
                Toggle("Hide amounts", isOn: $hideAmounts)
                    .accessibilityIdentifier("coming-up-hide-amounts")
            } footer: {
                Text("Scheduled, not predicted. Dates follow each commitment's schedule, and amounts are only those you recorded.")
            }
            if !hasAnyItem && loadError == nil {
                ContentUnavailableView(
                    "Nothing scheduled",
                    systemImage: "calendar",
                    description: Text("Commitments due in the next three periods appear here.")
                )
            }
            ForEach(periods, id: \.period.startDate) { forecast in
                Section(periodLabel(forecast.period)) {
                    if forecast.items.isEmpty {
                        Text("Nothing scheduled")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(forecast.items) { item in
                        itemRow(item)
                    }
                    if !hideAmounts {
                        ForEach(forecast.totals, id: \.currencyCode) { total in
                            Text("Recorded total: \(totalText(total))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let loadError {
                Section {
                    Text("What is coming up could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Coming up")
        .onAppear(perform: reload)
    }

    private func itemRow(_ item: ForecastItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.commitmentName)
                .font(.headline)
            HStack {
                Text(dateText(item.date))
                if !hideAmounts, let amount = item.amount {
                    Text("· \(amount.canonicalValue) \(amount.currencyCode)")
                }
            }
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func dateText(_ date: CivilDate) -> String {
        date.dateForPicker().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func totalText(_ total: ForecastCurrencyTotal) -> String {
        "\(NSDecimalNumber(decimal: total.amount).stringValue) \(total.currencyCode)"
    }

    private func periodLabel(_ period: AccountingPeriod) -> String {
        MonthlyAccountEngine.periodLabel(period)
    }

    private func reload() {
        do {
            periods = try ForecastStore.forecast(
                today: CivilDate.today(),
                accountingDay: accountingDay,
                in: modelContext
            )
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
