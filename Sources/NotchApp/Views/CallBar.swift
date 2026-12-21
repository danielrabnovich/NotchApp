import SwiftUI

/// In the open notch's top row during a call, in place of the battery and camera mirror (Home keeps
/// its full height): the call app and how long it's been, the mic, a menu with the call app's camera
/// and hand, captions and recording, and leaving.
struct CallBar: View {
    @ObservedObject private var meetings = MeetingMonitor.shared
    @ObservedObject private var controls = ControlsService.shared
    @ObservedObject private var captions = LiveCaptions.shared
    @State private var actions: [MeetingControls.Action] = []

    var body: some View {
        if let call = meetings.call {
            HStack(spacing: 6) {
                // The name when there's room (a wider notch), else just the app and the time.
                ViewThatFits(in: .horizontal) {
                    summary(call, title: true)
                    summary(call, title: false)
                }
                .contentShape(Rectangle())
                .onTapGesture { MeetingControls.showCall() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .help("\(call.title) — show \(call.app)")
                control(controls.micMuted ? "mic.slash.fill" : "mic.fill", on: controls.micMuted, tint: .red,
                        help: controls.micMuted ? "Unmute" : "Mute") { controls.toggleMic() }
                if hasMore { more(call) }
                if actions.contains(.leave) {
                    Button { MeetingControls.perform(.leave) } label: {
                        Image(systemName: "phone.down.fill").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 20)
                            .background(Capsule().fill(Color.red.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .named("Leave the call")
                }
            }
            .task(id: call.bundleID) { actions = MeetingControls.available() }
        }
    }

    private func summary(_ call: MeetingMonitor.Call, title: Bool) -> some View {
        HStack(spacing: 5) {
            if let id = call.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                AppIcon(bundlePath: url.path, size: 15)
            } else {
                Image(systemName: "person.2.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
            }
            if title {
                Text(call.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 120, alignment: .leading)
                    .fixedSize()
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 4) {
                    // Red only when the call is being kept.
                    Circle().fill(captions.recording ? Color.red : MeetingReading.callBlue).frame(width: 5, height: 5)
                    Text(elapsed(since: call.started, at: context.date))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .fixedSize()
        }
    }

    private var hasMore: Bool {
        actions.contains(.camera) || actions.contains(.hand) || LiveCaptions.isSupported
    }

    /// What's needed now and then rather than at a glance.
    private func more(_ call: MeetingMonitor.Call) -> some View {
        Menu {
            if actions.contains(.camera) {
                Button("Camera On/Off", systemImage: "video.fill") { MeetingControls.perform(.camera) }
            }
            if actions.contains(.hand) {
                Button("Raise or Lower Hand", systemImage: "hand.raised.fill") { MeetingControls.perform(.hand) }
            }
            if LiveCaptions.isSupported {
                Divider()
                Button(captions.showing ? "Hide Captions" : "Show Captions", systemImage: "captions.bubble.fill") {
                    captions.toggleCaptions()
                }
                Button(captions.recording ? "Stop Recording and Write Notes" : "Record This Call",
                       systemImage: captions.recording ? "stop.circle.fill" : "record.circle") {
                    if captions.recording { MeetingAssistant.shared.stopRecording() } else { MeetingAssistant.shared.record() }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(NotchIconButtonStyle(size: 24))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More for \(call.app)")
    }

    private func control(_ symbol: String, on: Bool = false, tint: Color = .white, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? tint : .white.opacity(0.85))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(NotchIconButtonStyle(size: 24))
        .named(help)
    }

    private func elapsed(since start: Date, at now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
