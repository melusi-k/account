import Foundation
import SwiftData

// FIN-10 (issue #85): the review itself. It computes; it never writes. Every figure comes from the
// layer that owns it (FIN-03's expectations, FIN-07's register, FIN-08's reconciliation, FIN-09's
// budget-versus-actual) and every line keeps the ids of the records it read, so a screen can trace a
// line back instead of asking the user to trust a number.

@MainActor
enum MonthlyReviewEngine {
    static func review(
        period: AccountingPeriod,
        today: CivilDate,
        in context: ModelContext,
        evidence: PaymentEvidenceStore = PaymentEvidenceStore()
    ) throws -> MonthlyReview {
        let report = try BudgetVersusActualEngine.report(period: period, today: today, in: context)
        let explanations = try MonthlyReviewManagement.explanations(period: period, in: context)

        return MonthlyReview(
            periodStartISO: report.periodStartISO,
            periodEndISO: report.periodEndISO,
            sections: [
                try incomeSection(period: period, report: report, explanations: explanations, in: context)
                    .section(report: report),
                try commitmentSection(period: period, today: today, explanations: explanations, in: context, evidence: evidence)
                    .section(report: report),
                categorySection(report: report, explanations: explanations).section(report: report),
                try savingsSection(period: period, explanations: explanations, in: context).section(report: report)
            ]
        )
    }

    /// Every gap subject a section owns. A subject no section owns is a gap nobody sees, so a test
    /// holds this against `BudgetVersusActualGap.Subject.allCases`: adding a subject to the report
    /// without giving it a home fails the suite instead of going quiet.
    static var ownedSubjects: Set<BudgetVersusActualGap.Subject> {
        [
            .plannedIncome,
            .receivedIncomeWithoutExpectation,
            .expectedIncomeWithoutAmount,
            .unreadableReceivedIncome,
            .committedObligations,
            .paidAndOutstandingCommitments,
            .unreconciledPayments,
            .paymentsWithoutCommitmentLine,
            .budget,
            .unreadableSpending,
            .unreadableSavingsContributions
        ]
    }

    /// A section and the FIN-09 subjects whose gaps belong to it.
    private struct SectionDraft {
        let kind: ReviewSectionKind
        let state: ReviewSectionState
        let lines: [ReviewLine]
        let note: String?
        let subjects: [BudgetVersusActualGap.Subject]

        func section(report: BudgetVersusActual) -> ReviewSection {
            ReviewSection(
                kind: kind,
                state: state,
                lines: lines,
                note: note,
                gaps: report.gaps.filter { subjects.contains($0.subject) }.map(\.reason)
            )
        }
    }

    // MARK: Income

    private static func incomeSection(
        period: AccountingPeriod,
        report: BudgetVersusActual,
        explanations: [String: String],
        in context: ModelContext
    ) throws -> SectionDraft {
        // The expectation events and the receipts behind each currency, so the line names its sources.
        // Both are read, not swallowed: a source list built from a failed read names the wrong records,
        // and the review is supposed to be the place a figure can be traced back (#393).
        try MonthlyReviewReadFault.check(MonthlyReviewReadFault.Read.incomeEvents)
        let events = try IncomeManagement.events(in: context, period: period)
        try MonthlyReviewReadFault.check(MonthlyReviewReadFault.Read.incomeReceipts)
        let receipts = try IncomeManagement.receipts(in: context, period: period)

        let codes = Set(report.plannedIncome.keys).union(report.receivedIncome.keys).sorted()
        let lines = codes.map { code -> ReviewLine in
            let planned = report.plannedIncome[code]
            let actual = report.receivedIncome[code] ?? 0
            let sources = events.filter { $0.expectedAmount?.currencyCode == code }.map(\.id)
                + receipts.filter { $0.amount?.currencyCode == code }.map(\.id)
            let state: String
            if planned == nil {
                state = "receivedWithoutExpectation"
            } else if actual == 0 {
                state = "plannedWithoutReceipt"
            } else {
                state = "plannedAndReceived"
            }
            let key = "income|\(code)"
            return ReviewLine(
                key: key,
                title: "Income in \(code)",
                currencyCode: code,
                planned: planned,
                actual: actual,
                state: state,
                sourceIDs: sources,
                explanation: explanations[key]
            )
        }

        return SectionDraft(
            kind: .income,
            state: .stated,
            lines: lines,
            note: nil,
            subjects: [.plannedIncome, .receivedIncomeWithoutExpectation, .expectedIncomeWithoutAmount, .unreadableReceivedIncome]
        )
    }

