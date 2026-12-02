import AppIntents

/// What Siri and Spotlight offer without any setup.
struct NotchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTaskIntent(),
                    phrases: ["Add a task in \(.applicationName)", "Add to \(.applicationName)",
                              "New \(.applicationName) task"],
                    shortTitle: "Add Task", systemImageName: "plus.circle")
    }
}
