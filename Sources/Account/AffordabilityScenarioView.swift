import SwiftData
import SwiftUI

// #88 (FIN-13): the screen. A proposed commitment, what it would do to the period, and nothing saved.
//
// Three things this screen must never do, each of which is a test:
// - It never says whether the person can afford something. It states figures and what is unknown.
// - It never saves anything by itself. Recording is a separate button, and it opens the ordinary
//   commitment form with these values filled in, where the person confirms them.
// - It never shows a figure it cannot know as zero.

struct AffordabilityScenarioView: View {
    /// The currency the period is planned in.
    let currencyCode: String

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var name = ""
    @State private var amountText = ""
    @State private var frequency: RecurrenceFrequency = .monthly
    @State private var firstDue = Date()
    @State private var comparison: AffordabilityComparison?
    @State private var refusal: String?
    @State private var showingRecordForm = false
    @State private var draftToRecord: CommitmentDraft?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What is it for?", text: $name)
                        .accessibilityIdentifier("ScenarioName")
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("ScenarioAmount")
                    Picker("How often", selection: $frequency) {
                        Text("Weekly").tag(RecurrenceFrequency.weekly)
                        Text("Every two weeks").tag(RecurrenceFrequency.fortnightly)
                        Text("Monthly").tag(RecurrenceFrequency.monthly)
                        Text("Yearly").tag(RecurrenceFrequency.yearly)
                    }
                    DatePicker("First due", selection: $firstDue, displayedComponents: .date)
                } footer: {
                    Text("Nothing here is saved. This is what the period would look like if you added it.")
                }

                if let comparison {
                    Section {
                        ForEach(comparison.lines, id: \.self) { line in
                            Text(line)
                                .accessibilityIdentifier("ScenarioLine")
                        }
                    } header: {
                        Text("If you added this")
                    } footer: {
                        if !comparison.limitations.isEmpty {
                            Text(comparison.limitations.joined(separator: " "))
                        }
                    }

                    Section {
                        Button("Record this commitment") {
                            draftToRecord = draft()
                            showingRecordForm = true
                        }
                        .disabled(draft() == nil)
                        .accessibilityIdentifier("ScenarioRecord")
                    } footer: {
                        Text("Opens the usual form with these values filled in. It is only recorded when you save it there.")
                    }
                }
            }
            .navigationTitle("What would this cost?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .alert("That could not be worked out", isPresented: Binding(
                get: { refusal != nil },
                set: { if !$0 { refusal = nil } }
            )) {
                Button("OK", role: .cancel) { refusal = nil }
            } message: {
                Text(refusal ?? "")
            }
            .sheet(isPresented: $showingRecordForm) {
                if let draftToRecord {
                    CommitmentFormView(mode: .add, prefill: draftToRecord)
                }
            }
            .onAppear(perform: recompute)
            .onChange(of: amountText) { _, _ in recompute() }
            .onChange(of: frequency) { _, _ in recompute() }
            .onChange(of: firstDue) { _, _ in recompute() }
            .onChange(of: name) { _, _ in recompute() }
        }
    }

    // MARK: Working it out

    private var enteredAmount: DecimalAmount? {
        let trimmed = amountText
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try? DecimalAmount(value: trimmed, currencyCode: currencyCode)
    }

    private func scenario() -> AffordabilityScenario? {
        guard let amount = enteredAmount else { return nil }
        guard let due = IncomeDates.civil(from: firstDue) else { return nil }
        return AffordabilityScenario(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: amount,
            frequency: frequency,
            firstDue: due
        )
    }

    private func draft() -> CommitmentDraft? {
        guard let scenario = scenario() else { return nil }
        var draft = CommitmentDraft()
        draft.name = scenario.name
        draft.kind = .recurring
        draft.recurringFirstDueDate = scenario.firstDue
        draft.recurringActivationDate = scenario.firstDue
        draft.recurringFrequency = scenario.frequency
        draft.amountText = "\(scenario.amount.decimalValue)"
        draft.currencyCode = scenario.amount.currencyCode
        return draft
    }

    private func recompute() {
        guard let scenario = scenario() else {
            comparison = nil
            return
        }
        do {
            let today = CivilDate.today()
            let period = try TransactionRules.period(containing: today, accountingDay: accountingDay)
            let baseline = try AffordabilityBaselineReader.baseline(
                period: period,
                today: today,
                currencyCode: currencyCode,
                in: modelContext
            )
            comparison = try AffordabilityScenarioEngine.compare(
                scenario: scenario,
                baseline: baseline,
                period: period
            )
        } catch let error as AffordabilityScenarioError {
            comparison = nil
            refusal = message(for: error)
        } catch {
            comparison = nil
            refusal = "The period could not be read, so this cannot be worked out right now."
        }
    }

    private func message(for error: AffordabilityScenarioError) -> String {
        switch error {
        case .currencyMismatch(let scenario, let baseline):
            return "This period is planned in \(baseline). A commitment in \(scenario) would not be counted against it, so the comparison would not mean anything."
        case .invalidInterval:
            return "That repetition cannot be used."
        }
    }
}
