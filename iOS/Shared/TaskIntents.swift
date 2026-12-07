import AppIntents
import Foundation
import NotchSync

/// Ticks a task off (or back on) from a widget, without opening the app.
struct ToggleTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick Off Task"
    static let isDiscoverable = false

    @Parameter(title: "Task ID") var taskID: String

    init() {}
    init(taskID: UUID) { self.taskID = taskID.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: taskID) { TaskFile.toggle(id) }
        return .result()
    }
}

/// "Add a task in NotchApp": Siri, Shortcuts, Spotlight. Due dates in the text work as in the notch.
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a task to Today in NotchApp. Due dates in the text work too, like “call mom 5pm”.")

    @Parameter(title: "Task", requestValueDialog: "What's the task?") var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to Today") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let task = TaskFile.add(text) else { return .result(dialog: "There was nothing to add.") }
        if let due = task.due {
            return .result(dialog: "Added “\(task.title)”, due \(due.formatted(date: .abbreviated, time: .shortened)).")
        }
        return .result(dialog: "Added “\(task.title)”.")
    }
}

/// The "New Task" control: opens the app with the add field ready.
struct NewTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "New Task"
    static let description = IntentDescription("Opens NotchApp ready to type a task.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        AppGroup.defaults.set(true, forKey: AppGroup.focusAddKey)
        return .result()
    }
}
