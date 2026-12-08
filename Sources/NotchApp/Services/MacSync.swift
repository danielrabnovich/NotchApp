import AppKit
import Foundation
import NotchSync

/// Sync with NotchApp on iPhone, through iCloud (see Packages/NotchSync): Today's tasks and the
/// Notes page. Runs only in a copy signed with the iCloud capability (build.sh ICLOUD_PROFILE),
/// and while Settings › Tasks & Notes › Sync with iPhone is on. Otherwise it does nothing, so the
/// app behaves as it always has.
@MainActor
final class MacSync: ObservableObject, SyncDataSource {
    static let shared = MacSync()
    static let containerID = "iCloud.com.notchapp.NotchApp"

    /// The capability is there. Checked once: it can't change while the app runs.
    let isAvailable = SyncAvailability.hasCloudKitEntitlement
    @Published private(set) var status: CloudSync.Status = .off("Not started")
    private var cloud: CloudSync?
    private var running = false
    /// Sync was turned off at some point (this launch or an earlier one): changes made meanwhile
    /// weren't reported, so the next start offers everything again.
    private var resendOnStart: Bool {
        get { UserDefaults.standard.bool(forKey: "iPhoneSyncResend") }
        set { UserDefaults.standard.set(newValue, forKey: "iPhoneSyncResend") }
    }

    private var wanted: Bool { isAvailable && AppSettings.shared.iPhoneSync }

    /// At launch, once the stores have loaded. `resume`: turned on in Settings, which also lifts a
    /// stop left by Delete iCloud Data, so the phone syncs again too.
    func start(resume: Bool = false) {
        guard wanted, !running else { return }
        running = true
        // Sync's bookkeeping is sealed like the rest of NotchApp's data, so it waits for the key.
        DataVault.whenReady { [self] in
            guard running else { return }
            let cloud = self.cloud ?? CloudSync(containerID: Self.containerID, persistence: Self.persistence)
            self.cloud = cloud
            let resend = resendOnStart
            resendOnStart = false
            Task {
                await cloud.start(source: self, resendAll: resend, resume: resume) { status in
                    Task { @MainActor in MacSync.shared.status = status }
                }
                // Now, not whenever the system schedules the engine's first sync (minutes, at times).
                await cloud.syncNow()
            }
            startChecking()
            // Pushes tell the Mac at once when the phone changed something, and reach it asleep (Wake
            // Mac from anywhere). They only arrive when the build pushes in iCloud's environment.
            NSApplication.shared.registerForRemoteNotifications()
            MacPresence.shared.start()
            MacLibrary.shared.start()
            SyncNudge.shared.start()
        }
    }

    // MARK: Checking without push

    /// CloudKit's pushes tell the Mac when the phone changed something, but only when the push
    /// environment matches the iCloud one: a development-signed build talking to Production (to
    /// sync with TestFlight) never gets them. So it also checks every couple of minutes and after
    /// waking; a check with nothing new is one small request.
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?

