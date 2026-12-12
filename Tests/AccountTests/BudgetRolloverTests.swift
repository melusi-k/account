import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-12 (issue #87): rollover. One test per acceptance criterion, plus the boundary and sign cases
/// the issue names, each written to fail if the rule it states stops holding.
@MainActor
struct BudgetRolloverTests {
    // MARK: Fixtures

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(containing iso8601: String, accountingDay: Int = 1) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: accountingDay)
    }

    private func line(
        categoryID: UUID = UUID(),
        name: String,
        currencyCode: String = "ZAR",
        planned: String?,
        actual: String
    ) throws -> CategoryPlanVersusActual {
        let plannedValue = planned.flatMap { Decimal(string: $0) }
        let actualValue = Decimal(string: actual) ?? 0
        let remaining = plannedValue.map { $0 - actualValue }
        let overPlan = plannedValue.flatMap { actualValue > $0 ? actualValue - $0 : nil }
        return CategoryPlanVersusActual(
            categoryID: categoryID,
            name: name,
            currencyCode: currencyCode,
            planned: plannedValue,
            actual: actualValue,
            hasRecordedMovements: actualValue != 0,
            remaining: remaining,
            overPlan: overPlan,
            state: plannedValue == nil
                ? .recordedWithoutPlan
                : (actualValue == 0 ? .plannedWithoutRecord : .plannedAndRecorded)
        )
    }

    /// A report for one period, with every figure this suite does not vary held at "nothing to say".
    private func report(
        for period: AccountingPeriod,
        isBudgetCompleted: Bool = true,
        categories: [CategoryPlanVersusActual]
    ) -> BudgetVersusActual {
        BudgetVersusActual(
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            hasBudget: true,
            isBudgetCompleted: isBudgetCompleted,
            plannedIncome: [:],
            plannedIncomeIsComplete: true,
            receivedIncome: [:],
            receivedIncomeIsComplete: true,
            incomeDifference: [:],
            committedObligations: [:],
            paidAgainstCommitments: [:],
            paidAgainstCommitmentsIsComplete: true,
            outstandingCommitments: [:],
            outstandingCommitmentsIsComplete: true,
            categories: categories,
            gaps: []
        )
    }

    // MARK: Reset is the default

    /// AC: "Rollover behaviour is explicit and configurable" and "No amount carries forward without
    /// a visible rule/event". With no decision recorded, nothing crosses, and every line says why.
    @Test func theDefaultRuleCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1
        )

        #expect(plan.carriesNothing)
        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .resetRule)
        #expect(skip.categoryID == housing.categoryID)
    }

    // MARK: Both signs

    /// AC: "Positive and negative balances are tested." Money planned and not spent carries as a
    /// positive amount.
    @Test func aPositiveClosingBalanceCarries() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        let carry = try #require(plan.carries.first)
        #expect(carry.amount == 2500)
        #expect(carry.currencyCode == "ZAR")
        #expect(carry.categoryID == housing.categoryID)
        #expect(plan.skips.isEmpty)
    }

    /// AC: "Positive and negative balances are tested." Spending beyond the plan carries as a
    /// negative amount: it is a fact about the period, not an error and not a zero.
    @Test func aNegativeClosingBalanceCarries() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let groceries = try line(name: "Groceries", planned: "4000", actual: "4620.50")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [groceries]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        let carry = try #require(plan.carries.first)
        #expect(carry.amount == (Decimal(string: "-620.5") ?? 0))
    }

    /// A line that landed exactly on its plan carries nothing: a zero event would claim a rollover
    /// happened when no money moved.
    @Test func anExactMatchCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "12000")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .zeroBalance)
    }

    // MARK: Per-category choice

    /// AC: "Rollover behaviour is explicit and configurable." A per-category decision beats the
    /// default in both directions: carrying chosen over a reset default, and reset chosen over a
    /// carry default.
    @Test func perCategoryChoicesOverrideTheDefaultBothWays() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let travel = try line(name: "Travel", planned: "3000", actual: "1200")

        let overResetDefault = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing, travel]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .reset,
            rules: [housing.categoryID: .carry]
        )
        #expect(overResetDefault.carries.map(\.categoryID) == [housing.categoryID])
        #expect(overResetDefault.skips.map(\.categoryID) == [travel.categoryID])
        #expect(overResetDefault.skips.first?.reason == .resetRule)

        let overCarryDefault = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing, travel]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry,
            rules: [travel.categoryID: .reset]
        )
        #expect(overCarryDefault.carries.map(\.categoryID) == [housing.categoryID])
        #expect(overCarryDefault.skips.map(\.categoryID) == [travel.categoryID])
        #expect(overCarryDefault.skips.first?.reason == .resetRule)
    }

    // MARK: No plan, no balance

    /// A category with recorded spending and no allocation has no balance to compare against. It is
    /// skipped with the reason stated, never treated as a plan of zero.
    @Test func aCategoryWithNoAllocationCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let gifts = try line(name: "Gifts", planned: nil, actual: "850")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [gifts]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .noAllocation)
    }

    /// Carrying out of a period that has not closed would move a figure that can still change. The
    /// rule is carry, and it still carries nothing until the budget is completed.
    @Test func anOpenPeriodCarriesNothing() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, isBudgetCompleted: false, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.isEmpty)
        let skip = try #require(plan.skips.first)
        #expect(skip.reason == .periodNotCompleted)
    }

    // MARK: Currency and period boundaries

    /// AC: "Currency and period boundaries are respected." One category planned in two currencies
    /// carries two amounts, each in its own currency: nothing is converted or netted here.
    @Test func currenciesCarrySeparately() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let categoryID = UUID()
        let rands = try line(categoryID: categoryID, name: "Housing", currencyCode: "ZAR", planned: "12000", actual: "9500")
        let dollars = try line(categoryID: categoryID, name: "Housing", currencyCode: "USD", planned: "800", actual: "900")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [rands, dollars]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.count == 2)
        #expect(plan.carry(categoryID: categoryID, currencyCode: "ZAR")?.amount == 2500)
        #expect(plan.carry(categoryID: categoryID, currencyCode: "USD")?.amount == -100)
    }

    /// The carry records the period it came from and the period it goes to, so the amount is always
    /// traceable to its source.
    @Test func aCarryRecordsBothPeriods() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")
        let plan = try BudgetRolloverEngine.plan(
            from: report(for: january, categories: [housing]),
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        let carry = try #require(plan.carries.first)
        #expect(carry.fromPeriodStartISO == "2026-01-01")
        #expect(carry.toPeriodStartISO == "2026-02-01")
        #expect(plan.fromPeriodStartISO == "2026-01-01")
        #expect(plan.fromPeriodEndISO == "2026-01-31")
        #expect(plan.toPeriodEndISO == "2026-02-28")
    }

    /// A balance moves one period forward along the calendar, never across a gap.
    @Test func theNextPeriodMustFollowTheClosedOne() throws {
        let january = try period(containing: "2026-01-15")
        let march = try period(containing: "2026-03-15")
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")

        #expect(throws: RolloverError.periodsAreNotConsecutive) {
            _ = try BudgetRolloverEngine.plan(
                from: report(for: january, categories: [housing]),
                sourcePeriod: january,
                to: march,
                accountingDay: 1,
                defaultRule: .carry
            )
        }
    }

    /// A report from another period is refused rather than planned against: the amounts would
    /// otherwise be attributed to the wrong period.
    @Test func aReportForAnotherPeriodIsRefused() throws {
        let january = try period(containing: "2026-01-15")
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let march = try period(containing: "2026-03-15")
        let housing = try line(name: "Housing", planned: "12000", actual: "9500")

        #expect(throws: RolloverError.reportDoesNotMatchPeriod) {
            _ = try BudgetRolloverEngine.plan(
                from: report(for: march, categories: [housing]),
                sourcePeriod: january,
                to: february,
                accountingDay: 1,
                defaultRule: .carry
            )
        }
    }

    // MARK: The closed period does not change

    /// AC: "Historical budgets remain unchanged and traceable." Planning against a completed period
    /// reads it and changes nothing: the budget stays completed, its allocations keep their amounts
    /// and timestamps, and the plan can be produced again with the same result.
    @Test func planningLeavesTheCompletedBudgetUntouched() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let january = try period(containing: "2026-01-15")
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let housing = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: context))

        let budget = try BudgetManagement.openBudget(period: january, in: context)
        try BudgetManagement.setAllocation(
            budgetID: budget.id,
            categoryID: housing.id,
            amount: try amount("12000"),
            in: context
        )
        var draft = TransactionDraft()
        draft.kind = .expense
        draft.amount = try amount("9500")
        draft.date = try date("2026-01-02")
        draft.descriptionText = "Rent"
        draft.categoryID = housing.id
        _ = try TransactionManagement.create(draft, accountingDay: 1, in: context)
        try BudgetManagement.markCompleted(id: budget.id, in: context)

        let amountsBefore = try BudgetManagement.allocations(forBudgetID: budget.id, in: context)
            .map { "\($0.id)|\($0.amountCanonical)|\($0.updatedAt.timeIntervalSince1970)" }
        let budgetBefore = try #require(try BudgetManagement.budget(id: budget.id, in: context))
        let statusBefore = budgetBefore.statusRawValue
        let completedAtBefore = budgetBefore.completedAt

        let closed = try BudgetVersusActualEngine.report(
            period: january,
            today: try date("2026-02-01"),
            in: context
        )
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)
        let plan = try BudgetRolloverEngine.plan(
            from: closed,
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )

        #expect(plan.carries.first?.amount == 2500)

        // The same period planned again gives the same answer: nothing about the first plan changed
        // the records it read.
        let again = try BudgetRolloverEngine.plan(
            from: closed,
            sourcePeriod: january,
            to: february,
            accountingDay: 1,
            defaultRule: .carry
        )
        #expect(again == plan)

        let amountsAfter = try BudgetManagement.allocations(forBudgetID: budget.id, in: context)
            .map { "\($0.id)|\($0.amountCanonical)|\($0.updatedAt.timeIntervalSince1970)" }
        #expect(amountsAfter == amountsBefore)
        let reloaded = try #require(try BudgetManagement.budget(id: budget.id, in: context))
        #expect(reloaded.statusRawValue == statusBefore)
        #expect(reloaded.completedAt == completedAtBefore)
    }
}

