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
        WidgetQuickActionPerformer.runFromIntent(.pause, commitmentIDString: commitmentID)
        WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        return .result()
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
        WidgetQuickActionPerformer.runFromIntent(.resume, commitmentIDString: commitmentID)
        WidgetCenter.shared.reloadTimelines(ofKind: "AccountStatusWidget")
        return .result()
        #endif
    }
}

#if !WIDGET_EXTENSION
extension WidgetQuickActionPerformer {
    /// The intent-facing entry point: opens the app's store exactly as the app does and
    /// applies the action against it. A store that will not open fails safely: nothing
    /// is changed.
    @MainActor
    static func runFromIntent(_ action: WidgetQuickAction, commitmentIDString: String) {
        guard let container = try? ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self
        ) else { return }
        let accountingDay = UserDefaults.standard.object(forKey: FirstLaunchSetup.accountingDayKey) as? Int ?? 1
        _ = perform(
            action,
            commitmentID: UUID(uuidString: commitmentIDString),
            accountingDay: accountingDay,
            in: container.mainContext
        )
    }
}
#endif