    private func startChecking() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in
            Task { @MainActor in await MacSync.shared.syncNow() }
        }
        timer?.tolerance = 30
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                             object: nil, queue: .main) { _ in
                Task { @MainActor in await MacSync.shared.syncNow() }
            }
        }
    }

    private func stopChecking() {
        timer?.invalidate()
        timer = nil
    }

    /// Sync with iPhone was switched in Settings.
    func settingChanged() {
        if wanted {
            start(resume: true)
        } else if running {
            running = false
            resendOnStart = true
            stopChecking()
            MacPresence.shared.stop()
            MacLibrary.shared.stop()
            SyncNudge.shared.stop()
            Task { await cloud?.stop() }
        }
    }

    /// Deletes NotchApp's data from iCloud and turns sync off here and on the phone (which keeps
    /// its own copy). An error's description when it couldn't.
    func eraseEverywhere() async -> String? {
        let cloud = self.cloud ?? CloudSync(containerID: Self.containerID, persistence: Self.persistence)
        self.cloud = cloud
        do {
            try await cloud.eraseEverywhere()
        } catch {
            return error.localizedDescription
        }
        AppSettings.shared.iPhoneSync = false
        status = await cloud.status
        return nil
    }

    /// Sync with iPhone is on and running.
    var isOn: Bool { wanted && running }

    func changed(_ items: [SyncItemID]) {
        guard running, !items.isEmpty, let cloud else { return }
        Task { await cloud.changed(items) }
    }

    func deleted(_ items: [SyncItemID]) {
        guard running, !items.isEmpty, let cloud else { return }
        Task { for item in items { await cloud.deleted(item) } }
    }

    func syncNow() async {
        guard running else { return }
        await cloud?.syncNow()
    }

    /// Deletes this Mac's agent records for sessions that have ended but were never removed: ones
    /// published before NotchApp quit or crashed (it remembers what it sent only since 2 Dec).
    /// Once a launch, after the first look at the agents.
    func sweepAgents() async {
        guard running, let cloud else { return }
        let current = Set(MacPresence.shared.agents.keys)
        let candidates = await cloud.allIDs(of: .agent).filter { !current.contains($0) }
        let mine = await cloud.values(of: .agent, ids: candidates)
            .compactMap { $0 as? SyncAgent }
            .filter { $0.macID == MacPresence.macID && !MacPresence.shared.agents.keys.contains($0.id) }
        guard !mine.isEmpty else { return }
        DebugHooks.log("Sync: removing \(mine.count) ended agent records")
        deleted(mine.map { SyncItemID(.agent, $0.id) })
    }

    /// Writes sync's state before NotchApp quits (it waits a couple of seconds for quiet). Waits at
    /// most half a second: the write itself is a few milliseconds.
    func flushBeforeQuit() {
        guard let cloud else { return }
        let done = DispatchSemaphore(value: 0)
        Task.detached { await cloud.flush(); done.signal() }
        _ = done.wait(timeout: .now() + 0.5)
    }

    private static var persistence: SyncPersistence {
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchApp/sync-\(SyncAvailability.cloudKitEnvironment).json")
        return SyncPersistence(load: { DataVault.read(file) }, save: { data in _ = DataVault.write(data, to: file) })
    }

    // MARK: SyncDataSource

    func currentValue(_ item: SyncItemID) async -> (any Syncable)? {
        switch item.kind {
        case .task: TaskStore.shared.syncedTask(item.id)
        case .note: item.id == SyncNote.scratchpad ? ScratchpadStore.shared.synced : nil
        case .agent, .mac: MacPresence.shared.value(item)
        case .reply: PhoneRequests.shared.reply(item.id)
        case .clip, .chat, .meeting: MacLibrary.shared.value(item)
        case .drop, .dropPart: ShelfSync.shared.value(item)
        case .request: PhoneRequests.shared.ownRequest(item.id) // The phone's own, except runs handed over from here.
        }
    }

    func allItems() async -> [SyncItemID] {
        TaskStore.shared.syncIDs + (ScratchpadStore.shared.synced == nil ? [] : [SyncItemID(.note, SyncNote.scratchpad)])
            + MacPresence.shared.syncIDs + PhoneRequests.shared.syncIDs + MacLibrary.shared.syncIDs + ShelfSync.shared.syncIDs
    }

    func apply(_ changes: [SyncChange]) async {
        var tasks: [SyncTask] = []
        var deletedTasks: [String] = []
        var requests: [SyncRequest] = []
        var drops: [SyncDrop] = []
        var parts: [SyncDropPart] = []
        var dropsGone: [(SyncKind, String)] = []
        for change in changes {
            switch change {
            case .task(let task): tasks.append(task)
            case .deleted(.task, let id): deletedTasks.append(id)
            case .note(let note) where note.id == SyncNote.scratchpad: ScratchpadStore.shared.applyFromSync(note)
            case .note, .deleted(.note, _): break
            case .request(let request): requests.append(request)
            case .drop(let drop): drops.append(drop)
            case .dropPart(let part): parts.append(part)
            case .deleted(.drop, let id): dropsGone.append((.drop, id))
            // Agents, Macs and replies are written by each Mac about itself; nothing to take from elsewhere.
            case .agent, .mac, .reply, .clip, .chat, .meeting, .deleted: break
            }
        }
        if !tasks.isEmpty || !deletedTasks.isEmpty {
            TaskStore.shared.applyFromSync(tasks, deleted: deletedTasks)
        }
        if !requests.isEmpty { PhoneRequests.shared.receive(requests) }
        if !drops.isEmpty || !parts.isEmpty || !dropsGone.isEmpty {
            ShelfSync.shared.apply(drops: drops, parts: parts, deleted: dropsGone)
        }
    }
}
