import AppIntents
import Foundation
import SwiftData

/// Siri, the Shortcuts app and the Action button: add an expected income event by voice.
///
/// The intent opens the app's store the way the app does and writes through
/// `IncomeManagement.createEvent`, so a spoken entry is the same record a typed one is and the same
/// rules hold: an ended source is refused, and a period that already has a completed account still
/// refuses a new expectation.
///
/// Nothing here needs a screen, so it runs without bringing the app forward.
///
/// The amount arrives as text (#392). AppIntents has no `Decimal` parameter type, and a `Double`
/// would put a binary float in the money path, so the parameter is a `String` and the text is read
/// once, in the currency's own minor units, before anything is written.
struct AddExpectedIncomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Add expected income"
    static let description = IntentDescription(
        "Records an expected income event with an amount and a date, against an income source.",
        categoryName: "Income"
    )
    static let openAppWhenRun = false

    @Parameter(title: "Amount", requestValueDialog: "How much do you expect?")
    var amount: String

    @Parameter(title: "Date", requestValueDialog: "When do you expect it?")
    var date: Date?

    @Parameter(title: "Income source", requestValueDialog: "Which income source?")
    var source: IncomeSourceEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$amount) of expected income") {
            \.$date
            \.$source
        }
    }

    init() {}

    init(amount: String, date: Date? = nil, source: IncomeSourceEntity? = nil) {
        self.amount = amount
        self.date = date
        self.source = source
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let day = IncomeDates.civil(from: date ?? .now) else {
            throw AddExpectedIncomeError.dateUnreadable
        }
        guard let container = try? Self.openStore() else { throw AddExpectedIncomeError.storeUnavailable }
        let context = container.mainContext

        let activeRecords = try IncomeManagement.sources(in: context).filter { !$0.isEnded }
        let active = activeRecords.map { IncomeSourceEntity(id: $0.id, name: $0.name) }
        let chosen = try Self.resolve(chosen: source, active: active)
        let currency = Self.currencyCode(
            primary: UserDefaults.standard.string(forKey: Self.primaryCurrencyKey) ?? "",
            firstSourceCurrency: activeRecords.first?.expectedCurrencyCode
        )
        // The amount is read only now, because the currency decides how many fraction digits it may
        // keep: 0 for JPY, 3 for KWD, 2 for rand.
        guard let value = Self.amountValue(from: amount, currencyCode: currency) else {
            throw AddExpectedIncomeError.amountUnreadable
        }
        guard value > 0 else { throw AddExpectedIncomeError.amountNotPositive }
        let decimal = try DecimalAmount(
            value: Self.canonicalAmountText(value),
            currencyCode: currency
        )
        let accountingDay = UserDefaults.standard.object(forKey: FirstLaunchSetup.accountingDayKey) as? Int ?? 1

        _ = try IncomeManagement.createEvent(
            sourceID: chosen?.id,
            expectedDate: day,
            amount: decimal,
            note: nil,
            accountingDay: accountingDay,
            in: context
        )
        try context.save()

        let amountValue: Decimal = decimal.decimalValue
        let money = amountValue.formatted(Decimal.FormatStyle.Currency(code: currency))
        let against = chosen.map { " from \($0.name)" } ?? ""
        return .result(dialog: "Added \(money) expected on \(day.iso8601)\(against).")
    }

    // MARK: - The parts that can be tested without a device

    /// The source the entry belongs to. Siri does not have to name one when the app has exactly one
    /// live source; with more than one it has to say which; with none the expectation is recorded
    /// without a source, which is what the income screen allows too.
    static func resolve(
        chosen: IncomeSourceEntity?,
        active: [IncomeSourceEntity]
    ) throws -> IncomeSourceEntity? {
        if let chosen {
            guard active.contains(where: { $0.id == chosen.id }) else {
                throw AddExpectedIncomeError.sourceNotFound
            }
            return chosen
        }
        if active.count == 1 { return active[0] }
        if active.isEmpty { return nil }
        throw AddExpectedIncomeError.sourceRequired(active.map(\.name))
    }

    /// The same fallback the income screen uses: the app's primary currency, then the first live
    /// source's own currency, then rand. A spoken entry and a typed one land in the same currency.
    static func currencyCode(primary: String, firstSourceCurrency: String?) -> String {
        if !primary.isEmpty { return primary }
        if let code = firstSourceCurrency, !code.isEmpty { return code }
        return "ZAR"
    }

    /// The amount the text names, rounded to the currency's own minor units, or `nil` when the text
    /// is not a number.
    ///
    /// The amount arrives as text (#392): AppIntents has no `Decimal` parameter type, and a `Double`
    /// would put a binary float in the money path, so the parameter is a `String` and the text is
    /// parsed once, here, into a `Decimal`. It is read with the same rules the amount field uses,
    /// `CurrencyPrecision.normalisedDecimalText`, so a comma separator or a grouping space still
    /// reads, and it is rounded once to the currency's minor units (0 for JPY, 3 for KWD, 2 for
    /// ZAR). Nothing after this point is a binary float, and nothing rounds to a hardcoded two
    /// places.
    static func amountValue(from text: String, currencyCode: String) -> Decimal? {
        guard let normalised = CurrencyPrecision.normalisedDecimalText(text),
              let parsed = Decimal(string: normalised, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        var value = parsed
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, ISO4217.minorUnit(for: currencyCode) ?? 2, .plain)
        return rounded
    }

    /// The rounded amount as the plain text `DecimalAmount` takes.
    static func canonicalAmountText(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    /// The key `IncomeView` writes the app's primary currency under.
    static let primaryCurrencyKey = "primaryCurrencyCode"

    @MainActor
    static func openStore() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self
        )
    }
}

