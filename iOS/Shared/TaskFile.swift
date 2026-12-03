import Foundation
import NotchSync
import WidgetKit

/// Today's tasks on disk, in the App Group: the app, the widgets, the share extension and Siri all
/// read and write this one file (coordinated, as they're separate processes). The app finds what
/// changed by comparing it with what sync last saw, so none of the others needs to know about sync.
enum TaskFile {
    static var url: URL { AppGroup.folder.appending(path: "tasks.json") }

    static func read() -> [SyncTask] {
        var result: [SyncTask] = []
        SharedFile.coordinate(url, writing: false) { url in result = decode(url) }
        return result
    }

    /// Read, change and write back in one coordinated step; widgets are refreshed after.
    @discardableResult
    static func update(_ change: (inout [SyncTask]) -> Void) -> [SyncTask] {
        var result: [SyncTask] = []
        SharedFile.coordinate(url, writing: true) { url in
            var tasks = decode(url)
            change(&tasks)
            if let data = try? JSONEncoder().encode(tasks) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            result = tasks
        }
        WidgetCenter.shared.reloadAllTimelines()
        return result
    }

    // MARK: Small edits (widgets, share sheet, Siri, the app)

    /// "call mom 5pm" → "Call mom", due 17:00.
    @discardableResult
    static func add(_ text: String, note: String? = nil, link: URL? = nil, linkKind: String? = nil) -> SyncTask? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let (title, due) = DueDates.extract(from: text)
        let task = SyncTask(title: title, note: note, link: link, linkKind: linkKind, due: due)
        update { $0.append(task) }
        return task
    }

    static func edit(_ id: UUID, _ change: @escaping (inout SyncTask) -> Void) {
        update { tasks in
            guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
            change(&tasks[i])
            tasks[i].modified = Date()
        }
    }

    static func toggle(_ id: UUID) {
        edit(id) { $0.completedAt = $0.isDone ? nil : Date() }
    }

    // MARK: Ordering, shared by the app and the widgets

    /// Open tasks: dated ones first (soonest on top), then the rest, newest first.
    static func open(_ tasks: [SyncTask]) -> [SyncTask] {
        let open = tasks.filter { !$0.isDone }
        let dated = open.filter { $0.due != nil }.sorted { $0.due! < $1.due! }
        return dated + open.filter { $0.due == nil }.sorted { $0.createdAt > $1.createdAt }
    }

    static func done(_ tasks: [SyncTask]) -> [SyncTask] {
        tasks.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    // MARK: -

    private static func decode(_ url: URL) -> [SyncTask] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([SyncTask].self, from: $0) } ?? []
    }
}
