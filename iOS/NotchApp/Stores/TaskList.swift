import Foundation
import NotchSync
import Observation

/// Today's tasks: the same list as Tasks in the notch. Finished tasks go away the next day, as
/// they do on the Mac.
///
/// The list itself is `TaskFile` (shared with the widgets, the share extension and Siri). After any
/// edit, here or there, `reconcile()` compares it with what sync last saw and reports the
/// difference, the way the Mac's TaskStore does: nothing that edits the file has to tell sync.
@MainActor @Observable
final class TaskList {
    private(set) var tasks: [SyncTask] = []
    /// Told about every change made on this phone (not about ones that came from another device).
    @ObservationIgnored var onChange: ([SyncItemID]) -> Void = { _ in }
    @ObservationIgnored var onDelete: ([SyncItemID]) -> Void = { _ in }

    /// Each task as sync last saw it (kept in the app's own folder: only the app syncs).
    @ObservationIgnored private var synced: [UUID: SyncTask]
    private static let syncedFile = "tasks-synced.json"

    init() {
        let tasks = TaskFile.read()
        // No record yet (first launch): take the list as it is. Sync's first run sends all of it.
        synced = LocalFile.load([UUID: SyncTask].self, from: Self.syncedFile)
            ?? Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        self.tasks = tasks
    }

    var open: [SyncTask] { TaskFile.open(tasks) }
    var done: [SyncTask] { TaskFile.done(tasks) }

    // MARK: Changes made here

    func add(_ text: String) {
        TaskFile.add(text)
        reconcile()
    }

    /// A drafted task (Ramble): title and due as reviewed, not read again from text.
    func add(title: String, due: Date?) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        TaskFile.update { $0.append(SyncTask(title: title, due: due)) }
        reconcile()
    }

    func toggle(_ id: UUID) {
        TaskFile.toggle(id)
        reconcile()
    }

    func update(_ task: SyncTask) {
        TaskFile.edit(task.id) { $0 = task }
        reconcile()
    }

    func delete(_ id: UUID) {
        TaskFile.update { $0.removeAll { $0.id == id } }
        reconcile()
    }

    /// Undo for a delete: the same task (same ID) back, so the Mac sees it return, not a copy.
    func restore(_ task: SyncTask) {
        var task = task
        task.modified = Date()
        TaskFile.update { tasks in
            guard !tasks.contains(where: { $0.id == task.id }) else { return }
            tasks.append(task)
        }
        reconcile()
    }

    func setDue(_ id: UUID, _ due: Date?) {
        TaskFile.edit(id) { $0.due = due }
        reconcile()
    }

    /// Removes today's finished tasks now instead of at midnight; returns them for undo.
    @discardableResult
    func clearDone() -> [SyncTask] {
        let finished = done
        guard !finished.isEmpty else { return [] }
        let ids = Set(finished.map(\.id))
        TaskFile.update { $0.removeAll { ids.contains($0.id) } }
        reconcile()
        return finished
    }

    func restore(_ tasks: [SyncTask]) {
        let now = Date()
        TaskFile.update { list in
            for var task in tasks where !list.contains(where: { $0.id == task.id }) {
                task.modified = now
                list.append(task)
            }
        }
        reconcile()
    }

    /// Yesterday's finished tasks leave (each device does this, so the deletes agree).
    func pruneOldCompleted() {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        guard tasks.contains(where: { ($0.completedAt ?? .distantFuture) < startOfDay }) else { return }
        TaskFile.update { $0.removeAll { ($0.completedAt ?? .distantFuture) < startOfDay } }
        reconcile()
    }

    /// Reads the file again and reports what differs from what sync last saw: edits made here, in
    /// a widget, from the share sheet or by Siri.
    func reconcile() {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        tasks = TaskFile.read()
        var changed: [SyncItemID] = []
        for task in tasks where synced[task.id] != task {
            changed.append(SyncItemID(.task, task.syncID))
        }
        let ids = Set(tasks.map(\.id))
        let removed = synced.keys.filter { !ids.contains($0) }.map { SyncItemID(.task, $0.uuidString) }
        guard !changed.isEmpty || !removed.isEmpty else { return }
        synced = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        saveSynced()
        if !changed.isEmpty { onChange(changed) }
        if !removed.isEmpty { onDelete(removed) }
    }

    // MARK: Changes from other devices

    func task(_ id: String) -> SyncTask? {
        TaskFile.read().first { $0.syncID == id }
    }

    /// Stored without being reported back to sync.
    func store(_ incoming: [SyncTask], deleted: [String]) {
        reconcile() // Anything a widget changed meanwhile is reported first, not overwritten unseen.
        let gone = Set(deleted.compactMap(UUID.init(uuidString:)))
        tasks = TaskFile.update { tasks in
            for task in incoming {
                if let i = tasks.firstIndex(where: { $0.id == task.id }) { tasks[i] = task } else { tasks.append(task) }
            }
            tasks.removeAll { gone.contains($0.id) }
        }
        for task in incoming { synced[task.id] = task }
        for id in gone { synced[id] = nil }
        saveSynced()
    }

    private func saveSynced() { LocalFile.save(synced, to: Self.syncedFile) }

    #if DEBUG
    func showDemo(_ tasks: [SyncTask]) { self.tasks = tasks }
    #endif
}
