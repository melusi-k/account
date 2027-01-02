import AppIntents
import Foundation
import SwiftData

/// #389: "Add commitment" and "Mark paid" from Shortcuts, Spotlight and the Action Button.
@MainActor
enum ShortcutStore {
    static func container() throws -> ModelContainer {
        try AppStoreHandle.container ?? ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self
        )
    }

    static var accountingDay: Int {
        UserDefaults.standard.object(forKey: FirstLaunchSetup.accountingDayKey) as? Int ?? 1
    }
}

struct ShortcutCommitment: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Commitment")
    static let defaultQuery = ShortcutCommitmentQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ShortcutCommitmentQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ShortcutCommitment] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ShortcutCommitment] {
        let container = try ShortcutStore.container()
        return try container.mainContext.fetch(FetchDescriptor<CommitmentRecord>())
            .filter { !$0.isEnded }
            .map { ShortcutCommitment(id: $0.id, name: $0.name) }
            .sorted { $0.name < $1.name }
    }
}

struct ShortcutCategory: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Category")
    static let defaultQuery = ShortcutCategoryQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ShortcutCategoryQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ShortcutCategory] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ShortcutCategory] {
        let container = try ShortcutStore.container()
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: container.mainContext)
        return try container.mainContext.fetch(FetchDescriptor<CategoryRecord>())
            .map { ShortcutCategory(id: $0.id, name: $0.name) }
            .sorted { $0.name < $1.name }
    }
}

enum ShortcutRepeat: String, AppEnum {
    case onceOff, weekly, fortnightly, monthly, yearly
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Repeats")
    static let caseDisplayRepresentations: [ShortcutRepeat: DisplayRepresentation] = [
        .onceOff: "Once", .weekly: "Weekly", .fortnightly: "Every two weeks", .monthly: "Monthly", .yearly: "Yearly"
    ]
}

struct AddCommitmentIntent: AppIntent {
    static let title: LocalizedStringResource = "Add commitment"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Name") var name: String
    @Parameter(title: "Category") var category: ShortcutCategory
    @Parameter(title: "Repeats") var repeats: ShortcutRepeat
    @Parameter(title: "First due date") var dueDate: Date
    @Parameter(title: "Amount") var amount: String?

    static func draft(
        name: String,
        categoryID: UUID,
        repeats: ShortcutRepeat,
        due: CivilDate,
        amount: String?,
        currencyCode: String
    ) -> CommitmentDraft {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = categoryID
        if repeats == .onceOff {
            draft.kind = .onceOff
            draft.onceOffDueDate = due
        } else {
            draft.kind = .recurring
            draft.recurringFirstDueDate = due
            draft.recurringActivationDate = due
            draft.recurringFrequency = RecurrenceFrequency(rawValue: repeats.rawValue)
        }
        if let amount, !amount.isEmpty {
            draft.amountText = amount
            draft.currencyCode = currencyCode
        }
        return draft
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: dueDate)
        let due = try CivilDate(iso8601: String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
        let primary = UserDefaults.standard.string(forKey: AddExpectedIncomeIntent.primaryCurrencyKey) ?? ""
        let draft = Self.draft(
            name: name, categoryID: category.id, repeats: repeats, due: due, amount: amount,
            currencyCode: AddExpectedIncomeIntent.currencyCode(
                primary: primary, firstSourceCurrency: Locale.current.currency?.identifier
            )
        )
        guard let validated = CommitmentDraftValidation.validated(draft) else {
            let reason = CommitmentDraftValidation.issues(in: draft).map(\.message).joined(separator: " ")
            return .result(dialog: IntentDialog(stringLiteral: reason))
        }
        do {
            let container = try ShortcutStore.container()
            _ = try CommitmentManagement.createCommitment(
                validated, accountingDay: ShortcutStore.accountingDay, in: container.mainContext
            )
            try container.mainContext.save()
        } catch {
            return .result(dialog: "Nothing was added. Open account to add it, and to check for a commitment with the same name.")
        }
        return .result(dialog: "Added \(validated.name).")
    }
}

struct MarkCommitmentPaidIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark paid"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Commitment") var commitment: ShortcutCommitment

    /// The earliest unanswered occurrence in the current accounting period, overdue ones first.
    /// Never reaches into a later period, so running the shortcut twice cannot pay ahead.
    @MainActor
    static func markPaid(
        commitmentID: UUID,
        today: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> (outcome: DueReminderActionOutcome, date: CivilDate)? {
        let id = commitmentID
        guard let record = try context.fetch(FetchDescriptor<CommitmentRecord>(predicate: #Predicate { $0.id == id })).first else {
            return nil
        }
        let isOnceOff = record.kindRawValue == CommitmentKind.onceOff.rawValue
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        let states = try CommitmentCapture.states(
            for: record, accountingDay: accountingDay, today: isOnceOff ? today : period.startDate, count: 31, in: context
        )
        guard let next = states.first(where: {
            !$0.isPaid && !$0.isSkipped && (isOnceOff || $0.date <= period.endDate)
        }) else { return nil }
        let outcome = DueReminderActionPerformer.perform(
            .paid, commitmentID: id, date: next.date, accountingDay: accountingDay, today: today, in: context
        )
        return (outcome, next.date)
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = try ShortcutStore.container()
        guard let result = try Self.markPaid(
            commitmentID: commitment.id, today: CivilDate.today(),
            accountingDay: ShortcutStore.accountingDay, in: container.mainContext
        ) else {
            return .result(dialog: "Nothing is waiting to be paid for \(commitment.name) in this period.")
        }
        if case .refused(let reason) = result.outcome {
            return .result(dialog: IntentDialog(stringLiteral: reason))
        }
        SharedSnapshotPublisher.publish(in: container.mainContext, accountingDay: ShortcutStore.accountingDay)
        return .result(dialog: "Recorded \(commitment.name) due \(result.date.iso8601) as paid.")
    }
}
