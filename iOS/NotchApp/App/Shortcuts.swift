import AppIntents

/// What Siri and Spotlight offer without any setup.
struct NotchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTaskIntent(),
                    phrases: ["Add a task in \(.applicationName)", "Add to \(.applicationName)",
                              "New \(.applicationName) task"],
                    shortTitle: "Add Task", systemImageName: "plus.circle")
        AppShortcut(intent: WakeMacIntent(),
                    phrases: ["Wake my Mac with \(.applicationName)", "Wake my Mac in \(.applicationName)",
                              "\(.applicationName) wake my Mac"],
                    shortTitle: "Wake Mac", systemImageName: "sun.max.fill")
    }
}

/// Wakes the Mac from sleep without opening the app: from Siri, Shortcuts, the Action button, or a
/// shortcut in Control Center. See `MacWaker` for how.
struct WakeMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Wake Mac"
    static let description = IntentDescription("Wakes your Mac from sleep through its home network, so you can reach it again.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let mac = SyncCenter.shared.macs.mac ?? MacSnapshot.read().macs.max(by: { $0.modified < $1.modified }) else {
            return .result(dialog: "No Mac yet. Turn on Show This Mac on iPhone in NotchApp on your Mac.")
        }
        switch await MacWaker.shared.wake(mac) {
        case .awake:
            return .result(dialog: "\(mac.name) is awake.")
        case .failed(.unreachable):
            return .result(dialog: "Couldn't reach your home network from here. Open NotchApp to set up waking from anywhere.")
        case .failed(.onBattery):
            return .result(dialog: "\(mac.name) is asleep on battery. It only wakes from the network while plugged in.")
        case .failed(.unknown):
            return .result(dialog: "Update NotchApp on \(mac.name) first: it then says how to wake it.")
        default:
            return .result(dialog: "\(mac.name) didn't wake. Check it's plugged in, with Wake for network access on.")
        }
    }
}
