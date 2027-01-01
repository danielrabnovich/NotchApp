import ActivityKit
import SwiftUI
import WidgetKit

/// A timer running on the Mac, in the Dynamic Island and on the Lock Screen.
struct TimerLiveActivity: Widget {
    private static let tint = Color.orange

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "timer")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Self.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Timer on \(context.attributes.macName)").font(.subheadline).foregroundStyle(.secondary)
                    Text(timerInterval: context.state.started...context.state.ends, countsDown: true)
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                }
                Spacer()
                ProgressView(timerInterval: context.state.started...context.state.ends, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(Self.tint)
                    .frame(width: 36, height: 36)
            }
            .padding(16)
            .environment(\.colorScheme, .dark) // black in light mode too, so its words are always the light ones
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let range = context.state.started...context.state.ends
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Timer", systemImage: "timer").font(.caption.weight(.semibold)).foregroundStyle(Self.tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.macName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(timerInterval: range, countsDown: true)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(Self.tint)
            } compactTrailing: {
                Text(timerInterval: range, countsDown: true)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
                    .foregroundStyle(Self.tint)
            } minimal: {
                ProgressView(timerInterval: range, countsDown: true) { EmptyView() } currentValueLabel: {
                    Image(systemName: "timer").font(.caption2)
                }
                .progressViewStyle(.circular)
                .tint(Self.tint)
            }
            .keylineTint(Self.tint)
        }
    }
}
