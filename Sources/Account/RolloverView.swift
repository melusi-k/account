import SwiftData
import SwiftUI

/// FIN-12 (issue #87): the rollover screen, reached from the Budget screen.
///
/// It answers one question per category: what came into this period, what was planned for it, what
/// was spent, and what is left. The rule that decides whether a balance carries lives here too, and
/// it is reachable whether or not anything has carried yet, so a person can turn carrying on before
/// the first period closes.
///
/// A balance only crosses when the person confirms it at the start of the period it carries into.
/// Completing a period writes nothing, and a completed period is shown as history.
struct RolloverView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @Query(sort: [SortDescriptor(\FinancialCategoryRecord.sortOrder)])
    private var categories: [FinancialCategoryRecord]
    @Query private var storedRules: [RolloverRuleRecord]
    @Query(sort: [SortDescriptor(\RolloverEventRecord.createdAt)])
    private var events: [RolloverEventRecord]

    @State private var errorMessage: String?
    @State private var confirmedCount: Int?

    var body: some View {
        List {
            if let period = currentPeriod {
                periodSection(period)
                carriedInSection
                confirmSection
                rulesSection
                figuresSection
            } else {
                Section {
                    Text("The accounting day in Settings could not be read, so the period cannot be worked out.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Rollover")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Rollover", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Sections

    private func periodSection(_ period: AccountingPeriod) -> some View {
        Section {
            LabeledContent("Period", value: "\(period.startDate.iso8601) to \(period.endDate.iso8601)")
            if let previous = previousPeriod {
                LabeledContent("Carried from", value: "\(previous.startDate.iso8601) to \(previous.endDate.iso8601)")
                LabeledContent("Previous budget", value: previousIsCompleted ? "Completed" : "Open")
            }
        } header: {
            Text("Accounting period")
        } footer: {
            Text("A balance carries from the period immediately before this one, and only once that period's budget is completed.")
        }
    }

    private var carriedInSection: some View {
        Section {
            if carriedInEvents.isEmpty {
                LabeledContent("Carried in", value: "Nothing yet")
            } else {
                ForEach(carriedInEvents, id: \.id) { event in
                    LabeledContent(
                        categoryLabel(event.categoryID),
                        value: event.amount.map { money($0.decimalValue, event.currencyCode) } ?? "Unreadable amount"
                    )
                }
            }
        } header: {
            Text("Carried into this period")
        } footer: {
            Text("A carried balance is a record of what happened. It is not edited here and it is not rewritten when the period closes.")
        }
    }

    @ViewBuilder
    private var confirmSection: some View {
        if let plan, previousPeriod != nil {
            if !previousIsCompleted {
                Section {
                    Text("The previous period's budget is not completed, so its figures can still move and nothing carries yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Confirm")
                }
            } else if !pendingCarries.isEmpty {
                Section {
                    ForEach(pendingCarries) { carry in
                        LabeledContent(carry.categoryName, value: money(carry.amount, carry.currencyCode))
                    }
                    Button("Confirm carried balances") {
                        confirm(plan)
                    }
                    .accessibilityIdentifier("rollover-confirm")
                    if let confirmedCount {
                        Text("\(confirmedCount) balance\(confirmedCount == 1 ? "" : "s") carried into this period.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Ready to carry")
                } footer: {
                    Text("Confirming writes one record per balance for this period. Confirming again writes nothing more, and a balance is never carried twice.")
                }
            } else {
                Section {
                    Text("Nothing carries into this period.")
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Confirm")
                }
            }
            if !plan.skips.isEmpty {
                skipsSection(plan)
            }
        }
    }

    private func skipsSection(_ plan: RolloverPlan) -> some View {
        Section {
            ForEach(plan.skips) { skip in
                LabeledContent(skip.categoryName, value: reasonText(skip.reason))
            }
        } header: {
            Text("Not carried")
        } footer: {
            Text("Every line that stays behind says why, so a balance that does not cross is never a silent one.")
        }
    }

    private var rulesSection: some View {
        Section {
            if categories.isEmpty {
                Text("No categories yet. Add one under Financial categories, then come back to choose whether its balance carries.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(categories, id: \.id) { category in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: ruleBinding(for: category.id)) {
                            Text(category.isArchived ? "\(category.name) (archived)" : category.name)
                        }
                        .accessibilityIdentifier("rollover-rule-\(category.name)")
                        if unreadableRuleCategories.contains(category.id) {
                            Text("This build cannot read the saved choice for this category, so it shows as off and nothing carries until it is set again.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Carry forward")
        } footer: {
            Text("Off is the default: the closing balance stays in its own period. On carries the closing balance into the next period, whether it is a surplus or an overspend.")
        }
    }

    @ViewBuilder
    private var figuresSection: some View {
        Section {
            if figures.isEmpty {
                Text("No category has a plan, a record or a carried balance in this period yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(figures) { figure in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(figure.name)
                            .font(.headline)
                        LabeledContent("Opening balance", value: figure.opening.map { money($0, figure.currencyCode) } ?? "Nothing carried")
                        LabeledContent("New allocation", value: figure.planned.map { money($0, figure.currencyCode) } ?? "Not planned")
                        LabeledContent("Actual spending", value: money(figure.actual, figure.currencyCode))
                        LabeledContent("Closing balance", value: figure.closing.map { money($0, figure.currencyCode) } ?? "Not counted")
                    }
                    .accessibilityIdentifier("rollover-figure-\(figure.name)-\(figure.currencyCode)")
                }
            }
        } header: {
            Text("This period")
        } footer: {
            Text("Closing balance is the opening balance plus the new allocation less actual spending. It is not counted when there is neither a carried balance nor a plan.")
        }
    }

    // MARK: Values

    private var currentPeriod: AccountingPeriod? {
        guard let today = IncomeDates.civil(from: .now) else { return nil }
        return try? BudgetRules.period(containing: today, accountingDay: accountingDay)
    }

    private var previousPeriod: AccountingPeriod? {
        guard let currentPeriod else { return nil }
        return try? AccountingCalendarEngine.previousPeriod(before: currentPeriod, accountingDay: accountingDay)
    }

    private var previousIsCompleted: Bool {
        guard let previousPeriod else { return false }
        let report = try? BudgetVersusActualEngine.report(
            period: previousPeriod,
            today: IncomeDates.civil(from: .now) ?? previousPeriod.endDate,
            in: modelContext
        )
        return report?.isBudgetCompleted ?? false
    }

    private var plan: RolloverPlan? {
        guard let currentPeriod, let today = IncomeDates.civil(from: .now) else { return nil }
        return try? RolloverManagement.plan(
            into: currentPeriod,
            accountingDay: accountingDay,
            today: today,
            in: modelContext
        )
    }

    private var pendingCarries: [RolloverCarry] {
        guard let plan else { return [] }
        return (try? RolloverManagement.pendingCarries(of: plan, in: modelContext)) ?? []
    }

    private var carriedInEvents: [RolloverEventRecord] {
        guard let currentPeriod else { return [] }
        let start = currentPeriod.startDate.iso8601
        return events.filter { $0.toPeriodStartISO == start }
    }

    private var figures: [RolloverManagement.Figures] {
        guard let currentPeriod, let today = IncomeDates.civil(from: .now),
              let report = try? BudgetVersusActualEngine.report(period: currentPeriod, today: today, in: modelContext)
        else { return [] }
        var names: [UUID: String] = [:]
        for category in categories {
            names[category.id] = category.name
        }
        return RolloverManagement.figures(for: report, events: carriedInEvents, categoryNames: names)
    }

    private var unreadableRuleCategories: Set<UUID> {
        var result: Set<UUID> = []
        for record in storedRules where record.rule == nil {
            result.insert(record.categoryID)
        }
        return result
    }

    private func ruleBinding(for categoryID: UUID) -> Binding<Bool> {
        Binding(
            get: { storedRules.first { $0.categoryID == categoryID }?.rule == .carry },
            set: { isOn in
                perform {
                    try RolloverManagement.setRule(isOn ? .carry : .reset, for: categoryID, in: modelContext)
                }
            }
        )
    }

    private func categoryLabel(_ categoryID: UUID) -> String {
        categories.first { $0.id == categoryID }?.name ?? "Deleted category"
    }

    private func reasonText(_ reason: RolloverSkip.Reason) -> String {
        switch reason {
        case .resetRule: return "Set to reset"
        case .periodNotCompleted: return "Period not completed"
        case .noAllocation: return "No allocation"
        case .zeroBalance: return "Nothing left over"
        }
    }

    private func confirm(_ plan: RolloverPlan) {
        perform {
            confirmedCount = try RolloverManagement.confirm(plan, in: modelContext)
        }
    }

    private var showingError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            errorMessage = BudgetCopy.message(for: error)
        }
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }
}
