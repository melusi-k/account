import SwiftData
import SwiftUI

/// Append-only, field-level amendment history for a period lineage (contract section 3):
/// each committed change shows its field, before/after values (explicit absence shown as
/// "No note"/"None") and its timestamp. Events are never rewritten or erased.
struct AmendmentHistoryView: View {
    let lineageKey: String

    @Environment(\.modelContext) private var modelContext
    @State private var events: [AmendmentEventRecord] = []
    @State private var loadError: String?

    var body: some View {
        List {
            if events.isEmpty && loadError == nil {
                ContentUnavailableView(
                    "No amendments yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Changes made in a completed amendment appear here, field by field.")
                )
            }
            ForEach(events, id: \.id) { event in
                Section(event.occurredAt.formatted(date: .abbreviated, time: .shortened)) {
                    let changes = (try? AccountHistoryEngine.decodeFieldChanges(event.fieldChangesJSON)) ?? []
                    ForEach(changes, id: \.fieldKey) { change in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(change.commitmentName) · \(change.fieldLabel)")
                                .font(.subheadline)
                            Text("\(change.before ?? "None") → \(change.after ?? "None")")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if event.toSnapshotID != nil {
                        Text(versionLine(event: event))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let loadError {
                Section {
                    Text("Amendment history could not be loaded. \(loadError)")
                        .foregroundStyle(.secondary)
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

    private func reload() {
        do {
            events = try AccountHistoryStore.amendmentEvents(lineageKey: lineageKey, in: modelContext)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
