#if DEBUG
import Foundation
import SwiftData

enum ScreenshotSeedError: Error {
    case invalidDraft(String)
    case emptyPeriod(String)
}

/// Deterministic demo dataset for the screenshot CI job. Compiled into Debug builds
/// only and activated solely by the -seedScreenshotData launch argument, which the
/// AccountScreenshots UI-test scheme passes. When it is present the app also runs on
/// an in-memory store (see AccountApp), so every capture starts from the same state
/// and no real data is ever touched.
enum ScreenshotSeedData {
    static let launchArgument = "-seedScreenshotData"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    /// Seeds starter categories, four commitments, one completed-and-amended previous
    /// period (so Past Accounts, the completed detail and the amendment history all
    /// have content) and an in-progress current period with one answer given. A failure
    /// crashes the launch on purpose: a broken seed must fail the screenshot run
    /// loudly, never render half-empty screens.
    @MainActor
    static func seedIfRequested(in context: ModelContext) {
        guard isRequested else { return }
        do {
            try seed(in: context)
        } catch {
            fatalError("Screenshot seed data could not be built: \(error)")
        }
    }

    @MainActor
    private static func seed(in context: ModelContext) throws {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        guard let household = categories.first(where: { $0.canonicalKey == "household" }),
              let groceries = categories.first(where: { $0.canonicalKey == "groceries" }),
              let car = categories.first(where: { $0.canonicalKey == "car" }),
              let financial = categories.first(where: { $0.canonicalKey == "financial" }) else {
            return
        }

        let today = CivilDate.today()
        let referenceDate = CivilDate(
            localDate: Calendar.current.date(byAdding: .day, value: -45, to: Date()) ?? Date()
        )
        let previousPeriod = try AccountingCalendarEngine.period(containing: referenceDate, accountingDay: 1)
        let currentPeriod = try AccountingCalendarEngine.period(containing: today, accountingDay: 1)

        // Once-offs first: a due date inside an already completed period is refused
        // (AC-006), so both are created before the previous period completes.
        _ = try createOnceOff(
            name: "Car licence", categoryID: car.id, amount: "780",
            due: previousPeriod.endDate, in: context
        )
        _ = try createOnceOff(
            name: "Pay back Thabo", categoryID: financial.id, amount: "500",
            due: currentPeriod.endDate, in: context
        )
        _ = try createRecurring(
            name: "Rent", categoryID: household.id, amount: "8500.50",
            frequency: .monthly, activation: previousPeriod.startDate, firstDue: previousPeriod.endDate,
            in: context
        )
        _ = try createRecurring(
            name: "Groceries", categoryID: groceries.id, amount: "1200",
            frequency: .weekly, activation: previousPeriod.startDate, firstDue: previousPeriod.startDate,
            in: context
        )

        // Previous period: answer everything and complete it to version 1.
        guard let previousAccount = try MonthlyAccountStore.begin(period: previousPeriod, in: context) else {
            throw ScreenshotSeedError.emptyPeriod(previousPeriod.startDate.iso8601)
        }
        let previousEntries = try MonthlyAccountStore.walkthroughEntries(
            for: previousAccount.id, sort: .alphabetical, in: context
        )
        for entry in previousEntries {
            let answer: AccountAnswer = entry.name == "Groceries" ? .notKept : .kept
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: answer, note: nil, in: context)
        }
        let snapshotV1 = try AccountHistoryStore.complete(accountID: previousAccount.id, in: context)

        // Amend it: one answer changes with a note, then completion writes version 2
        // and the amendment-history event that names the commitment.
        let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotV1.id, in: context)
        let amendmentEntries = try MonthlyAccountStore.walkthroughEntries(
            for: amendment.id, sort: .alphabetical, in: context
        )
        if let groceriesEntry = amendmentEntries.first(where: { $0.name == "Groceries" }) {
            try MonthlyAccountStore.recordAnswer(
                entryID: groceriesEntry.id, answer: .partlyKept, note: "Paid half", in: context
            )
        }
        _ = try AccountHistoryStore.complete(accountID: amendment.id, in: context)

        // Current period: begin and answer one entry, leaving the rest unanswered so
        // the walkthrough screenshot shows a real decision in progress.
        guard let currentAccount = try MonthlyAccountStore.begin(period: currentPeriod, in: context) else {
            throw ScreenshotSeedError.emptyPeriod(currentPeriod.startDate.iso8601)
        }
        let currentEntries = try MonthlyAccountStore.walkthroughEntries(
            for: currentAccount.id, sort: .alphabetical, in: context
        )
        if let rent = currentEntries.first(where: { $0.name == "Rent" }) {
            try MonthlyAccountStore.recordAnswer(entryID: rent.id, answer: .kept, note: nil, in: context)
        }
    }

    @MainActor
    private static func createOnceOff(
        name: String,
        categoryID: UUID,
        amount: String,
        due: CivilDate,
        in context: ModelContext
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = categoryID
        draft.kind = .onceOff
        draft.onceOffDueDate = due
        draft.amountText = amount
        draft.currencyCode = "ZAR"
        guard let validated = CommitmentDraftValidation.validated(draft) else {
            throw ScreenshotSeedError.invalidDraft(name)
        }
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }

    @MainActor
    private static func createRecurring(
        name: String,
        categoryID: UUID,
        amount: String,
        frequency: RecurrenceFrequency,
        activation: CivilDate,
        firstDue: CivilDate,
        in context: ModelContext
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = categoryID
        draft.kind = .recurring
        draft.recurringActivationDate = activation
        draft.recurringFirstDueDate = firstDue
        draft.recurringFrequency = frequency
        draft.amountText = amount
        draft.currencyCode = "ZAR"
        guard let validated = CommitmentDraftValidation.validated(draft) else {
            throw ScreenshotSeedError.invalidDraft(name)
        }
        return try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
    }
}
#endif