/// FIN-12 (issue #87): the rollover event record, and the promise that adding it does not cost a
/// store written by the build that shipped version 8.
///
/// Two things are tested here. A store written at version 8 opens through the current plan with its
/// records intact, which is what a lightweight stage has to mean. And a carried balance is stored
/// and read back with its sign and its currency, because a rollover that cannot be read is not a
/// rollover the user can see.
@MainActor
struct RolloverEventPersistenceTests {
    private func temporaryStoreURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "rollover-store-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "default.store")
    }

    /// Writes a store the way the build that shipped version 8 would have, with one savings goal in
    /// it, and returns the URL.
    private func writeVersionEightStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV8.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)
        context.insert(AccountSchemaV8.SavingsGoalRecord(
            name: "Holiday fund",
            targetAmountCanonical: "5000",
            currencyCode: "ZAR"
        ))
        try context.save()
    }

    /// AC-5 needs the store to survive the stage at all. A version 8 store opens through the current
    /// plan with its goal still readable.
    @Test func aVersionEightStoreOpensAtTheCurrentVersionWithItsRecordsIntact() throws {
        let storeURL = try temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }

        try writeVersionEightStore(at: storeURL)
        let before = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let beforeHashes = try #require(before["NSStoreModelVersionHashes"] as? [String: Data])
        #expect(beforeHashes["SavingsGoalRecord"] != nil, "the fixture is a version 8 store")

        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = container.mainContext

        let goals = try context.fetch(FetchDescriptor<SavingsGoalRecord>())
        #expect(goals.count == 1)
        #expect(goals.first?.name == "Holiday fund")
        #expect(goals.first?.targetAmountCanonical == "5000")
    }

    /// A carried balance keeps its sign and its currency, and names both periods it belongs to.
    @Test func aCarriedBalanceStoresItsSignCurrencyAndPeriods() throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        let context = container.mainContext
        let categoryID = UUID()

        context.insert(RolloverEventRecord(
            categoryID: categoryID,
            fromPeriodStartISO: "2026-01-01",
            toPeriodStartISO: "2026-02-01",
            amountCanonical: "-620.5",
            currencyCode: "ZAR"
        ))
        context.insert(RolloverEventRecord(
            categoryID: categoryID,
            fromPeriodStartISO: "2026-01-01",
            toPeriodStartISO: "2026-02-01",
            amountCanonical: "2500",
            currencyCode: "USD"
        ))
        try context.save()

        let stored = try context.fetch(FetchDescriptor<RolloverEventRecord>())
        #expect(stored.count == 2)

        let overdrawn = try #require(stored.first { $0.currencyCode == "ZAR" })
        #expect(overdrawn.amount?.decimalValue == (Decimal(string: "-620.5") ?? 0))
        #expect(overdrawn.fromPeriodStartISO == "2026-01-01")
        #expect(overdrawn.toPeriodStartISO == "2026-02-01")

        let unspent = try #require(stored.first { $0.currencyCode == "USD" })
        #expect(unspent.amount?.decimalValue == 2500)
    }
}

