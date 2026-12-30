import Foundation
import SwiftData

/// The outcome of one widget quick action (AC-052). Either the action applied, or the
/// underlying record no longer allowed it and nothing changed. The outcome feeds the
/// intent's user-facing answer, so it carries no internals.
enum WidgetQuickActionOutcome: Equatable, Sendable {
    case applied(action: WidgetQuickAction, commitmentName: String)
    case unavailable(reason: String)
}

/// Applies widget quick actions against the authoritative store (AC-052). The widget row
/// is a hint from the last published snapshot; this performer always re-reads the real
/// records, so an action based on a stale row fails safely and changes nothing. Either
/// way it republishes the snapshot, so the widget reflects the true state afterwards
/// ("fails safely, refreshes the widget state"). Completed accounts are never touched:
/// the underlying operations reconcile only in-progress accounts.
enum WidgetQuickActionPerformer {
    @MainActor
    static func perform(
        _ action: WidgetQuickAction,
        commitmentID: UUID?,
        accountingDay: Int,
        in context: ModelContext,
        today: CivilDate = CivilDate.today(),
        snapshotStore: SharedSnapshotStore = SharedSnapshotStore()
    ) -> WidgetQuickActionOutcome {
        let outcome: WidgetQuickActionOutcome
        if let commitmentID {
            do {
                switch action {
                case .pause:
                    try CommitmentManagement.pauseCommitment(id: commitmentID, from: today, in: context)
                case .resume:
                    try CommitmentManagement.resumeCommitment(id: commitmentID, on: today, in: context)
                }
                // Persist deterministically: the intent's process is short-lived, so
                // autosave timing is not relied on.
                try context.save()
                let name = (try? context.fetch(FetchDescriptor<CommitmentRecord>(
                    predicate: #Predicate { $0.id == commitmentID }
                )))?.first?.name
                outcome = .applied(action: action, commitmentName: name ?? "Commitment")
            } catch let error as CommitmentManagementError {
                outcome = .unavailable(reason: error.widgetQuickActionReason)
            } catch {
                outcome = .unavailable(reason: String(localized: "The action could not be completed. Nothing changed."))
            }
        } else {
            // A row from before quick actions existed carries no identity.
            outcome = .unavailable(reason: String(localized: "This widget is out of date. Its state has been refreshed."))
        }
        SharedSnapshotPublisher.publish(in: context, accountingDay: accountingDay, store: snapshotStore)
        return outcome
    }
}

extension CommitmentManagementError {
    /// The plain reason a widget quick action did not apply (AC-052's stale or conflicting
    /// action). Every one names the refresh so the user is not left with a dead button.
    var widgetQuickActionReason: String {
        switch self {
        case .commitmentNotFound:
            return String(localized: "This commitment no longer exists. The widget has been refreshed.")
        case .notARecurringCommitment:
            return String(localized: "It is no longer a recurring commitment. The widget has been refreshed.")
        case .commitmentEnded:
            return String(localized: "This commitment has ended. The widget has been refreshed.")
        case .commitmentAlreadyPaused:
            return String(localized: "It is already paused. The widget has been refreshed.")
        case .commitmentNotPaused:
            return String(localized: "It is not paused. The widget has been refreshed.")
        default:
            return String(localized: "The action no longer applies. The widget has been refreshed.")
        }
    }
}
