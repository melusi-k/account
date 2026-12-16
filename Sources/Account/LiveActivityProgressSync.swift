import SwiftData
import SwiftUI

/// Keeps the Live Activity's content in step with the store (BL-12, Decisions 63 and 65).
///
/// ActivityKit renders a copy of the content state; it cannot read the store itself. The only things
/// that used to refresh that copy were opening the walkthrough and answering an entry in it, so a
/// commitment added, edited or removed anywhere else left the Lock Screen showing the counts from an
/// earlier state while the Settings card, which reads the store live, showed the real ones. This
/// derives the content from the store and pushes it whenever the entries or their answers change, so
/// there is one source of that figure and one direction it travels.
struct LiveActivityProgressSync: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var entries: [WorkingAccountEntryRecord]

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear(perform: sync)
            .onChange(of: entries.count) { _, _ in sync() }
            .onChange(of: answeredCount) { _, _ in sync() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { sync() }
            }
    }

    private var answeredCount: Int {
        entries.count(where: { $0.answerRawValue != nil })
    }

    /// Pushes the store's own figures to the running activity. `progressChanged` is a no-op unless
    /// the controller still believes this session owns the activity, so an activity the user
    /// dismissed, or one already ended on completion, is left alone.
    private func sync() {
        guard let sessionID = LiveActivityController.state(in: .standard).activeSessionID else { return }
        // Issue #197: timed, because this runs on the main thread in the same turn as the answer
        // that changed the store, and it reads the whole store to do it.
        AnswerPathTiming.shared.mark("liveActivitySync")
        AnswerPathTiming.shared.measure("liveActivitySync") {
            guard let content = try? MonthlyAccountStore.liveActivityContent(
                workingAccountID: sessionID,
                in: modelContext
            ) else { return }
            LiveActivityEnvironment.coordinator.progressChanged(sessionID: sessionID, content: content)
        }
    }
}
