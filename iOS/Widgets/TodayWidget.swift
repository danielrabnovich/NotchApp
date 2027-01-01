import AppIntents
import NotchSync
import SwiftUI
import WidgetKit

struct TodayEntry: TimelineEntry {
    let date: Date
    let open: [SyncTask]
    let doneCount: Int

    static let sample = TodayEntry(date: .now, open: [
        SyncTask(title: "Send the deck", due: Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: .now)),
        SyncTask(title: "Call the bank"),
        SyncTask(title: "Book flights"),
    ], doneCount: 2)
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(context.isPreview ? .sample : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let entry = entry()
        // Again when the next task falls due (it turns red) and after midnight (yesterday's done
        // ones leave). Edits anywhere reload it sooner.
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400))
        let nextDue = entry.open.compactMap(\.due).filter { $0 > .now }.min()
        completion(Timeline(entries: [entry], policy: .after(min(nextDue ?? midnight, midnight))))
    }

    private func entry() -> TodayEntry {
        let tasks = TaskFile.read()
        let startOfDay = Calendar.current.startOfDay(for: .now)
        let doneToday = tasks.filter { ($0.completedAt ?? .distantPast) >= startOfDay }.count
        return TodayEntry(date: .now, open: TaskFile.open(tasks), doneCount: doneToday)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .environment(\.colorScheme, .dark) // black in light mode too, so its words are always the light ones
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Today's tasks, the same as in your Mac's notch. Tap a circle to tick one off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            if let first = entry.open.first { Label(first.title, systemImage: "checklist") } else { Label("All done", systemImage: "checkmark") }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("\(entry.open.count) to do").font(.headline).widgetAccentable()
                ForEach(entry.open.prefix(2)) { Text($0.title).font(.caption).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            list
        }
    }

    private var rows: Int {
        switch family {
        case .systemSmall: 3
        case .systemLarge: 9
        default: 4
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today").font(.headline).foregroundStyle(Color.accentColor)
                Spacer()
                Text(entry.open.isEmpty ? "" : "\(entry.open.count)")
                    .font(.headline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if entry.open.isEmpty {
                Spacer()
                Label(entry.doneCount > 0 ? "All \(entry.doneCount) done" : "Nothing for today", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(entry.open.prefix(rows)) { task in
                    TaskLine(task: task, compact: family == .systemSmall)
                }
                Spacer(minLength: 0)
                if entry.open.count > rows {
                    Text("\(entry.open.count - rows) more").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct TaskLine: View {
    let task: SyncTask
    let compact: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(intent: ToggleTaskIntent(taskID: task.id)) {
                Image(systemName: "circle").font(compact ? .footnote : .body).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                Text(task.title).font(compact ? .caption : .subheadline).lineLimit(1)
                if let due = task.due, !compact {
                    Text(due, style: Calendar.current.isDateInToday(due) ? .time : .date)
                        .font(.caption2).foregroundStyle(due < .now ? .red : .secondary)
                }
            }
        }
    }
}

/// Control Center, Lock Screen or Action button: opens the app with the add field ready.
struct NewTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NewTask") {
            ControlWidgetButton(action: NewTaskIntent()) {
                Label("New Task", systemImage: "plus.circle")
            }
        }
        .displayName("New Task")
        .description("Opens NotchApp ready to type a task.")
    }
}

@main
struct NotchWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        MacWidget()
        AgentLiveActivity()
        TimerLiveActivity()
        NewTaskControl()
    }
}
