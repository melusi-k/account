import SwiftData
import SwiftUI

/// FIN-18 (issue #93): the period's plan and its record on one page.
///
/// The screen decides nothing. Every figure, every state and every reason comes from
/// `PlanOverviewStore`, so the screen cannot disagree with the tests that cover the arithmetic.
///
/// Three rules shape it. Planned and recorded stay on separate rows and are never netted into one
/// figure (AC-2). Every total is shown once per currency and nothing is converted. And a figure the
/// period cannot produce is stated with its reason rather than shown as zero (AC-4), which is also
/// why an empty period says it is empty instead of displaying a row of noughts.
struct PlanOverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var page: PlanOverview?
    @State private var loadFailure: String?
    @State private var periodUnavailable = false

    var body: some View {
        List {
            if periodUnavailable {
                Section {
                    Text("The accounting day in Settings could not be read, so this period cannot be worked out.")
                        .foregroundStyle(.secondary)
                }
            } else if let loadFailure {
                Section {
                    Text("The period's figures could not be read. \(loadFailure)")
                        .foregroundStyle(.secondary)
                }
            } else if let page {
                periodSection(page)
                if page.isEmpty {
                    emptySection
                } else {
                    planSection(page)
                    recordSection(page)
                    categoriesSection(page)
                    upcomingSection(page)
                }
                if !page.isEmpty {
                    // An empty period says why it is empty in one sentence. Listing every missing
                    // figure under it would say the same thing a second time.
                    gapsSection(page)
                }
                entryPointsSection
            }
        }
        .navigationTitle("Plan")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    // MARK: Sections

    private func periodSection(_ page: PlanOverview) -> some View {
        Section {
            LabeledContent("Period", value: page.periodLabel)
            LabeledContent("State", value: stateLabel(page.state))
        } footer: {
            Text("What this period planned and what the register recorded, side by side. A plan is an intention and a record is a record: the two are never added together.")
        }
    }

    private var emptySection: some View {
        Section {
            Text("Nothing is planned or recorded in this period yet.")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("plan.empty")
        } footer: {
            Text("Open a plan for the period to set allocations, or record a transaction, and this page fills in.")
        }
    }

    private func planSection(_ page: PlanOverview) -> some View {
        Section {
            figureRows("Expected income", page.expectedIncome, identifier: "plan.expectedIncome")
            figureRows("Commitments due", page.committedObligations, identifier: "plan.commitmentsDue")
            figureRows("Allocated", page.allocated, identifier: "plan.allocated")
            figureRows("Unallocated income", page.unallocated, identifier: "plan.unallocated")
            figureRows("Still to allocate", page.available, identifier: "plan.available")
        } header: {
            Text("Planned")
        } footer: {
            Text("These are the figures the period intends. Nothing the register recorded appears in this section, and nothing here is counted as spending.")
        }
    }

    private func recordSection(_ page: PlanOverview) -> some View {
        Section {
            figureRows("Received income", page.receivedIncome, identifier: "plan.receivedIncome")
            figureRows("Spending recorded", page.actualSpending, identifier: "plan.actualSpending")
        } header: {
            Text("Recorded")
        } footer: {
            Text("These are the figures the register holds. A total that leaves something out says so above rather than presenting itself as complete.")
        }
    }

    private func categoriesSection(_ page: PlanOverview) -> some View {
        Section {
            if page.categories.isEmpty {
                Text("Nothing is planned or recorded by category in this period.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(page.categories) { row in
                    categoryRow(row)
                }
            }
        } header: {
            Text("By category")
        } footer: {
            Text("Each category keeps its plan and its record apart. Remaining is what was carried in plus what was planned, less what the register recorded, and it is shown only where there is a plan or a balance to count against.")
        }
    }

    private func categoryRow(_ row: CategoryPlanVersusActual) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.name)
            if let planned = row.planned {
                Text("Planned \(money(planned, row.currencyCode))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if row.hasRecordedMovements {
                Text("Recorded \(money(row.actual, row.currencyCode))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let closing = row.closing {
                Text("Remaining \(money(closing, row.currencyCode))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(BudgetVersusActualScreenModel.stateLabel(row.state))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func upcomingSection(_ page: PlanOverview) -> some View {
        Section {
            if page.upcoming.isEmpty {
                Text("Nothing is scheduled from today in this period.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(page.upcoming) { item in
                    Text("\(dateText(item.date)): \(item.commitmentName)")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Next due, \(item.commitmentName), \(dateText(item.date))")
                }
            }
        } header: {
            Text("Coming up")
        } footer: {
            Text("These are the next scheduled commitments, from the same schedule the commitments list reads. They are dates and names: a scheduled amount is not money the register holds.")
        }
    }

    private func gapsSection(_ page: PlanOverview) -> some View {
        Section {
            if page.gaps.isEmpty {
                Text("Every figure this period should produce has been produced.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(page.gaps) { gap in
                    Text(gap.reason)
                        .font(.footnote)
                }
            }
        } header: {
            Text("What this period cannot show")
        } footer: {
            Text("These figures are missing for the reasons above. Nothing is shown as zero in their place.")
        }
    }

    private var entryPointsSection: some View {
        Section {
            NavigationLink("Budget") {
                BudgetView()
            }
            NavigationLink("Activity") {
                TransactionsView()
            }
            NavigationLink("Monthly account") {
                MonthlyReviewView()
            }
        } header: {
            Text("Where the figures come from")
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func figureRows(_ title: String, _ figure: PlanFigure, identifier: String) -> some View {
        if let amounts = figure.amountsByCurrency {
            if amounts.isEmpty {
                LabeledContent(title, value: "Nothing recorded")
                    .accessibilityIdentifier("\(identifier).none")
            } else {
                ForEach(amounts.keys.sorted(), id: \.self) { code in
                    LabeledContent(title, value: money(amounts[code] ?? 0, code))
                        .accessibilityIdentifier("\(identifier).\(code)")
                }
            }
        } else {
            LabeledContent(title, value: "Not counted")
                .accessibilityIdentifier("\(identifier).unavailable")
        }
        if let reason = figure.unavailableReason {
            Text(reason)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Reading

    private func reload() {
        page = nil
        loadFailure = nil
        periodUnavailable = false
        do {
            page = try PlanOverviewStore.overview(
                today: CivilDate.today(),
                accountingDay: accountingDay,
                in: modelContext
            )
        } catch BudgetError.invalidAccountingDay {
            periodUnavailable = true
        } catch {
            loadFailure = error.localizedDescription
        }
    }

    private func stateLabel(_ state: PlanOverview.PeriodState) -> String {
        switch state {
        case .empty: return "Nothing in it yet"
        case .inProgress: return "In progress"
        case .completed: return "Account completed"
        }
    }

    private func dateText(_ date: CivilDate) -> String {
        date.dateForPicker().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }
}
