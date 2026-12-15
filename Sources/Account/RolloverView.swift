import SwiftData
import SwiftUI

/// FIN-12 (issue #87): the rollover screen, reached from the Budget screen.
///
/// It answers one question per category: what came into this period, what was planned for it, what
/// was spent, and what is left. The rule that decides whether a balance carries lives here too, and
/// it is reachable whether or not anything has carried yet, so a person can turn carrying on before
/// the first period closes.
///
/// A balance crosses only when the person confirms it, and confirming is a step of its own that lists
/// what will carry before anything is written. While the period it landed in is open, a carried
/// balance can be removed and the period recomputed; once that period is completed it is history and
/// stays. If the period it came from moves afterwards, the screen says so and offers to carry the new
/// figure rather than showing a number that no longer matches where it came from.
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
    @State private var showingConfirm = false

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
        .confirmationDialog(
            "Carry these balances into this period?",
            isPresented: $showingConfirm,
            titleVisibility: .visible
        ) {
            Button("Carry \(pendingCarries.count) balance\(pendingCarries.count == 1 ? "" : "s")") {
                confirmPending()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(carrySummary)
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
            if carriedInChecks.isEmpty {
                LabeledContent("Carried in", value: "Nothing yet")
            } else {
                ForEach(carriedInChecks) { check in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(check.name)
                            Spacer()
                            Text(money(check.carried, check.currencyCode))
                        }
                        if !check.matchesSource {
                            Text(mismatchText(check))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if targetPeriodIsOpen {
                            HStack(spacing: 18) {
                                if !check.matchesSource {
                                    Button("Carry the new figure") {
                                        reCarry(check)
                                    }
                                    .accessibilityIdentifier("rollover-recarry-\(check.name)")
                                }
                                Button("Remove") {
                                    remove(check)
                                }
                                .accessibilityIdentifier("rollover-remove-\(check.name)")
                            }
                            .font(.caption)
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        } header: {
            Text("Carried into this period")
        } footer: {
            Text("A carried balance can be removed while this period is open, and the period's figures are recomputed without it. Once this period is completed it is history and stays.")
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
            } else if !previousSpendingGaps.isEmpty {
                Section {
                    ForEach(previousSpendingGaps, id: \.self) { reason in
                        Text(reason)
                    }
                    Text("Nothing carries while that total is incomplete: a closing balance worked out from it is short, and a carried balance is signed and follows the period into every later one.")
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
                    Button("Review and confirm") {
                        showingConfirm = true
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
                    Text("Confirming is a separate step that lists these balances before anything is written. Confirming again writes nothing more, and a balance is never carried twice.")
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
            if categoryRows.isEmpty {
                Text("No category has a plan, a record or a carried balance in this period yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(categoryRows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name)
                            .font(.headline)
                        LabeledContent("Opening balance", value: row.opening.map { money($0, row.currencyCode) } ?? "Nothing carried")
                        LabeledContent("New allocation", value: row.planned.map { money($0, row.currencyCode) } ?? "Not planned")
                        LabeledContent("Actual spending", value: money(row.actual, row.currencyCode))
                        LabeledContent("Closing balance", value: row.closing.map { money($0, row.currencyCode) } ?? "Not counted")
                    }
                    .accessibilityIdentifier("rollover-figure-\(row.name)-\(row.currencyCode)")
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

    /// The previous period's spending gaps, in the words the monthly review uses. A carry worked out
    /// from a total that leaves a row out is a figure nothing supports, so the screen states it and
    /// offers no confirmation.
    private var previousSpendingGaps: [String] {
        (previousReport?.gaps ?? [])
            .filter { $0.subject == .unreadableSpending }
            .map(\.reason)
    }

    private var previousReport: BudgetVersusActual? {
        guard let previousPeriod, let today = IncomeDates.civil(from: .now) else { return nil }
        return try? BudgetVersusActualEngine.report(period: previousPeriod, today: today, in: modelContext)
    }

    private var previousIsCompleted: Bool {
        previousReport?.isBudgetCompleted ?? false
    }

    /// Whether the period on screen can still change. A period this screen cannot read is treated as
    /// closed, so a balance is never removed from one that might already be history.
    private var targetPeriodIsOpen: Bool {
        guard let period = currentPeriod else { return false }
        let closed = (try? RolloverManagement.isClosed(period, in: modelContext)) ?? true
        return !closed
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

    private var carrySummary: String {
        pendingCarries
            .map { "\($0.categoryName) \(money($0.amount, $0.currencyCode))" }
            .joined(separator: "\n")
    }

    private var carriedInEvents: [RolloverEventRecord] {
        guard let currentPeriod else { return [] }
        let start = currentPeriod.startDate.iso8601
        return events.filter { $0.toPeriodStartISO == start }
    }

    private var carriedInChecks: [RolloverManagement.CarriedIn] {
        guard let previousReport else { return [] }
        var names: [UUID: String] = [:]
        for category in categories {
            names[category.id] = category.name
        }
        return RolloverManagement.carriedIn(
            events: carriedInEvents,
            sourceReport: previousReport,
            categoryNames: names
        )
    }

    /// The period's own rows. The opening and closing balances come from the report, the same figures
    /// the budget and the review read, rather than being worked out again here.
    private var categoryRows: [CategoryPlanVersusActual] {
        guard let currentPeriod, let today = IncomeDates.civil(from: .now),
              let report = try? BudgetVersusActualEngine.report(period: currentPeriod, today: today, in: modelContext)
        else { return [] }
        return report.categories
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

    private func mismatchText(_ check: RolloverManagement.CarriedIn) -> String {
        let now = check.sourceClosing.map { money($0, check.currencyCode) } ?? "no balance"
        return "The period this came from now closes at \(now), so this carried figure no longer matches it."
    }

    private func reasonText(_ reason: RolloverSkip.Reason) -> String {
        switch reason {
        case .resetRule: return "Set to reset"
        case .periodNotCompleted: return "Period not completed"
        case .noAllocation: return "No plan and nothing carried in"
        case .zeroBalance: return "Nothing left over"
        }
    }

    private func confirmPending() {
        guard let plan else { return }
        perform {
            confirmedCount = try RolloverManagement.confirm(plan, in: modelContext)
        }
    }

    private func remove(_ check: RolloverManagement.CarriedIn) {
        perform {
            guard let period = currentPeriod else { return }
            try RolloverManagement.remove(eventID: check.eventID, from: period, in: modelContext)
            confirmedCount = nil
        }
    }

    /// Removes the carried figure and confirms it again from the source period as it stands now. The
    /// stored event is never rewritten in place: what was carried is removed, and what carries next is
    /// written from the current figure.
    private func reCarry(_ check: RolloverManagement.CarriedIn) {
        perform {
            guard let period = currentPeriod else { return }
            try RolloverManagement.remove(eventID: check.eventID, from: period, in: modelContext)
            if let plan {
                confirmedCount = try RolloverManagement.confirm(plan, in: modelContext)
            }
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
            errorMessage = message(for: error)
        }
    }

    private func message(for error: Error) -> String {
        if let rollover = error as? RolloverManagementError {
            switch rollover {
            case .eventNotFound:
                return "That carried balance is no longer there, so the list has been reloaded."
            case .targetPeriodIsCompleted:
                return "This period is completed, so its carried balances are history and cannot be removed."
            case .spendingIsIncomplete:
                return "The period this would carry from has a spending total that leaves a row out, so its closing balance is short. Fix that row first, then confirm."
            }
        }
        return BudgetCopy.message(for: error)
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }
}
