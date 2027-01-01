import ActivityKit
import SwiftUI
import WidgetKit

/// Agents on the Mac, in the Dynamic Island and on the Lock Screen: the notch, on the phone.
struct AgentLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            LockScreenAgents(state: context.state, macName: context.attributes.macName)
                .environment(\.colorScheme, .dark) // black in light mode too, so its words are always the light ones
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            let tint = AgentTint.color(state.tool)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(state.toolName, systemImage: "sparkle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Counts(state: state).font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.project).font(.headline).lineLimit(1)
                        Text(state.waiting > 0 ? (state.lastWords ?? state.title) : state.title)
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        if state.asksPermission {
                            Text("Answer it on your Mac").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "sparkle").foregroundStyle(tint)
            } compactTrailing: {
                if state.waiting > 0 {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                } else {
                    Text(state.since, style: .timer)
                        .monospacedDigit()
                        .frame(maxWidth: 44)
                        .foregroundStyle(tint)
                }
            } minimal: {
                Image(systemName: state.waiting > 0 ? "hand.raised.fill" : "sparkle")
                    .foregroundStyle(state.waiting > 0 ? .orange : tint)
            }
            .keylineTint(tint)
        }
    }
}

private struct Counts: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            if state.waiting > 0 {
                Label("\(state.waiting)", systemImage: "hand.raised.fill").foregroundStyle(.orange)
            }
            if state.working > 0 {
                Label("\(state.working)", systemImage: "gearshape.2.fill").foregroundStyle(.secondary)
            }
        }
    }
}

private struct LockScreenAgents: View {
    let state: AgentActivityAttributes.ContentState
    let macName: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: state.waiting > 0 ? "hand.raised.fill" : "sparkle")
                .font(.title2)
                .foregroundStyle(state.waiting > 0 ? .orange : AgentTint.color(state.tool))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(state.waiting > 0 ? "\(state.toolName) is waiting for you" : "\(state.toolName) is working")
                        .font(.headline)
                    Spacer()
                    if state.waiting == 0 {
                        Text(state.since, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text("\(state.project) · \(macName)").font(.caption).foregroundStyle(.secondary)
                Text(state.waiting > 0 ? (state.lastWords ?? state.title) : state.title)
                    .font(.subheadline).lineLimit(2)
                if state.working + state.waiting > 1 {
                    Counts(state: state).font(.caption)
                }
            }
        }
        .padding(16)
    }
}
