import SwiftData
import SwiftUI

/// FIN-10 (issue #85): the screen for the monthly accountability review. It presents what
/// `MonthlyReviewEngine` computes and adds no figures of its own: every line, every state and every
/// gap comes from the review. What it does add is the one thing the review cannot do for itself,
/// which is let the person say why a line came out the way it did.
///
/// Three rules shape it. An unexplained line says it is unexplained; nothing is suggested, defaulted
/// or inferred (AC-3, AC-4). A completed period's review is history, so the screen offers no editing
/// and says why (AC-5). And each line keeps its plan and its record apart, the way the review
/// computed them.
struct MonthlyReviewView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var model = MonthlyReviewScreenModel(review: nil, isFrozen: false)
    @State private var saveError: String?
    @State private var explainingLine: ReviewLine?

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
                    Text("The review could not be read. \(reason)")
                        .foregroundStyle(.secondary)
                }
            case .nothingToShow:
                Section {
                    Text("Nothing is planned or recorded in this period, so there is nothing to review yet.")
                        .foregroundStyle(.secondary)
                }
                periodSection
            case .stated:
                periodSection
                ForEach(model.sections) { section in
                    sectionView(section)
                }
            }
        }
        .navigationTitle("Monthly review")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .sheet(item: $explainingLine) { line in
            MonthlyReviewExplanationSheet(line: line) { text in
                saveExplanation(text, for: line)
            }
        }
        .alert("Review", isPresented: showingSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: Sections

    private var periodSection: some View {
        Section {
            if let review = model.review {
                LabeledContent("Period", value: "\(review.periodStartISO) to \(review.periodEndISO)")
            }
            LabeledContent("Review", value: model.isFrozen ? "Completed, and frozen" : "Open")
            if let line = model.completenessLine {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Accounting period")
        } footer: {
            Text(model.isFrozen
                ? "This period is completed, so its review is history. Its lines and its explanations cannot change here; a correction goes through an amendment."
                : "Each line keeps what the period planned and what it recorded, apart. You can say why a line came out the way it did, or leave it unexplained.")
        }
    }

    @ViewBuilder
    private func sectionView(_ section: ReviewSection) -> some View {
        Section {
            if section.state == .notConfigured {
                Text(section.note ?? "This section is not configured yet.")
                    .foregroundStyle(.secondary)
            } else if section.lines.isEmpty {
                Text("Nothing recorded in this section.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(section.lines) { line in
                    lineRow(line)
                }
            }
            ForEach(section.gaps, id: \.self) { gap in
                Text(gap)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(section.title)
        }
    }

    private func lineRow(_ line: ReviewLine) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line.title)
            if let carriedIn = line.carriedIn {
                LabeledContent("Carried in", value: money(carriedIn, line.currencyCode))
            }
            if let planned = line.planned {
                LabeledContent("Planned", value: money(planned, line.currencyCode))
            }
            if let actual = line.actual {
                LabeledContent("Recorded", value: money(actual, line.currencyCode))
            }
            if let closing = line.closing {
                LabeledContent("Remaining", value: money(closing, line.currencyCode))
            }
            Text(MonthlyReviewCopy.lineStateLabel(line.state))
                .font(.footnote)
                .foregroundStyle(.secondary)
            // #286: what the person attached, stated as a count of files and nothing more. It sits
            // under the state because it is not the state: a payment with a receipt is not more paid
            // than one without, and the wording never says so.
            if let evidenceCount = line.evidenceCount {
                Text(MonthlyReviewCopy.evidenceLabel(evidenceCount))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let explanation = line.explanation {
                Text(explanation)
                    .font(.footnote)
                if model.canEditExplanations {
                    Button("Edit the explanation") { explainingLine = line }
                        .font(.footnote)
                }
            } else if model.canEditExplanations {
                Text("Not explained yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Explain this line") { explainingLine = line }
                    .font(.footnote)
            } else {
                Text("Left unexplained.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Reading and writing

    private func reload() {
        guard let today = IncomeDates.civil(from: .now) else {
            model = MonthlyReviewScreenModel(review: nil, isFrozen: false)
            return
        }
        let period: AccountingPeriod
        do {
            period = try BudgetRules.period(containing: today, accountingDay: accountingDay)
        } catch {
            // The accounting day is the one thing that can stop the period being worked out, so this
            // is the only place that reason is used.
            model = MonthlyReviewScreenModel(review: nil, isFrozen: false)
            return
        }
        do {
            let review = try MonthlyReviewEngine.review(period: period, today: today, in: modelContext)
            let frozen = try IncomeManagement.isCompleted(period, in: modelContext)
            model = MonthlyReviewScreenModel(review: review, isFrozen: frozen)
        } catch {
            model = MonthlyReviewScreenModel(loadFailure: error.localizedDescription)
        }
    }

    /// Writes the person's own words for one line. Blank text clears it: an empty box is a line left
    /// unexplained, which is an answer, and the management layer keeps it as one.
    private func saveExplanation(_ text: String?, for line: ReviewLine) {
        guard let today = IncomeDates.civil(from: .now) else { return }
        do {
            let period = try BudgetRules.period(containing: today, accountingDay: accountingDay)
            try MonthlyReviewManagement.setExplanation(
                text,
                forLineKey: line.key,
                period: period,
                in: modelContext
            )
            reload()
        } catch {
            saveError = MonthlyReviewCopy.message(for: error)
        }
    }

    private var showingSaveError: Binding<Bool> {
        Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )
    }

    private func money(_ value: Decimal, _ currencyCode: String?) -> String {
        guard let currencyCode, !currencyCode.isEmpty else {
            return value.formatted()
        }
        return value.formatted(.currency(code: currencyCode))
    }
}

// MARK: - Explanation editor

/// One line's explanation, in the person's words. Nothing is pre-filled beyond what they already
/// wrote, and saving an empty box clears it rather than storing an empty reason.
private struct MonthlyReviewExplanationSheet: View {
    let line: ReviewLine
    let onSave: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool
    @State private var text: String

    init(line: ReviewLine, onSave: @escaping (String?) -> Void) {
        self.line = line
        self.onSave = onSave
        _text = State(initialValue: line.explanation ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Why this line came out the way it did", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                        .focused($fieldFocused)
                        .accessibilityIdentifier("review.explanation")
                } footer: {
                    Text("Your words, kept as you write them. Nothing is suggested and nothing is inferred: leaving this empty is an answer too.")
                }
            }
            .navigationTitle(line.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(text)
                        dismiss()
                    }
                }
            }
            .onAppear { fieldFocused = true }
        }
    }
}

