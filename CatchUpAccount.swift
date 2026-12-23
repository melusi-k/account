import Foundation

/// FIN-397: the bounded catch-up for a period whose account was not done.
///
/// This is the flow's shape and its words, not its entry point. Two questions are still with the
/// owner: whether a catch-up caps how many missed periods it offers at once, and whether "partly
/// kept" takes an amount in this flow. Neither is answered here, so nothing in this file picks a
/// number of periods or changes the answer screen.
///
/// What it does fix follows the existing walkthrough rather than inventing a second path: only
/// unanswered commitments appear, in the walkthrough's own order; progress is counted from the
/// period, never defaulted; a catch-up holds only unanswered entries, so
/// `MonthlyAccountEngine.resumeIndex` already lands on the first thing left to answer; and
/// completion stays `AccountHistoryStore.complete`, so a snapshot cannot differ because of the
/// route taken (AC-024, Decision 16).
struct CatchUpPlan: Equatable, Sendable {

    /// The period, named the way the rest of the app names it.
    let periodLabel: String

    /// The commitments still waiting on an answer, in walkthrough order.
    let unanswered: [WalkthroughEntry]

    /// Every commitment the period has, answered or not. Kept so progress can be stated against
    /// the period rather than against the catch-up's own shortened list.
    let totalEntryCount: Int

    /// Builds the plan from the entries the store already produces for the period. Answering is
    /// filtered here rather than in the store, so a catch-up never needs a second read path.
    init(periodLabel: String, entries: [WalkthroughEntry]) {
        self.periodLabel = periodLabel
        self.unanswered = entries.filter { $0.answer == nil }
        self.totalEntryCount = entries.count
    }

    var answeredCount: Int { totalEntryCount - unanswered.count }

    var isEmpty: Bool { unanswered.isEmpty }

    /// "4 of 11 answered" — the count the walkthrough and the Account tab already use.
    var progressText: String { "\(answeredCount) of \(totalEntryCount) answered" }

    /// Whether there is nothing left to ask. Completion itself still runs through
    /// `AccountHistoryStore.complete`, which re-checks every entry against the store.
    var canComplete: Bool { totalEntryCount > 0 && unanswered.isEmpty }
}

/// The flow's own words. Neutral by rule: the period is named, nothing says "missed", and there
/// is no streak or guilt wording (AC-5). The offer line states the time expectation without
/// choosing where the offer appears, which is one of the open questions.
enum CatchUpCopy {
    static let timeExpectation = "about 5 minutes"

    static func title(periodLabel: String) -> String {
        "Catch up \(periodLabel)"
    }

    static func offer(periodLabel: String) -> String {
        "Catch up \(periodLabel) (\(timeExpectation))"
    }

    static let nothingLeftToAnswer = "Nothing left to answer in this period."

    static func remaining(_ plan: CatchUpPlan) -> String {
        let count = plan.unanswered.count
        return count == 1 ? "1 commitment still needs an answer." : "\(count) commitments still need an answer."
    }
}

/// Builds a catch-up for one period from the walkthrough entries the store already returns, so
/// the catch-up and the full walkthrough can never disagree about what the period contains.
enum CatchUpAccount {
    static func plan(periodLabel: String, walkthroughEntries: [WalkthroughEntry]) -> CatchUpPlan {
        CatchUpPlan(periodLabel: periodLabel, entries: walkthroughEntries)
    }
}
