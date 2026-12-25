import SwiftUI
import WidgetKit

/// Home-screen widgets (BL-11): the current period's commitments with names and status only.
/// Never amounts, never notes. When the App Group container or snapshot is unavailable (for
/// example a personal-team signing limit), the widget shows a neutral placeholder with a plain
/// message, and nothing about the app itself is affected.

struct AccountStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedAccountSnapshot?
    let isStale: Bool
    /// Whether this build can reach the App Group container at all. Without it the app can never
    /// publish, so the widget says so instead of telling the user to open an app that cannot help.
    let isContainerAvailable: Bool

    static var placeholder: AccountStatusEntry {
        AccountStatusEntry(
            date: .now,
            snapshot: SharedAccountSnapshot(
                periodLabel: "December account",
                isInProgress: true,
                answeredCount: 6,
                totalCount: 10,
                entries: [],
                generatedAt: .now
            ),
            isStale: false,
            isContainerAvailable: true
        )
    }
}

struct AccountStatusProvider: TimelineProvider {
    private let store = SharedSnapshotStore()

    func placeholder(in context: Context) -> AccountStatusEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (AccountStatusEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AccountStatusEntry>) -> Void) {
        let entry = currentEntry()
        // The app refreshes the snapshot on every relevant change; this is only a fallback so
        // a stale label can appear without the app launching.
        let next = Date().addingTimeInterval(30 * 60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func currentEntry() -> AccountStatusEntry {
        guard let snapshot = store.read() else {
            return AccountStatusEntry(
                date: .now,
                snapshot: nil,
                isStale: false,
                isContainerAvailable: store.isAvailable
            )
        }
        return AccountStatusEntry(
            date: .now,
            snapshot: snapshot,
            isStale: SharedSnapshotStore.isStale(snapshot, now: .now),
            isContainerAvailable: true
        )
    }
}

struct AccountStatusWidgetView: View {
    let entry: AccountStatusEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
        } else if entry.isContainerAvailable {
            // The container works and holds no snapshot yet: the app has not published since this
            // widget was added, and one launch is what fixes it.
            Text("Open account to set up this month's progress here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // The App Group container is missing, which is what a build signed without the App
            // Groups capability looks like from inside the extension. Opening the app cannot fix
            // this, so the widget does not ask the user to.
            Text("This build cannot share data with the widget.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func content(_ snapshot: SharedAccountSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(snapshot.periodLabel)
                    .font(.headline)
                    .privacySensitive()
                Spacer()
                Text(snapshot.progressText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if entry.isStale {
                Text("Not updated recently")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if family == .systemMedium {
                ForEach(snapshot.entries.prefix(3)) { item in
                    HStack {
                        Image(systemName: item.isAnswered ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.isAnswered ? Color.green : Color.secondary)
                        // #383: the name is replaced by a placeholder when the person asked for
                        // names to be hidden, and marked privacy-sensitive either way so the system
                        // redacts it on a locked phone.
                        Text(snapshot.displayName(for: item))
                            .font(.subheadline)
                            .lineLimit(1)
                            .privacySensitive()
                        if item.isPaused {
                            Text("Paused")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        // AC-052 quick action: pause or resume a recurring commitment.
                        // The intent re-reads the authoritative store, so a stale row
                        // fails safely and refreshes the widget.
                        if item.quickAction == .pause {
                            Button(intent: PauseCommitmentIntent(entry: item)) {
                                Image(systemName: "pause.circle")
                            }
                            .buttonStyle(.borderless)
                            // The action label carries the name too, so it uses the same
                            // redacted name the row shows (#383).
                            .accessibilityLabel("Pause \(snapshot.displayName(for: item))")
                        } else if item.quickAction == .resume {
                            Button(intent: ResumeCommitmentIntent(entry: item)) {
                                Image(systemName: "play.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Resume \(snapshot.displayName(for: item))")
                        }
                    }
                }
                if snapshot.entries.count > 3 {
                    Text("+\(snapshot.entries.count - 3) more")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(snapshot.isCompleted ? "Completed" : (snapshot.isInProgress ? "In progress" : "Not started"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct AccountStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AccountStatusWidget", provider: AccountStatusProvider()) { entry in
            AccountStatusWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Monthly account")
        .description("Your current monthly account: names and status only.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