    // MARK: Commitments

    private static func commitmentSection(
        period: AccountingPeriod,
        today: CivilDate,
        explanations: [String: String],
        in context: ModelContext,
        evidence: PaymentEvidenceStore
    ) throws -> SectionDraft {
        let reconciliations = try CommitmentReconciliationEngine.reconciliations(
            period: period,
            today: today,
            in: context
        )
        let lines = reconciliations.map { line -> ReviewLine in
            let key = "commitment|\(line.commitmentID.uuidString)"
            return ReviewLine(
                key: key,
                title: line.name,
                currencyCode: line.currencyCode,
                planned: line.scheduledTotal,
                actual: line.paidTotal,
                state: line.state.rawValue,
                sourceIDs: [line.commitmentID] + line.payments.map(\.id),
                explanation: explanations[key],
                // #286: proof is counted on the payments this line actually read, so a part payment
                // with a receipt and one without are both told the truth about themselves. A line
                // with no payments states nothing: there is nothing to attach a file to, and a zero
                // there would read as a person who has proof but did not attach it.
                evidenceCount: line.payments.isEmpty
                    ? nil
                    : line.payments.filter { evidence.count(for: $0.id) > 0 }.count
            )
        }
        return SectionDraft(
            kind: .commitments,
            state: .stated,
            lines: lines,
            note: nil,
            subjects: [
                .committedObligations, .paidAndOutstandingCommitments,
                .unreconciledPayments, .paymentsWithoutCommitmentLine
            ]
        )
    }

    // MARK: Categories

    private static func categorySection(
        report: BudgetVersusActual,
        explanations: [String: String]
    ) -> SectionDraft {
        let lines = report.categories.map { row -> ReviewLine in
            let key = "category|\(row.categoryID.uuidString)|\(row.currencyCode)"
            return ReviewLine(
                key: key,
                title: row.name,
                currencyCode: row.currencyCode,
                planned: row.planned,
                actual: row.actual,
                state: row.state.rawValue,
                sourceIDs: [row.categoryID],
                explanation: explanations[key],
                carriedIn: row.opening,
                closing: row.closing
            )
        }
        return SectionDraft(
            kind: .categories,
            state: .stated,
            lines: lines,
            note: nil,
            // The spending gap belongs here: an expense row the reader could not read is a gap in
            // these category totals, and a subject no section owns is a gap nobody would see.
            subjects: [.budget, .unreadableSpending]
        )
    }

    // MARK: Savings

