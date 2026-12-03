import Foundation

/// What the app, its widgets and its share extension share: one folder and one defaults domain.
enum AppGroup {
    static let id = "group.com.notchapp.NotchApp"

    /// The shared folder; the app's own one if the group isn't available (a build signed without
    /// it), so the app still works, only without widgets seeing its tasks.
    static let folder: URL = {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) ?? URL.applicationSupportDirectory
        let dir = base.appending(path: "NotchApp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    nonisolated(unsafe) static let defaults = UserDefaults(suiteName: id) ?? .standard

    /// Files the share sheet's Send to Mac left for the app to send to the Mac's Shelf.
    static var sendToMac: URL {
        let dir = folder.appending(path: "Send to Mac", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Set by the "New Task" control: the app opens with the add field focused.
    static let focusAddKey = "focusAdd"
}
