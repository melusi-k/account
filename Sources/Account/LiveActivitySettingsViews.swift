import SwiftUI

/// The Live Activities settings UI (BL-12, Decisions 73-77): an always-visible illustrative
/// preview that stays visible when the feature is off or unavailable, tappable for an
/// explanation with a route to iOS Settings.

/// An illustrative preview, never live data (Decision 74). Styled like a Lock Screen
/// Live Activity: period label, status and progress count, nothing else (Decision 62).
struct LiveActivityPreview: View {
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("December account")
                    .font(.subheadline.weight(.semibold))
                Text("In progress")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("6 of 10")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quinary, in: .rect(cornerRadius: 18))
    }
}

/// What tapping the preview shows (Decision 76), including the route to iOS Settings
/// (Decision 77).
struct LiveActivityInfoView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LiveActivityPreview()
                        .listRowInsets(EdgeInsets())
                        .padding(.vertical, 4)
                }
                Section {
                    Text("While you work through a monthly account, the Lock Screen and Dynamic Island can show its period, status and progress count, so you can glance at where you are. They never show amounts or notes.")
                    Text("A Live Activity starts only when you begin a monthly account, and only when this setting is on. Dismissing it on the Lock Screen leaves it off for that account; completing the account removes it after 15 minutes.")
                }
                Section {
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                } footer: {
                    Text("iOS has its own Live Activities switch. If Live Activities are off for account there, nothing appears on the Lock Screen even with the in-app setting on.")
                }
            }
            .navigationTitle("Live Activities")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    LiveActivityPreview()
        .padding()
}
