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
                    Text(context.state.statusRawValue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                Image(systemName: context.state.statusRawValue == "Completed" ? "checkmark.circle.fill" : "circle")
            } compactTrailing: {
                Text("\(context.state.answered)/\(context.state.total)")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: context.state.statusRawValue == "Completed" ? "checkmark.circle.fill" : "circle")
            }
        }
    }
}

@main
struct AccountWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AccountStatusWidget()
        AccountLiveActivityWidget()
    }
}
