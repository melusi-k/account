import SwiftData
import SwiftUI

/// Append-only, field-level amendment history for a period lineage (contract section 3):
/// each committed change shows its field, before/after values (explicit absence shown as
/// "No note"/"None") and its timestamp. Events are never rewritten or erased.
struct AmendmentHistoryView: View {
    let lineageKey: String

    @Environment(\.modelContext) private var modelContext
    /// The read, kept as a state rather than a list plus an error string, so a failed read cannot be
    /// shown as "no amendments yet" (#393).
    @State private var events: LoadState<[AmendmentEventRecord]> = .loaded([])

    private var listed: [AmendmentEventRecord] { events.value ?? [] }

    var body: some View {
        List {
            if let failure = events.failure {
                CouldNotLoadSection(subject: "Amendment history", reason: failure, retry: reload)
            }
            if events.value?.isEmpty == true {
                ContentUnavailableView(
                    "No amendments yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Changes made in a completed amendment appear here, field by field.")
                )
            }
            ForEach(listed, id: \.id) { event in
                Section(event.occurredAt.formatted(date: .abbreviated, time: .shortened)) {
                    changes(for: event)
                    if event.toSnapshotID != nil {
                        Text(versionLine(event: event))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Amendment history")
        .onAppear(perform: reload)
    }

    private func versionLine(event: AmendmentEventRecord) -> String {
        "Completed a new version (from \(shortID(event.fromSnapshotID)) to \(shortID(event.toSnapshotID)))"
    }

    private func shortID(_ id: UUID?) -> String {
        guard let id else { return "none" }
        return String(id.uuidString.prefix(8))
    }

    /// One event's recorded changes, or the reason they could not be read.
    ///
    /// This used to be `(try? decodeFieldChanges(…)) ?? []`, so a payload that would not decode drew
    /// an event with nothing under it: a failed read shown as "nothing changed" (#393).
    @ViewBuilder
    private func changes(for event: AmendmentEventRecord) -> some View {
        switch StoreRead.load("amendment-changes", { try AccountHistoryEngine.decodeFieldChanges(event.fieldChangesJSON) }) {
        case .loaded(let fieldChanges):
            ForEach(fieldChanges, id: \.fieldKey) { change in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(change.commitmentName) · \(change.fieldLabel)")
                        .font(.subheadline)
                    Text("\(change.before ?? "None") → \(change.after ?? "None")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 2) {
                Text("The changes recorded here could not be read.")
                    .font(.subheadline)
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func reload() {
        events = StoreRead.load("amendment-history") {
            try AccountHistoryStore.amendmentEvents(lineageKey: lineageKey, in: modelContext)
        }
    }
}
