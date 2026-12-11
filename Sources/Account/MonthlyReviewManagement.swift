import Foundation
import SwiftData

// FIN-10 (issue #85): writing the user's explanations and freezing the review at completion. Reading
// is the engine's job; this file owns the two writes the review has, and it refuses both when the
// period is history.

enum MonthlyReviewError: Error, Equatable {
    /// The period is completed, so its review is history. Corrections go through the amendment flow.
    case completedPeriodIsFrozen
    case encodingFailed
}

@MainActor
enum MonthlyReviewManagement {
    /// The calendar identity the review belongs to. Phase 1 has one calendar, the same one the
    /// working account and its snapshots use.
    static let calendarIdentity = "primary"

    static func lineageKey(for period: AccountingPeriod) -> String {
        WorkingAccountRecord.makePeriodLineageKey(
            calendarIdentity: calendarIdentity,
            startDateISO: period.startDate.iso8601,
            endDateISO: period.endDate.iso8601
        )
    }

    /// What the user has written about this period's lines, keyed by line key. An absent key is a line
    /// they have not explained, which is not the same as one they explained with nothing.
    static func explanations(period: AccountingPeriod, in context: ModelContext) throws -> [String: String] {
        let lineage = lineageKey(for: period)
        let records = try context.fetch(FetchDescriptor<ReviewExplanationRecord>(
            predicate: #Predicate { $0.periodLineageKey == lineage }
        ))
        return Dictionary(uniqueKeysWithValues: records.map { ($0.lineKey, $0.explanationText) })
    }

    /// Writes, replaces or clears one line's explanation. Blank text clears it: an empty box is the
    /// user leaving the variance unexplained, and that is kept as no explanation rather than "".
    static func setExplanation(
        _ text: String?,
        forLineKey lineKey: String,
        period: AccountingPeriod,
        in context: ModelContext,
        now: Date = .now
    ) throws {
        guard try !IncomeManagement.isCompleted(period, in: context) else {
            throw MonthlyReviewError.completedPeriodIsFrozen
        }
        let lineage = lineageKey(for: period)
        let explanationKey = "\(lineage)|\(lineKey)"
        let existing = try context.fetch(FetchDescriptor<ReviewExplanationRecord>(
            predicate: #Predicate { $0.explanationKey == explanationKey }
        )).first

        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try context.transaction {
            if trimmed.isEmpty {
                if let existing {
                    context.delete(existing)
                }
                return
            }
            if let existing {
                existing.explanationText = trimmed
                existing.updatedAt = now
                return
            }
            context.insert(ReviewExplanationRecord(
                periodLineageKey: lineage,
                periodStartISO: period.startDate.iso8601,
                periodEndISO: period.endDate.iso8601,
                lineKey: lineKey,
                explanationText: trimmed,
                createdAt: now,
                updatedAt: now
            ))
        }
    }

    /// The review as it is frozen into a completed period. Encoding happens before the completion
    /// transaction opens, because a throw inside that transaction does not roll back on this platform.
    static func payloadJSON(for review: MonthlyReview) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(MonthlyReviewPayloadV1(review: review))
        guard let json = String(data: data, encoding: .utf8) else {
            throw MonthlyReviewError.encodingFailed
        }
        return json
    }

    /// The record completion inserts, built but not yet inserted so the caller owns the transaction.
    static func frozenRecord(
        payloadJSON: String,
        snapshotID: UUID,
        period: AccountingPeriod,
        completedAt: Date
    ) -> CompletedReviewRecord {
        CompletedReviewRecord(
            snapshotID: snapshotID,
            periodLineageKey: lineageKey(for: period),
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            completedAt: completedAt,
            payloadJSON: payloadJSON
        )
    }

    /// The frozen review of one completed snapshot, decoded. Nil when the snapshot carries none,
    /// which is what a snapshot completed before FIN-10 carries.
    static func frozenReview(snapshotID: UUID, in context: ModelContext) throws -> MonthlyReviewPayloadV1? {
        let records = try context.fetch(FetchDescriptor<CompletedReviewRecord>(
            predicate: #Predicate { $0.snapshotID == snapshotID }
        ))
        guard let record = records.first else { return nil }
        guard let data = record.payloadJSON.data(using: .utf8) else { return nil }
        return try JSONDecoder().decode(MonthlyReviewPayloadV1.self, from: data)
    }
}
