import NotchSync
import SwiftUI

/// A task's title, due date and note. Changes are kept when the sheet closes.
struct TaskEditor: View {
    @Environment(TaskList.self) private var list
    @Environment(\.dismiss) private var dismiss
    @State private var task: SyncTask
    private let original: SyncTask

    init(task: SyncTask) {
        _task = State(initialValue: task)
        original = task
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $task.title, axis: .vertical)
                        .font(.headline)
                    TextField("Note", text: Binding(get: { task.note ?? "" },
                                                    set: { task.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(2...8)
                }
                Section {
                    Toggle("Due date", isOn: Binding(get: { task.due != nil }, set: { on in
                        task.due = on ? (task.due ?? Self.defaultDue) : nil
                    }))
                    if let due = task.due {
                        DatePicker("When", selection: Binding(get: { due }, set: { task.due = $0 }))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(DuePreset.menu, id: \.self) { preset in
                                Button {
                                    Haptics.select()
                                    withAnimation(.snappy) { task.due = preset.date }
                                } label: {
                                    Label(preset.title, systemImage: preset.symbol)
                                        .font(.footnote.weight(.semibold))
                                        .padding(.horizontal, 11).padding(.vertical, 7)
                                        .background(NP.raised, in: .capsule)
                                }
                                .buttonStyle(.pressable(0.94))
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                }
                if let link = task.link {
                    Section("Link") {
                        if task.linkKind == "web" {
                            Link(destination: link) {
                                Text(link.host(percentEncoded: false) ?? link.absoluteString).lineLimit(1)
                            }
                        } else {
                            Label(task.linkKind == "email" ? "An email in Mail on your Mac" : link.lastPathComponent,
                                  systemImage: task.linkKind == "email" ? "envelope" : "doc")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button(task.isDone ? "Mark as Not Done" : "Mark as Done",
                           systemImage: task.isDone ? "arrow.uturn.backward.circle" : "checkmark.circle") {
                        task.isDone ? Haptics.tap() : Haptics.success()
                        task.completedAt = task.isDone ? nil : Date()
                    }
                    Button("Delete Task", systemImage: "trash", role: .destructive) {
                        Haptics.remove()
                        list.delete(task.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .onDisappear(perform: save)
        }
    }

    /// Five in the afternoon today, or tomorrow once that's past (as "by Friday" means on the Mac).
    private static var defaultDue: Date {
        let calendar = Calendar.current
        let today = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: Date())!
        return today > Date() ? today : calendar.date(byAdding: .day, value: 1, to: today)!
    }

    private func save() {
        var edited = task
        edited.title = edited.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if edited.title.isEmpty { edited.title = original.title }
        // Only a real change is saved (and synced): opening a task to look at it isn't one.
        var unchanged = edited
        unchanged.modified = original.modified
        guard unchanged != original, list.tasks.contains(where: { $0.id == task.id }) else { return }
        list.update(edited)
    }
}
