import Foundation
import SwiftData

/// What the rollover store refuses, and why. Each case is a fact the screen states in words rather
/// than an error it hides: a balance does not appear in a period that has already been completed, and
/// it does not disappear from one either.
enum RolloverManagementError: Error, Equatable {
    /// No event with that identifier belongs to the period it was asked about.
    case eventNotFound
    /// The period the balance would carry into, or did carry into, is closed. Its figures are history.
    case targetPeriodIsCompleted
}

/// FIN-12 (issue #87): where the rollover rules and carried balances are read and written.
///
/// Three rules run through it.
/// - Nothing carries without a rule and a confirmation. The rule is a stored choice per category,
///   and a carried balance is a `RolloverEventRecord` written only when the person confirms it at
///   the start of the period it carries into. Completing a period writes nothing here.
/// - A carried amount is a record of what happened. It is not edited before it is confirmed and not
///   rewritten afterwards.
/// - A completed budget is history. Nothing in this file touches a budget, an allocation or a
///   completed snapshot.
@MainActor
enum RolloverManagement {
    /// The categories that have a rule, split by whether this build can read it. An unreadable rule
    /// is reported, never read as reset: a category the user set to carry must not quietly stop
    /// carrying because a newer build wrote a value this one does not know.
    struct RuleSet: Equatable {
        var rules: [UUID: RolloverRule]
        var unreadable: Set<UUID>
    }

    static func ruleSet(in context: ModelContext) throws -> RuleSet {
        var rules: [UUID: RolloverRule] = [:]
        var unreadable: Set<UUID> = []
        for record in try context.fetch(FetchDescriptor<RolloverRuleRecord>()) {
            if let rule = record.rule {
                rules[record.categoryID] = rule
            } else {
                unreadable.insert(record.categoryID)
            }
        }
        return RuleSet(rules: rules, unreadable: unreadable)
    }

