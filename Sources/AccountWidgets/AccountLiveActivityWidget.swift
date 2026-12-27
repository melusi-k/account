import ActivityKit
import SwiftUI
import WidgetKit

/// The Lock Screen and Dynamic Island presentation of the account Live Activity (BL-12).
/// Content is the period label, status and progress count and nothing else (Decisions 61-62).
struct AccountLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AccountActivityAttributes.self) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.periodLabel)
                        .font(.subheadline.weight(.semibold))
                        .privacySensitive()
                    Text(context.state.statusRawValue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .privacySensitive()
                }
                Spacer()
                Text("\(context.state.answered) of \(context.state.total)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .activityBackgroundTint(.clear)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.periodLabel)
                        .font(.caption.weight(.semibold))
                        .privacySensitive()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.answered) of \(context.state.total)")
                        .font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.statusRawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                // Progress, not status: five of five answered is finished work even while the
                // account itself is still open, and an empty circle beside it read as not started.
                compactProgress(context.state)
            } compactTrailing: {
                Text("\(context.state.answered)/\(context.state.total)")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                compactProgress(context.state)
            }
        }
    }
}

/// The compact glyph: a filled check when every entry is answered, otherwise a ring showing how
/// far through the session is.
@ViewBuilder
private func compactProgress(_ state: AccountActivityAttributes.ContentState) -> some View {
    if state.isComplete {
        Image(systemName: "checkmark.circle.fill")
    } else {
        ProgressView(value: state.total > 0 ? min(1, max(0, Double(state.answered) / Double(state.total))) : 0)
            .progressViewStyle(.circular)
    }
}

@main
struct AccountWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AccountStatusWidget()
        AccountLiveActivityWidget()
    }
}
