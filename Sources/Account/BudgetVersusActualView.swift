import SwiftData
import SwiftUI

/// FIN-09 (issue #84): the screen for the period's plan against its record. It presents what
/// `BudgetVersusActualEngine` reports and decides nothing: every figure, every gap and every state
/// comes from the report, so the screen cannot disagree with the tests that cover the arithmetic.
///
/// Two rules shape it. Planned and recorded stay in separate rows, never netted into one figure
/// (AC-2). And a figure the period cannot produce is stated with its reason rather than shown as
/// zero (AC-5): the gap list at the end of the screen is that statement, and nothing on the screen
/// fills a missing number in.
struct BudgetVersusActualView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var model = BudgetVersusActualScreenModel(report: nil)

    var body: some View {
        List {
            switch model.state {
            case .periodUnavailable:
                Section {
                    Text("The accounting day in Settings could not be read, so this period cannot be worked out.")
                        .foregroundStyle(.secondary)
                }
            case .readFailed(let reason):
                Section {
                    Text("The period's figures could not be read. \(reason)")
                        .foregroundStyle(.secondary)
                }
            case .nothingToShow:
                Section {
                    Text("Nothing is planned or recorded in this period yet.")
                        .foregroundStyle(.secondary)
                }
                gapsSection
            case .stated:
                if let report = model.report {
                    periodSection(report)
                    incomeSection(report)
                    commitmentsSection(report)
                    categoriesSection(report)
                    gapsSection
                }
            }
        }
        .navigationTitle("Budget versus actual")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    // MARK: Sections

    private func periodSection(_ report: BudgetVersusActual) -> some View {
        Section {
            LabeledContent("Period", value: "\(report.periodStartISO) to \(report.periodEndISO)")
            LabeledContent("Plan", value: planState(report))
            if let line = model.completenessLine {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Accounting period")
        } footer: {
            Text("What the period planned and what the register recorded, side by side. A plan is an intention and a record is a record: the two are never added together.")
        }
    }

    private func incomeSection(_ report: BudgetVersusActual) -> some View {
        Section {
            if report.plannedIncome.isEmpty {
                LabeledContent("Expected income", value: "None recorded")
            } else {
                ForEach(report.plannedIncome.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                    LabeledContent("Expected income (\(code))", value: money(value, code))
                }
            }
            if report.receivedIncome.isEmpty {
                LabeledContent("Received income", value: "Nothing recorded")
            } else {
                ForEach(report.receivedIncome.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                    LabeledContent("Received income (\(code))", value: money(value, code))
                }
            }
            ForEach(report.incomeDifference.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                LabeledContent("Received less expected (\(code))", value: money(value, code))
            }
        } header: {
            Text("Income")
        } footer: {
            Text("Expected income is what the period planned. Received income is what the register holds. The difference is stated only where an expectation exists, because a difference against no expectation is not a figure.")
        }
    }

    private func commitmentsSection(_ report: BudgetVersusActual) -> some View {
        Section {
            if let committed = report.committedObligations {
                if committed.isEmpty {
                    LabeledContent("Due this period", value: "Nothing due")
                } else {
                    ForEach(committed.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Due this period (\(code))", value: money(value, code))
                    }
                }
            } else {
                LabeledContent("Due this period", value: "Not counted")
            }
            if report.paidAgainstCommitments.isEmpty {
                LabeledContent("Paid against commitments", value: "Nothing recorded")
            } else {
                ForEach(report.paidAgainstCommitments.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                    LabeledContent("Paid against commitments (\(code))", value: money(value, code))
                }
            }
            if let outstanding = report.outstandingCommitments {
                if outstanding.isEmpty {
                    LabeledContent("Outstanding", value: "Nothing outstanding")
                } else {
                    ForEach(outstanding.sorted(by: { $0.key < $1.key }), id: \.key) { code, value in
                        LabeledContent("Outstanding (\(code))", value: money(value, code))
                    }
                }
            } else {
                LabeledContent("Outstanding", value: "Not counted")
            }
        } header: {
            Text("Commitments")
        } footer: {
            Text("A commitment that is due but unpaid is an obligation, not spending. It is counted here, and it appears in the register only once it is paid.")
        }
    }

    private func categoriesSection(_ report: BudgetVersusActual) -> some View {
        Section {
            if report.categories.isEmpty {
                Text("Nothing is planned or recorded by category in this period.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(report.categories) { row in
                    categoryRow(row)
                }
            }
        } header: {
            Text("By category")
        } footer: {
            Text("Each category keeps its plan and its record apart. Remaining is the balance carried in plus what was planned, less what the register recorded, and it is shown only where there is a plan or a balance to count against.")
        }
    }

    private func categoryRow(_ row: CategoryPlanVersusActual) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.name)
            if let opening = row.opening {
                LabeledContent("Carried in", value: money(opening, row.currencyCode))
            }
            if let planned = row.planned {
                LabeledContent("Planned", value: money(planned, row.currencyCode))
            }
            LabeledContent(
                "Recorded",
                value: row.hasRecordedMovements ? money(row.actual, row.currencyCode) : "Nothing recorded"
            )
            if let closing = row.closing {
                LabeledContent("Remaining", value: money(closing, row.currencyCode))
            }
            if let over = row.overPlan {
                Text("Over the plan by \(money(over, row.currencyCode)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(BudgetVersusActualScreenModel.stateLabel(row.state))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var gapsSection: some View {
        if model.showsGaps {
            Section {
                ForEach(model.gapReasons, id: \.self) { reason in
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("What this period cannot show")
            } footer: {
                Text("These figures are missing for the reasons above. Nothing is shown as zero in their place.")
            }
        }
    }

    // MARK: Reading

    private func reload() {
        guard let today = IncomeDates.civil(from: .now) else {
            model = BudgetVersusActualScreenModel(report: nil)
            return
        }
        let period: AccountingPeriod
        do {
            period = try BudgetRules.period(containing: today, accountingDay: accountingDay)
        } catch {
            // The accounting day is the one thing that can stop the period being worked out, so this
            // is the only place that reason is used.
            model = BudgetVersusActualScreenModel(report: nil)
            return
        }
        do {
            let report = try BudgetVersusActualEngine.report(period: period, today: today, in: modelContext)
            model = BudgetVersusActualScreenModel(report: report)
        } catch {
            model = BudgetVersusActualScreenModel(loadFailure: error.localizedDescription)
        }
    }

    private func planState(_ report: BudgetVersusActual) -> String {
        guard report.hasBudget else { return "No plan yet" }
        return report.isBudgetCompleted ? "Completed" : "Open"
    }

    private func money(_ value: Decimal, _ currencyCode: String) -> String {
        value.formatted(.currency(code: currencyCode))
    }
}

// MARK: - What the screen shows

/// The decisions the comparison screen makes, taken in one place so a test can reach them without
/// rendering anything. It holds no figures of its own: every number stays in the report the engine
/// produced, and this only decides which state the screen is in and what each state is called.
struct BudgetVersusActualScreenModel: Equatable {
    enum ScreenState: Equatable {
        /// The accounting day could not be read, so there is no period to report on.
        case periodUnavailable
        /// The period exists, but its figures could not be read. The reason travels with the state so
        /// the screen shows the real one instead of blaming the accounting day for it.
        case readFailed(String)
        /// The period holds nothing planned and nothing recorded. Stated as such, with its gaps,
        /// rather than shown as a page of zeros.
        case nothingToShow
        case stated
    }

    let state: ScreenState
    let report: BudgetVersusActual?
    let showsGaps: Bool
    let gapReasons: [String]
    let completenessLine: String?
    let hasCategories: Bool

    init(report: BudgetVersusActual?) {
        guard let report else {
            self.state = .periodUnavailable
            self.report = nil
            self.showsGaps = false
            self.gapReasons = []
            self.completenessLine = nil
            self.hasCategories = false
            return
        }

        self.report = report
        self.hasCategories = !report.categories.isEmpty
        self.showsGaps = !report.gaps.isEmpty
        self.gapReasons = report.gaps.map(\.reason)
        self.completenessLine = report.isComplete
            ? "Every figure this period should produce was produced."
            : "Some figures are incomplete. The reasons are listed at the end."

        let due = report.committedObligations ?? [String: Decimal]()
        let outstanding = report.outstandingCommitments ?? [String: Decimal]()
        let hasContent = !report.plannedIncome.isEmpty
            || !report.receivedIncome.isEmpty
            || !due.isEmpty
            || !report.paidAgainstCommitments.isEmpty
            || !outstanding.isEmpty
            || !report.categories.isEmpty
        self.state = hasContent ? .stated : .nothingToShow
    }

    /// The period's figures could not be read at all, with the reason the read gave.
    init(loadFailure reason: String) {
        self.report = nil
        self.showsGaps = false
        self.gapReasons = []
        self.completenessLine = nil
        self.hasCategories = false
        self.state = .readFailed(reason)
    }

    /// What one category's state is called on screen. Neutral and factual: a row says what the
    /// record holds, never that the person did well or badly.
    static func stateLabel(_ state: CategoryComparisonState) -> String {
        switch state {
        case .plannedAndRecorded:
            return "Planned and recorded."
        case .plannedWithoutRecord:
            return "Planned, with nothing recorded."
        case .recordedWithoutPlan:
            return "Recorded, with nothing planned."
        case .savedWithoutPlan:
            return "A saving, with nothing planned."
        case .carriedInWithoutPlan:
            return "Carried in, with nothing planned."
        }
    }
}