// MARK: - The source as Siri sees it

/// One income source, named the way the person named it.
struct IncomeSourceEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Income source")
    static let defaultQuery = IncomeSourceQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

/// Reads the app's own sources, so Siri offers exactly the sources the income screen shows, and
/// offers the single one as the default when there is only one.
struct IncomeSourceQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [IncomeSourceEntity] {
        try await MainActor.run {
            try Self.active().filter { identifiers.contains($0.id) }
        }
    }

    func suggestedEntities() async throws -> [IncomeSourceEntity] {
        try await MainActor.run { try Self.active() }
    }

    func defaultResult() async -> IncomeSourceEntity? {
        await MainActor.run {
            guard let active = try? Self.active(), active.count == 1 else { return nil }
            return active[0]
        }
    }

    @MainActor
    private static func active() throws -> [IncomeSourceEntity] {
        let container = try AddExpectedIncomeIntent.openStore()
        return try IncomeManagement.sources(in: container.mainContext)
            .filter { !$0.isEnded }
            .map { IncomeSourceEntity(id: $0.id, name: $0.name) }
    }
}

// MARK: - What can stop it

enum AddExpectedIncomeError: Error, CustomLocalizedStringResourceConvertible {
    case amountNotPositive
    case amountUnreadable
    case dateUnreadable
    case storeUnavailable
    case sourceNotFound
    case sourceRequired([String])

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .amountNotPositive:
            return "The amount has to be more than zero."
        case .amountUnreadable:
            return "The amount could not be read as a number, so nothing was added."
        case .dateUnreadable:
            return "That date could not be read."
        case .storeUnavailable:
            return "The account's store could not be opened, so nothing was added."
        case .sourceNotFound:
            return "That income source is no longer active, so nothing was added."
        case .sourceRequired(let names):
            return "There is more than one income source. Say which one: \(names.joined(separator: ", "))."
        }
    }
}

// MARK: - Siri's phrase

/// The phrases Siri listens for. Every phrase has to name the app, which is how the system knows
/// which app an utterance belongs to.
struct AccountAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddExpectedIncomeIntent(),
            phrases: [
                "Add expected income in \(.applicationName)",
                "Add this expected income in \(.applicationName)"
            ],
            shortTitle: "Add expected income",
            systemImageName: "banknote"
        )
        AppShortcut(
            intent: AddCommitmentIntent(),
            phrases: ["Add a commitment in \(.applicationName)"],
            shortTitle: "Add commitment",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: MarkCommitmentPaidIntent(),
            phrases: ["Mark paid in \(.applicationName)"],
            shortTitle: "Mark paid",
            systemImageName: "checkmark.circle"
        )
    }
}