/// FIN-12 (issue #87): a carried balance survives a backup.
///
/// Without this the archive would restore every budget and silently lose the rollovers that explain
/// where a period's opening balance came from, which is the gap FIN-11 had with the savings goal. A
/// file that keeps the plan and drops the record of what crossed into it is silent data loss in the
/// one file whose whole job is to be restorable.
@MainActor
struct RolloverArchiveTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "fin12-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @Test func aCarriedBalanceSurvivesAnArchiveRoundTrip() throws {
        let source = try makeContext()
        let target = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        let categoryID = UUID()
        source.insert(RolloverEventRecord(
            categoryID: categoryID,
            fromPeriodStartISO: "2026-01-01",
            toPeriodStartISO: "2026-02-01",
            amountCanonical: "-620.5",
            currencyCode: "ZAR",
            createdAt: t0
        ))
        try source.save()

        let payload = try ArchiveExporter.export(from: source, defaults: sourceDefaults, appVersion: "test", now: t0)
        #expect(payload.rolloverEvents?.count == 1, "the archive carries the carried balance")

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let restored = try target.fetch(FetchDescriptor<RolloverEventRecord>())
        #expect(restored.count == 1)
        let event = try #require(restored.first)
        #expect(event.categoryID == categoryID)
        #expect(event.amount?.decimalValue == (Decimal(string: "-620.5") ?? 0))
        #expect(event.currencyCode == "ZAR")
        #expect(event.fromPeriodStartISO == "2026-01-01")
        #expect(event.toPeriodStartISO == "2026-02-01")
    }
}
