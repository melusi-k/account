import SwiftUI

/// #284 — the first-week setup checklist as it appears at the top of Commitments.
///
/// It is a short-lived, contextual guide (contract §1, SETUP-06): it sits above the list, never replaces
/// the empty state, never blocks navigation and never forces a sequence. Every row routes to a feature
/// that already owns the work; nothing here writes a commitment, a due date or a reminder.
struct SetupChecklistView: View {
    let tasks: [SetupChecklistTaskState]
    let onAddCommitment: () -> Void
    let onOpenReminder: () -> Void
    let onDismiss: () -> Void

    private func isComplete(_ task: SetupChecklistTask) -> Bool {
        tasks.first { $0.task == task }?.isComplete ?? false
    }

    private func isApplicable(_ task: SetupChecklistTask) -> Bool {
        tasks.first { $0.task == task }?.isApplicable ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            addCommitmentsRow
            dueDaysRow
            reminderRow
            householdRow
            footer
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SetupChecklist")
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Set up your commitments")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("A few steps to make the first week useful.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Rows

    private var addCommitmentsRow: some View {
        SetupChecklistRow(
            title: "Add your bills and commitments",
            detail: "Each one becomes something the app can hold you to.",
            isComplete: isComplete(.addCommitments),
            isEnabled: true,
            identifier: "SetupChecklistAddCommitments",
            action: onAddCommitment
        )
    }

    /// The due-day row points at the list underneath rather than opening a bulk editor (contract §5).
    private var dueDaysRow: some View {
        SetupChecklistRow(
            title: "Set a due day for each commitment",
            detail: "Open a commitment below and choose when it is due.",
            isComplete: isComplete(.setDueDays),
            isEnabled: false,
            identifier: "SetupChecklistSetDueDays",
            action: {}
        )
    }

    /// Deep-links to the existing due-morning control, never the month-end reminder (SETUP-10).
    private var reminderRow: some View {
        SetupChecklistRow(
            title: "Turn on the due-morning reminder",
            detail: isComplete(.dueMorningReminder)
                ? "You will hear about a commitment on the morning it is due."
                : "A reminder on the morning a commitment is due.",
            isComplete: isComplete(.dueMorningReminder),
            isEnabled: true,
            identifier: "SetupChecklistDueMorningReminder",
            action: onOpenReminder
        )
    }

    /// SETUP-13: informational until FIN-15 ships an approved household model.
    private var householdRow: some View {
        SetupChecklistRow(
            title: isApplicable(.household) ? "Add your household" : "Household setup is coming soon",
            detail: isApplicable(.household)
                ? "Share bills with the people you account to."
                : "Shared bills are not available yet.",
            isComplete: isComplete(.household),
            isEnabled: isApplicable(.household),
            identifier: "SetupChecklistHousehold",
            action: {}
        )
    }

    private var footer: some View {
        HStack {
            Button("Not now", action: onDismiss)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("SetupChecklistNotNow")
            Spacer()
        }
        .padding(.top, 4)
    }
}

/// One row of the checklist. A completed row states what is done; an incomplete one states the action.
private struct SetupChecklistRow: View {
    let title: String
    let detail: String
    let isComplete: Bool
    let isEnabled: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isComplete ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isComplete ? Color.accentColor : Color.secondary)
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                        .multilineTextAlignment(.leading)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .frame(minHeight: 44)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(isComplete ? "Complete" : "Not complete")
    }
}