    /// Sets one category's rule, replacing the one it had. One rule per category.
    static func setRule(
        _ rule: RolloverRule,
        for categoryID: UUID,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        let target = categoryID
        let existing = try context.fetch(FetchDescriptor<RolloverRuleRecord>(
            predicate: #Predicate { $0.categoryID == target }
        ))
        if let record = existing.first {
            record.ruleRawValue = rule.rawValue
            record.updatedAt = now
        } else {
            context.insert(RolloverRuleRecord(categoryID: categoryID, rule: rule, updatedAt: now))
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: Carrying

    /// What would carry into `nextPeriod` from the period before it, under the stored rules. Nothing
    /// is written. The source period must have a completed budget; the engine says so per category
    /// otherwise.
    static func plan(
        into nextPeriod: AccountingPeriod,
        accountingDay: Int,
        today: CivilDate,
        in context: ModelContext
    ) throws -> RolloverPlan {
        let source = try AccountingCalendarEngine.previousPeriod(before: nextPeriod, accountingDay: accountingDay)
        let report = try BudgetVersusActualEngine.report(period: source, today: today, in: context)
        return try BudgetRolloverEngine.plan(
            from: report,
            sourcePeriod: source,
            to: nextPeriod,
            accountingDay: accountingDay,
            rules: try ruleSet(in: context).rules
        )
    }

    /// The balances already carried into the period starting `toPeriodStartISO`.
    static func events(
        intoPeriodStarting toPeriodStartISO: String,
        in context: ModelContext
    ) throws -> [RolloverEventRecord] {
        let target = toPeriodStartISO
        return try context.fetch(FetchDescriptor<RolloverEventRecord>(
            predicate: #Predicate { $0.toPeriodStartISO == target },
            sortBy: [SortDescriptor(\.createdAt)]
        ))
    }

    /// The part of a plan that has not been confirmed yet: a carry with no event for the same
    /// category, currency and pair of periods. Confirming twice is therefore the same as confirming
    /// once.
    static func pendingCarries(of plan: RolloverPlan, in context: ModelContext) throws -> [RolloverCarry] {
        let existing = try events(intoPeriodStarting: plan.toPeriodStartISO, in: context)
        return plan.carries.filter { carry in
            !existing.contains { event in
                event.categoryID == carry.categoryID
                    && event.currencyCode == carry.currencyCode
                    && event.fromPeriodStartISO == carry.fromPeriodStartISO
            }
        }
    }

    /// Writes one event per pending carry, in one save, and returns how many it wrote. A failure
    /// leaves the store as it was. The amounts are the plan's own, in the canonical form the rest of
    /// the store reads.
    @discardableResult
    static func confirm(
        _ plan: RolloverPlan,
        in context: ModelContext,
        now: Date = .now
    ) throws -> Int {
        let targetStart = plan.toPeriodStartISO
        let targetBudget = try context.fetch(FetchDescriptor<BudgetRecord>(
            predicate: #Predicate { $0.periodStartISO == targetStart }
        )).first
        guard targetBudget?.isCompleted != true else { throw RolloverManagementError.targetPeriodIsCompleted }
        if let target = period(startISO: plan.toPeriodStartISO, endISO: plan.toPeriodEndISO),
           try IncomeManagement.isCompleted(target, in: context) {
            throw RolloverManagementError.targetPeriodIsCompleted
        }
        let pending = try pendingCarries(of: plan, in: context)
        guard !pending.isEmpty else { return 0 }
        let prepared = try pending.map { carry in
            (carry, try canonicalText(for: carry.amount, currencyCode: carry.currencyCode))
        }
        for (carry, canonical) in prepared {
            context.insert(RolloverEventRecord(
                categoryID: carry.categoryID,
                fromPeriodStartISO: carry.fromPeriodStartISO,
                toPeriodStartISO: carry.toPeriodStartISO,
                amountCanonical: canonical,
                currencyCode: carry.currencyCode,
                createdAt: now
            ))
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return pending.count
    }

    /// Whether a period is closed: a completed budget or a completed monthly account both close it,
    /// because either one makes the period's figures history.
    static func isClosed(_ period: AccountingPeriod, in context: ModelContext) throws -> Bool {
        if try BudgetManagement.budget(for: period, in: context)?.isCompleted == true { return true }
        return try IncomeManagement.isCompleted(period, in: context)
    }

    /// Removes a confirmed carry while the period it carried into is still open, so that period's
    /// figures are recomputed without it. A closed period refuses: its figures have been read and
    /// completed, and a balance cannot leave it afterwards. The event is removed, never edited in
    /// place, so what was carried stays visible for as long as it exists.
    static func remove(
        eventID: UUID,
        from targetPeriod: AccountingPeriod,
        in context: ModelContext
    ) throws {
        let target = eventID
        let event = try context.fetch(FetchDescriptor<RolloverEventRecord>(
            predicate: #Predicate { $0.id == target }
        )).first
        guard let event, event.toPeriodStartISO == targetPeriod.startDate.iso8601 else {
            throw RolloverManagementError.eventNotFound
        }
        guard try !isClosed(targetPeriod, in: context) else {
            throw RolloverManagementError.targetPeriodIsCompleted
        }
        context.delete(event)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// A carried balance beside what the period it came from now says its closing balance is. A
    /// difference means the source moved after the carry was confirmed: the screen states it and
    /// offers to carry the new figure, and the stored event is not rewritten on its own.
    struct CarriedIn: Equatable, Identifiable {
        var eventID: UUID
        var categoryID: UUID
        var name: String
        var currencyCode: String
        /// What was carried into this period, as stored.
        var carried: Decimal
        /// What the source period's closing balance is now, nil when it no longer has one.
        var sourceClosing: Decimal?
        var fromPeriodStartISO: String

        /// Whether the carried figure still equals the closing balance it came from.
        var matchesSource: Bool { sourceClosing == carried }

        var id: UUID { eventID }
    }

    static func carriedIn(
        events: [RolloverEventRecord],
        sourceReport: BudgetVersusActual,
        categoryNames: [UUID: String]
    ) -> [CarriedIn] {
        events.compactMap { event in
            guard let amount = event.amount?.decimalValue else { return nil }
            let line = sourceReport.categories.first {
                $0.categoryID == event.categoryID && $0.currencyCode == event.currencyCode
            }
            return CarriedIn(
                eventID: event.id,
                categoryID: event.categoryID,
                name: line?.name ?? categoryNames[event.categoryID] ?? "Deleted category",
                currencyCode: event.currencyCode,
                carried: amount,
                sourceClosing: line?.remaining,
                fromPeriodStartISO: event.fromPeriodStartISO
            )
        }
    }

    /// The period a stored pair of dates describes, nil when either date cannot be read.
    static func period(startISO: String, endISO: String) -> AccountingPeriod? {
        guard let start = try? CivilDate(iso8601: startISO),
              let end = try? CivilDate(iso8601: endISO) else { return nil }
        return try? AccountingPeriod(startDate: start, endDate: end)
    }

    /// The stored form of a signed amount, normalized the way every other amount in the store is.
    static func canonicalText(for amount: Decimal, currencyCode: String) throws -> String {
        try DecimalAmount(
            value: NSDecimalNumber(decimal: amount).stringValue,
            currencyCode: currencyCode
        ).canonicalValue
    }

    // MARK: Figures

    /// One category's line for a period: what came in, what was planned, what was spent and what is
    /// left.
    struct Figures: Equatable, Identifiable {
        var categoryID: UUID
        var name: String
        var currencyCode: String
        /// The balance carried in, nil when nothing was carried.
        var opening: Decimal?
        /// The period's own allocation, nil when nothing is planned for the category.
        var planned: Decimal?
        var actual: Decimal
        /// Opening plus allocation less actual, nil when there is neither an opening balance nor a
        /// plan, because a figure with nothing behind it is not a number (rule 4.4).
        var closing: Decimal?
        /// The event the opening balance comes from, for the source period it names.
        var fromPeriodStartISO: String?

        var id: String { "\(categoryID.uuidString)-\(currencyCode)" }
    }

    static func closing(opening: Decimal?, planned: Decimal?, actual: Decimal) -> Decimal? {
        guard opening != nil || planned != nil else { return nil }
        return (opening ?? 0) + (planned ?? 0) - actual
    }

    /// Opening balance, new allocation, actual spending and closing balance for every category the
    /// period has a plan, a record or a carried balance for. Rows are in category-name order.
    static func figures(
        for report: BudgetVersusActual,
        events: [RolloverEventRecord],
        categoryNames: [UUID: String]
    ) -> [Figures] {
        var rows: [String: Figures] = [:]
        for line in report.categories {
            let row = Figures(
                categoryID: line.categoryID,
                name: line.name,
                currencyCode: line.currencyCode,
                opening: nil,
                planned: line.planned,
                actual: line.actual,
                closing: nil,
                fromPeriodStartISO: nil
            )
            rows[row.id] = row
        }
        for event in events {
            guard let amount = event.amount?.decimalValue else { continue }
            let key = "\(event.categoryID.uuidString)-\(event.currencyCode)"
            var row = rows[key] ?? Figures(
                categoryID: event.categoryID,
                name: categoryNames[event.categoryID] ?? "Unnamed category",
                currencyCode: event.currencyCode,
                opening: nil,
                planned: nil,
                actual: 0,
                closing: nil,
                fromPeriodStartISO: nil
            )
            row.opening = (row.opening ?? 0) + amount
            row.fromPeriodStartISO = event.fromPeriodStartISO
            rows[key] = row
        }
        return rows.values
            .map { row -> Figures in
                var row = row
                row.closing = closing(opening: row.opening, planned: row.planned, actual: row.actual)
                return row
            }
            .sorted {
                if $0.name != $1.name { return $0.name < $1.name }
                if $0.currencyCode != $1.currencyCode { return $0.currencyCode < $1.currencyCode }
                return $0.categoryID.uuidString < $1.categoryID.uuidString
            }
    }
}