    /// FIN-11's savings goals, and what the period contributed toward each. A contribution is an
    /// expense in a savings category, so the figure here is the register's own: nothing is copied,
    /// stored or estimated. A goal with nothing contributed this period still gets a line, because
    /// "nothing went in this month" is a fact about the goal, not an absence of one.
    private static func savingsSection(
        period: AccountingPeriod,
        explanations: [String: String],
        in context: ModelContext
    ) throws -> SectionDraft {
        // A failed read here used to arrive as "no goals are configured" and the section printed that
        // sentence over what was really a read that did not happen (#393).
        try MonthlyReviewReadFault.check(MonthlyReviewReadFault.Read.savingsGoals)
        let goals = try SavingsGoalManagement.goals(in: context, includeArchived: true)
        guard !goals.isEmpty else {
            return SectionDraft(
                kind: .savings,
                state: .notConfigured,
                lines: [],
                note: "No savings goals are configured, so there are no contributions to review.",
                // Still the owner of this subject: an unreadable savings row in a store with no
                // goals is a gap nobody would otherwise see (FIN-11).
                subjects: [.unreadableSavingsContributions]
            )
        }

        // The period's own rows, so a savings line is a per-period figure and not a running balance:
        // a January contribution refunded in February leaves January reading 1000 beside January's
        // category row of 1000, and February carrying the -400 in its own row. The goal's progress is
        // the running balance and nets by link instead (FIN-11). Two figures for one period, side by
        // side and disagreeing, is the thing this avoids.
        try MonthlyReviewReadFault.check(MonthlyReviewReadFault.Read.periodTransactions)
        let periodRows = try TransactionManagement.transactions(in: period, in: context)

        var lines: [ReviewLine] = []
        for goal in goals {
            try MonthlyReviewReadFault.check(MonthlyReviewReadFault.Read.savingsContributions)
            let contributions = try SavingsGoalManagement.contributions(forGoalID: goal.id, in: context)
            let contributionIDs = Set(contributions.map(\.id))
            var contributed: [String: Decimal] = [:]
            var thisPeriod: [TransactionRecord] = []
            for row in periodRows {
                guard let kind = row.kind, let amount = row.amount else { continue }
                switch kind {
                case .expense where row.linkedSavingsGoalID == goal.id:
                    thisPeriod.append(row)
                    contributed[amount.currencyCode, default: 0] += amount.decimalValue
                case .refund where row.linkedTransactionID.map({ contributionIDs.contains($0) }) == true:
                    thisPeriod.append(row)
                    contributed[amount.currencyCode, default: 0] -= amount.decimalValue
                default:
                    break
                }
            }
            // The goal's target names its currency, so a goal with a target always gets a line in it,
            // even in a month where nothing was contributed.
            var codes = Set(contributed.keys)
            if let targetCode = goal.currencyCode {
                codes.insert(targetCode)
            }
            if codes.isEmpty {
                let key = "savings|\(goal.id.uuidString)"
                lines.append(ReviewLine(
                    key: key,
                    title: goal.name,
                    currencyCode: nil,
                    planned: nil,
                    actual: 0,
                    state: thisPeriod.isEmpty ? "noContribution" : "contributed",
                    sourceIDs: [goal.id] + thisPeriod.map(\.id),
                    explanation: explanations[key]
                ))
                continue
            }
            for code in codes.sorted() {
                let key = "savings|\(goal.id.uuidString)|\(code)"
                let actual = contributed[code] ?? 0
                lines.append(ReviewLine(
                    key: key,
                    title: goal.name,
                    currencyCode: code,
                    planned: nil,
                    actual: actual,
                    state: actual == 0 ? "noContribution" : "contributed",
                    sourceIDs: [goal.id] + thisPeriod.filter { $0.amount?.currencyCode == code }.map(\.id),
                    explanation: explanations[key]
                ))
            }
        }

        return SectionDraft(
            kind: .savings,
            state: .stated,
            lines: lines,
            note: nil,
            subjects: [.unreadableSavingsContributions]
        )
    }
}

// MARK: - Frozen payload

extension MonthlyReviewPayloadV1 {
    static let currentFormatVersion = 1

    init(review: MonthlyReview) {
        self.formatVersion = Self.currentFormatVersion
        self.periodStartISO = review.periodStartISO
        self.periodEndISO = review.periodEndISO
        self.sections = review.sections.map { section in
            Section(
                kind: section.kind.rawValue,
                title: section.title,
                state: section.state.rawValue,
                note: section.note,
                gaps: section.gaps,
                lines: section.lines.map { line in
                    Line(
                        key: line.key,
                        title: line.title,
                        currencyCode: line.currencyCode,
                        planned: line.planned?.description,
                        actual: line.actual?.description,
                        state: line.state,
                        sourceIDs: line.sourceIDs.map(\.uuidString),
                        explanation: line.explanation,
                        evidenceCount: line.evidenceCount
                    )
                }
            )
        }
    }
}