// MARK: - What the screen shows

/// The decisions the review screen makes, in one place so a test can reach them without rendering.
/// It holds no figures of its own: the review's sections and lines are carried through unchanged.
struct MonthlyReviewScreenModel: Equatable {
    enum ScreenState: Equatable {
        /// The accounting day could not be read, so there is no period to review.
        case periodUnavailable
        /// The period exists, but its review could not be read. The reason travels with the state so
        /// the screen shows the real one instead of blaming the accounting day for it.
        case readFailed(String)
        /// The period holds no lines to review. Said plainly rather than shown as empty sections.
        case nothingToShow
        case stated
    }

    let state: ScreenState
    let review: MonthlyReview?
    let isFrozen: Bool
    let sections: [ReviewSection]
    let completenessLine: String?

    init(review: MonthlyReview?, isFrozen: Bool) {
        self.review = review
        self.isFrozen = isFrozen
        self.sections = review?.sections ?? []
        if let review {
            self.completenessLine = review.isComplete
                ? "Every line traces to the records it came from."
                : "Some lines are incomplete. The reasons are listed under their section."
            self.state = review.lines.isEmpty ? .nothingToShow : .stated
        } else {
            self.completenessLine = nil
            self.state = .periodUnavailable
        }
    }

    /// The review could not be read at all, with the reason the read gave.
    init(loadFailure reason: String) {
        self.review = nil
        self.isFrozen = false
        self.sections = []
        self.completenessLine = nil
        self.state = .readFailed(reason)
    }

    /// Whether the screen offers to write an explanation. A completed period's review is history, so
    /// it does not, and the screen says why.
    var canEditExplanations: Bool { review != nil && !isFrozen }
}

/// The review screen's wording. Kept in one place so the screen and its tests agree on it, and so a
/// state the engine adds later is stated plainly rather than guessed at.
enum MonthlyReviewCopy {
    /// #286: how the proof on a line is stated. A count of payments with something attached, in the
    /// person's own terms, and never a claim that the payment is verified: the issue's own wording is
    /// that evidence is supporting material, not independent proof.
    static func evidenceLabel(_ count: Int) -> String {
        switch count {
        case 0: return "No proof attached."
        case 1: return "Proof attached to 1 payment."
        default: return "Proof attached to \(count) payments."
        }
    }

    /// What a line's state is called on screen.
    static func lineStateLabel(_ state: String) -> String {
        switch state {
        case "plannedAndReceived": return "Planned and received."
        case "receivedWithoutExpectation": return "Received with nothing expected."
        case "plannedWithoutReceipt": return "Planned, with nothing received."
        case "plannedAndRecorded": return "Planned and recorded."
        case "plannedWithoutRecord": return "Planned, with nothing recorded."
        case "recordedWithoutPlan": return "Recorded, with nothing planned."
        case "savedWithoutPlan": return "A saving, with nothing planned."
        case "carriedInWithoutPlan": return "Carried in, with nothing planned."
        case "contributed": return "Contributed this period."
        case "noContribution": return "Nothing contributed this period."
        case "notYetDue": return "Not due yet."
        case "due": return "Due, unpaid."
        case "partiallyPaid": return "Partly paid."
        case "paid": return "Paid."
        default: return "Recorded as \(state)."
        }
    }

    /// What a refused save is told as. A completed period's review is history, which is a fact about
    /// the period rather than an error the person made.
    static func message(for error: Error) -> String {
        if let error = error as? MonthlyReviewError, error == .completedPeriodIsFrozen {
            return "This period is completed, so its review is history. An explanation can only change through an amendment."
        }
        return "That could not be saved. Nothing was changed."
    }
}
