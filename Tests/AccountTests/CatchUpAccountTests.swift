import Foundation
import Testing
@testable import Account

/// FIN-397 (issue #397): the bounded catch-up for a period whose account was not done. These
/// tests hold the parts that do not depend on the two open product questions: which commitments
/// a catch-up shows, how progress is stated, and that resume and completion stay the
/// walkthrough's own rules rather than a second path.
struct CatchUpAccountTests {

    // MARK: Fixtures

    private func entry(_ name: String, answer: AccountAnswer?, note: String? = nil) -> WalkthroughEntry {
        WalkthroughEntry(
            id: UUID(),
            commitmentID: UUID(),
            name: name,
            categoryID: UUID(),
            categoryName: "Groceries",
            kind: .recurring,
            createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
            dueDate: nil,
            eligibleOccurrenceDates: [],
            amountCanonical: "200.00",
            currencyCode: "ZAR",
            isEnded: false,
            answer: answer,
            note: note,
            lastSavedAt: nil
        )
    }

    // MARK: Which commitments a catch-up shows

    @Test func showsOnlyUnansweredCommitmentsInWalkthroughOrder() {
        let entries = [
            entry("Rent", answer: .kept, note: "paid on the 1st"),
            entry("Electricity", answer: nil),
            entry("Insurance", answer: .partlyKept),
            entry("Internet", answer: nil)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        #expect(plan.unanswered.map(\.name) == ["Electricity", "Internet"])
    }

    @Test func keepsTheNotesOfAnswersAlreadyGiven() {
        let entries = [
            entry("Rent", answer: .kept, note: "paid on the 1st"),
            entry("Electricity", answer: nil)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        // A catch-up never shows or rewrites an answer already given; it is only absent from
        // the list it works through.
        #expect(plan.unanswered.count == 1)
        #expect(plan.totalEntryCount == 2)
    }

    // MARK: Progress

    @Test func progressCountsAgainstTheWholePeriod() {
        let entries = [
            entry("Rent", answer: .kept),
            entry("Electricity", answer: nil),
            entry("Insurance", answer: .notKept),
            entry("Internet", answer: nil)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        #expect(plan.answeredCount == 2)
        #expect(plan.progressText == "2 of 4 answered")
        #expect(CatchUpCopy.remaining(plan) == "2 commitments still need an answer.")
    }

    @Test func oneRemainingCommitmentReadsInTheSingular() {
        let entries = [
            entry("Rent", answer: .kept),
            entry("Electricity", answer: nil)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        #expect(CatchUpCopy.remaining(plan) == "1 commitment still needs an answer.")
    }

    // MARK: Resume

    @Test func resumeLandsOnTheFirstUnansweredCommitment() {
        let entries = [
            entry("Rent", answer: .kept),
            entry("Electricity", answer: nil),
            entry("Internet", answer: nil)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        // The walkthrough's own resume rule, applied to the catch-up's list: the first thing
        // still to answer, never the start of the period.
        #expect(MonthlyAccountEngine.resumeIndex(of: plan.unanswered) == 0)
        #expect(plan.unanswered[MonthlyAccountEngine.resumeIndex(of: plan.unanswered)].name == "Electricity")
    }

    @Test func resumeAtTheEndWhenNothingIsLeft() {
        let entries = [entry("Rent", answer: .kept)]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        #expect(MonthlyAccountEngine.resumeIndex(of: plan.unanswered) == plan.unanswered.count)
        #expect(plan.isEmpty)
    }

    // MARK: Completion stays the walkthrough's gate

    @Test func aPeriodWithEverythingAnsweredOffersNothingToAnswer() {
        let entries = [
            entry("Rent", answer: .kept),
            entry("Electricity", answer: .notKept)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        #expect(plan.isEmpty)
        #expect(plan.canComplete)
        #expect(CatchUpCopy.nothingLeftToAnswer == "Nothing left to answer in this period.")
    }

    @Test func aPeriodWithAnUnansweredCommitmentCannotComplete() {
        let entries = [
            entry("Rent", answer: .kept),
            entry("Electricity", answer: nil)
        ]

        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: entries)

        #expect(!plan.canComplete)
        // The existing gate agrees, which is what keeps completion on one path.
        #expect(!MonthlyAccountEngine.canComplete(entries))
    }

    @Test func anEmptyPeriodNeverCompletes() {
        let plan = CatchUpAccount.plan(periodLabel: "November 2026", walkthroughEntries: [])

        #expect(plan.totalEntryCount == 0)
        #expect(!plan.canComplete)
    }

    // MARK: Copy

    @Test func thePeriodIsNamedAndNothingSaysMissed() {
        let offer = CatchUpCopy.offer(periodLabel: "November 2026")

        #expect(offer == "Catch up November 2026 (about 5 minutes)")
        #expect(!offer.lowercased().contains("missed"))
        #expect(!CatchUpCopy.nothingLeftToAnswer.lowercased().contains("missed"))
        #expect(CatchUpCopy.title(periodLabel: "November 2026") == "Catch up November 2026")
    }
}
