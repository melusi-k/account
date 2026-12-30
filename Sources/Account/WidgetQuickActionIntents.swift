import AppIntents
import Foundation

#if !WIDGET_EXTENSION
import SwiftData
import WidgetKit
#endif

/// The AC-052 widget quick actions. This file is compiled into the app and the widget
/// extension: the extension needs the intent types for `Button(intent:)`, but the system
/// performs an interactive widget's App Intents in the app's process. The work therefore
/// lives behind `#if !WIDGET_EXTENSION`; the extension's copy is inert and never runs
/// against any store.
///
/// Action set and confirmation (the AC-052 design gates): pause and resume only. Both are
/// reversible, neither touches completed history, and neither has a confirmation step in
/// the app, so no required confirmation is bypassed. Every action re-reads the
/// authoritative store and republishes the snapshot afterwards, so a stale row fails
/// safely and the widget refreshes itself.
struct PauseCommitmentIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause commitment"
    static let description: IntentDescription = "Pauses a recurring commitment from today until it is resumed. Its occurrences are skipped while paused; completed accounts never change."

    @Parameter(title: "Commitment ID")
    var commitmentID: String

    init() {
        commitmentID = ""
    }

    init(entry: SharedSnapshotEntry) {
        commitmentID = entry.commitmentID?.uuidString ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        return .result()
        #else
        let outcome = WidgetQuickActionPerformer.runFromIntent(.pause, commitmentIDString: commitmentID)
        WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        // The person's answer, in one shape: that it applied, or why it did not. A quick action that
        // could not reach the store used to say nothing at all, which reads as a button that did
        // nothing rather than as a store that would not open.
        return .result(dialog: IntentDialog(stringLiteral: WidgetQuickActionPerformer.message(for: outcome)))
        #endif
    }
}

struct ResumeCommitmentIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume commitment"
    static let description: IntentDescription = "Resumes a paused recurring commitment from today. Its occurrences are due again from today on."

    @Parameter(title: "Commitment ID")
    var commitmentID: String

    init() {
        commitmentID = ""
    }

    init(entry: SharedSnapshotEntry) {
        commitmentID = entry.commitmentID?.uuidString ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        return .result()
        #else
        let outcome = WidgetQuickActionPerformer.runFromIntent(.resume, commitmentIDString: commitmentID)
        WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        return .result(dialog: IntentDialog(stringLiteral: WidgetQuickActionPerformer.message(for: outcome)))
        #endif
    }
}

#if !WIDGET_EXTENSION
extension WidgetQuickActionPerformer {
    /// What an intent says when the store it needs will not open.
    ///
    /// Named once so the intent, the test and any later surface cannot drift apart.
    static let storeUnavailableReason = String(
        localized: "The app's store could not be opened, so nothing was changed. Open the app and try again."
    )

    /// The intent-facing entry point: opens the app's store exactly as the app does and
    /// applies the action against it. A store that will not open is reported in the same
    /// outcome vocabulary as every other quick action, so the intent can tell the person
    /// instead of returning as if the action had worked.
    ///
    /// #386 fixed this shape on the Watch refresh: a handler that opened its own container with
    /// `try?` and returned when that failed did nothing and said nothing, and the last snapshot
    /// stayed on screen as if the request had worked. The quick actions had the same shape and the
    /// same consequence - a button that appears to work and changes nothing.
    ///
    /// The opener and the apply step are parameters so a test can drive the failure and the success
    /// path without a real store, the way `WatchRefresh.run` takes its publish and report closures.
    /// What the person is told after a quick action: that it applied, or why it did not.
    ///
    /// One place, so both intents answer the same way and the outcome's own words reach the person.
    static func message(for outcome: WidgetQuickActionOutcome) -> String {
        switch outcome {
        case .applied(let action, let commitmentName):
            // The whole sentence is the key, with the name as its placeholder: a dialog built from a
            // value is not a view literal, so the catalogue has to carry the sentence (AGENTS.md).
            return action == .pause
                ? String(localized: "\(commitmentName) paused.")
                : String(localized: "\(commitmentName) resumed.")
        case .unavailable(let reason):
            return reason
        }
    }

    @MainActor
    static func runFromIntent(
        _ action: WidgetQuickAction,
        commitmentIDString: String,
        openStore: () throws -> ModelContainer = {
            try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self
            )
        },
        apply: (WidgetQuickAction, UUID?, Int, ModelContext) -> WidgetQuickActionOutcome = { action, commitmentID, accountingDay, context in
            WidgetQuickActionPerformer.perform(
                action,
                commitmentID: commitmentID,
                accountingDay: accountingDay,
                in: context
            )
        }
    ) -> WidgetQuickActionOutcome {
        let container: ModelContainer
        do {
            container = try openStore()
        } catch {
            // Nothing is applied and the failure is carried back rather than swallowed.
            return .unavailable(reason: storeUnavailableReason)
        }
        let accountingDay = UserDefaults.standard.object(forKey: FirstLaunchSetup.accountingDayKey) as? Int ?? 1
        return apply(action, UUID(uuidString: commitmentIDString), accountingDay, container.mainContext)
    }
}
#endif
