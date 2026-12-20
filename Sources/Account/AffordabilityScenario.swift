import Foundation

/// #88 (FIN-13) — a proposed commitment's effect on the period's remaining capacity, worked out
/// without saving anything.
///
/// Three rules keep this honest:
///
/// 1. It is hypothetical and says so. Nothing here writes a commitment, a transaction or an
///    allocation, and the result carries `isHypothetical` so no caller can present it as a record.
/// 2. It reuses the app's own recurrence rules. The proposed commitment is turned into a
///    `CommitmentSchedule` and its occurrences are counted by the same eligibility engine the
///    commitments screen uses, so a scenario cannot predict a different number of payments than the
///    real commitment would produce.
/// 3. A figure that cannot be known is stated as unavailable, never as zero. If the period's planned
///    income or its committed total is unknown, the projection says so in `limitations` instead of
///    quietly subtracting from nothing.

/// The proposed commitment, as a value. It is never saved.
struct AffordabilityScenario: Equatable, Sendable {
    let name: String
    let amount: DecimalAmount
    let frequency: RecurrenceFrequency
    let firstDue: CivilDate
    /// Every N periods, matching the app's recurrence interval. One means every period.
    let interval: Int

    init(
        name: String,
        amount: DecimalAmount,
        frequency: RecurrenceFrequency,
        firstDue: CivilDate,
        interval: Int = 1
    ) {
        self.name = name
        self.amount = amount
        self.frequency = frequency
        self.firstDue = firstDue
        self.interval = interval
    }

    /// The same shape a real commitment is scheduled with, so the eligibility rules apply unchanged.
    var schedule: CommitmentSchedule {
        CommitmentSchedule(kind: .recurring(
            anchorDate: firstDue,
            frequency: frequency,
            interval: max(interval, 1),
            activationDate: firstDue
        ))
    }
}

/// What the period already looks like, read from the budget and the commitments that exist.
struct AffordabilityBaseline: Equatable, Sendable {
    let currencyCode: String
    /// Planned income for the period, nil when the plan has none stated.
    let plannedIncome: Decimal?
    /// What existing commitments consume in the period, nil when a commitment carries no amount.
    let committed: Decimal?
    /// What is left of the plan, nil when it cannot be computed from the two figures above.
    let unallocated: Decimal?
}

/// The comparison, as figures and as the sentences a screen would show.
struct AffordabilityComparison: Equatable, Sendable {
    let baseline: AffordabilityBaseline
    /// How many times the proposed commitment would fall due in the period.
    let occurrencesInPeriod: Int
    /// What it would cost across those occurrences.
    let proposedCost: Decimal
    /// Baseline committed plus the proposed cost, nil when the baseline is unknown.
    let proposedCommitted: Decimal?
    /// What would be left, nil when the baseline is unknown.
    let proposedUnallocated: Decimal?
    /// Why a figure is unavailable or approximate, in the app's factual voice.
    let limitations: [String]

    /// A scenario is never a record. This is a constant so no caller can flip it.
    var isHypothetical: Bool { true }

    /// True when every figure the comparison needs was available.
    var isComplete: Bool { limitations.isEmpty }

    /// The lines a screen shows, baseline beside proposal.
    var lines: [String] {
        var lines: [String] = []
        lines.append("Hypothetical: \(occurrencesInPeriod) payment\(occurrencesInPeriod == 1 ? "" : "s") of \(money(proposedCost, code: baseline.currencyCode)) in this period")
        if let committed = baseline.committed {
            lines.append("Commitments now: \(money(committed, code: baseline.currencyCode))")
        }
        if let proposedCommitted {
            lines.append("Commitments with this added: \(money(proposedCommitted, code: baseline.currencyCode))")
        }
        if let unallocated = baseline.unallocated {
            lines.append("Left now: \(money(unallocated, code: baseline.currencyCode))")
        }
        if let proposedUnallocated {
            lines.append("Left with this added: \(money(proposedUnallocated, code: baseline.currencyCode))")
        }
        return lines
    }

    private func money(_ amount: Decimal, code: String) -> String {
        if let value = try? DecimalAmount(value: "\(amount)", currencyCode: code) {
            return "\(value.currencyCode) \(value.canonicalValue)"
        }
        return "\(code) \(amount)"
    }
}

enum AffordabilityScenarioError: Error, Equatable {
    case currencyMismatch(scenario: String, baseline: String)
    case invalidInterval
}

enum AffordabilityScenarioEngine {
    /// Counts the proposed commitment's occurrences in `period` with the app's own eligibility rules
    /// and compares the period before and after it.
    static func compare(
        scenario: AffordabilityScenario,
        baseline: AffordabilityBaseline,
        period: AccountingPeriod
    ) throws -> AffordabilityComparison {
        guard scenario.interval >= 1 else { throw AffordabilityScenarioError.invalidInterval }
        guard scenario.amount.currencyCode == baseline.currencyCode else {
            throw AffordabilityScenarioError.currencyMismatch(
                scenario: scenario.amount.currencyCode,
                baseline: baseline.currencyCode
            )
        }

        let occurrences = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: scenario.schedule,
            in: period
        )
        let proposedCost = scenario.amount.decimalValue * Decimal(occurrences.count)

        var limitations: [String] = []
        if occurrences.isEmpty {
            limitations.append("This commitment does not fall due in this period, so the figures are unchanged.")
        }

        let proposedCommitted: Decimal?
        if let committed = baseline.committed {
            proposedCommitted = committed + proposedCost
        } else {
            proposedCommitted = nil
            limitations.append("The period's committed total is unknown because a commitment has no amount, so the new total cannot be stated.")
        }

        var proposedUnallocated: Decimal?
        if let committed = baseline.committed, let plannedIncome = baseline.plannedIncome {
            proposedUnallocated = plannedIncome - (committed + proposedCost)
        } else if let unallocated = baseline.unallocated {
            proposedUnallocated = unallocated - proposedCost
        } else {
            proposedUnallocated = nil
            limitations.append("The plan's income is unknown, so what would be left cannot be stated.")
        }

        if baseline.unallocated == nil, baseline.committed != nil, baseline.plannedIncome != nil {
            limitations.append("The plan states no allocation for this period, so 'left' is measured against planned income only.")
        }

        return AffordabilityComparison(
            baseline: baseline,
            occurrencesInPeriod: occurrences.count,
            proposedCost: proposedCost,
            proposedCommitted: proposedCommitted,
            proposedUnallocated: proposedUnallocated,
            limitations: limitations
        )
    }
}
