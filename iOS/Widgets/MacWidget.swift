import NotchSync
import SwiftUI
import WidgetKit

struct MacEntry: TimelineEntry {
    let date: Date
    let snapshot: MacSnapshot

    var mac: SyncMac? { snapshot.macs.max { $0.modified < $1.modified } }

    static let sample = MacEntry(date: .now, snapshot: MacSnapshot(
        macs: [SyncMac(id: "s", name: "MacBook Pro", battery: 80, charging: true, pluggedIn: true,
                       playing: .init(title: "Song", artist: "Band", app: "Music", isPlaying: true), agentsOn: true)],
        agents: [SyncAgent(id: "a", tool: "claude", toolName: "Claude Code", title: "Fix the sync", project: "NotchApp",
                           state: .working, updated: .now, macID: "s")]))
}

struct MacProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacEntry { .sample }
    func getSnapshot(in context: Context, completion: @escaping (MacEntry) -> Void) {
        completion(context.isPreview ? .sample : MacEntry(date: .now, snapshot: .read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MacEntry>) -> Void) {
        // The app reloads it whenever the Mac reports in.
        completion(Timeline(entries: [MacEntry(date: .now, snapshot: .read())], policy: .never))
    }
}

/// Your Mac's battery and agents on the Home and Lock Screen.
struct MacWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Mac", provider: MacProvider()) { entry in
            MacWidgetView(entry: entry)
                .environment(\.colorScheme, .dark) // black in light mode too, so its words are always the light ones
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Your Mac")
        .description("Battery, what's playing, and your coding agents: who's working and who's waiting for you.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct MacWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacEntry

    var body: some View {
        if let mac = entry.mac {
            switch family {
            case .accessoryCircular:
                if let battery = mac.battery {
                    Gauge(value: Double(battery), in: 0...100) {
                        Image(systemName: mac.charging ? "bolt.fill" : "laptopcomputer")
                    } currentValueLabel: { Text("\(battery)") }
                    .gaugeStyle(.accessoryCircularCapacity)
                } else {
                    Image(systemName: "laptopcomputer")
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(agentLine ?? mac.name).font(.headline).widgetAccentable().lineLimit(1)
                    Text(entry.snapshot.activeAgents.first?.project ?? batteryText(mac)).font(.caption).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                card(mac)
            }
        } else {
            Label("Your Mac", systemImage: "laptopcomputer").foregroundStyle(.secondary)
        }
    }

    private var agentLine: String? {
        let s = entry.snapshot
        if !s.waiting.isEmpty { return "\(s.waiting.count) waiting for you" }
        if !s.working.isEmpty { return "\(s.working.count) working" }
        return nil
    }

    private func batteryText(_ mac: SyncMac) -> String {
        guard let battery = mac.battery else { return "On power" }
        return mac.charging ? "\(battery)%, charging" : "\(battery)%"
    }

    private func card(_ mac: SyncMac) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(mac.name).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor).lineLimit(1)
                Spacer()
                if mac.charging { Image(systemName: "bolt.fill").font(.caption).foregroundStyle(.green) }
            }
            Text(mac.battery.map { "\($0)%" } ?? "On power")
                .font(.system(.title, design: .rounded).weight(.semibold))
            if let line = agentLine {
                Label(line, systemImage: entry.snapshot.waiting.isEmpty ? "sparkle" : "hand.raised.fill")
                    .font(.caption)
                    .foregroundStyle(entry.snapshot.waiting.isEmpty ? Color.secondary : Color.orange)
            }
            if family == .systemMedium {
                ForEach(entry.snapshot.activeAgents.prefix(2)) { agent in
                    HStack(spacing: 6) {
                        Circle().fill(AgentTint.color(agent.tool)).frame(width: 6, height: 6)
                        Text("\(agent.project): \(agent.title)").font(.caption2).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if let playing = mac.playing, playing.isPlaying {
                Label(playing.title, systemImage: "waveform").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}
