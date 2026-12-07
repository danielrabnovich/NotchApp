import Foundation
import NotchSync
import Observation

/// Connects the app's stores to iCloud: tells sync what changed here, and stores what changed on
/// the Mac (or another iPhone).
@MainActor @Observable
final class SyncCenter: SyncDataSource {
    static let shared = SyncCenter()
    static let containerID = "iCloud.com.notchapp.NotchApp"

    let tasks = TaskList()
    let note = NoteStore()
    let macs = MacStore()
    let asks = AskStore()
    let library = LibraryStore()
    let drops = DropStore()
    /// Not synced: this phone's own calendar and weather, for Today.
    let calendar = CalendarStore()
    let weather = WeatherStore()
    private(set) var status: CloudSync.Status = .off("Starting…")

    @ObservationIgnored private let cloud = CloudSync(containerID: SyncCenter.containerID,
                                                       persistence: .file(LocalFile.url("sync.json")))
    @ObservationIgnored private var started = false

    private init() {
        let cloud = cloud
        tasks.onChange = { items in Task { await cloud.changed(items) } }
        tasks.onDelete = { items in Task { for item in items { await cloud.deleted(item) } } }
        note.onChange = { item in Task { await cloud.changed(item) } }
        drops.onSend = { items in
            Task {
                await cloud.changed(items)
                await cloud.syncNow()
                await MainActor.run { MacNudge.shared.nudge() }
            }
        }
        drops.onDelete = { items in Task { for item in items { await cloud.deleted(item) } } }
        asks.onSend = { item in
            Task {
                await cloud.changed(item)
                await cloud.syncNow() // Out now, then tell the Mac to look.
                await MainActor.run {
                    MacNudge.shared.nudge()
                    SyncCenter.shared.watchForAnswers()
                }
            }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        reconcile() // Widget and share-sheet edits made while the app was closed.
        #if LOCAL_ONLY
        // A build signed without iCloud (simulator, before the paid account): CloudKit would stop
        // the app, so sync stays off and everything else works.
        status = .off("This build is signed without iCloud")
        #else
        Task {
            await cloud.start(source: self) { status in
                Task { @MainActor in SyncCenter.shared.status = status }
            }
        }
        #endif
    }

    /// Stopped because a Mac deleted NotchApp's iCloud data: once it's turned on there again, the
    /// next look (opening the app) starts sync here too, sending this phone's copy back up.
    func resumeIfStopped() {
        guard started, status == .off(CloudSync.stoppedText) else { return }
        Task {
            await cloud.start(source: self) { status in
                Task { @MainActor in SyncCenter.shared.status = status }
            }
            await cloud.syncNow()
        }
    }

    /// Picks up what the widgets, the share sheet and Siri changed in the shared files.
    func reconcile() {
        tasks.reconcile()
        note.reconcile()
    }

    /// While a request is waiting for the Mac, pull every two seconds, so its answer shows (and
    /// grows) as the Mac writes it, without waiting on a push. Stops when nothing is waiting, or
    /// after three minutes (twenty while a Guide run is going).
    func watchForAnswers() {
        guard answerWatch == nil else { return }
        answerWatch = Task { [weak self] in
            let start = Date()
            while !Task.isCancelled {
                guard let live = self?.asks.hasLiveGuide,
                      Date().timeIntervalSince(start) < (live ? 20 * 60 : 180) else { break }
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.asks.isWaiting else { break }
                await self.cloud.syncNow()
            }
            self?.answerWatch = nil
        }
    }
    @ObservationIgnored private var answerWatch: Task<Void, Never>?

    func syncNow() async {
        await cloud.syncNow()
    }

    /// Sends one change and returns once it's in iCloud (or sync gave up): for a notification's
    /// button, where iOS may suspend the app as soon as the handler returns.
    func sendNow(_ item: SyncItemID) async {
        await cloud.changed(item)
        // Launched just now for the notification: sync starts a moment after launch.
        for _ in 0..<40 where await !cloud.isRunning { try? await Task.sleep(for: .milliseconds(250)) }
        await cloud.syncNow()
        await cloud.flush()
        MacNudge.shared.nudge()
        watchForAnswers()
    }

    /// Writes sync's state now, before iOS suspends the app.
    func flush() async { await cloud.flush() }

    // MARK: SyncDataSource

    func currentValue(_ item: SyncItemID) async -> (any Syncable)? {
        switch item.kind {
        case .task: tasks.task(item.id)
        case .note: item.id == note.note.id ? note.current : nil
        case .agent, .mac, .reply, .clip, .chat, .meeting: nil // Written by the Mac; the phone never sends them.
        case .drop, .dropPart: drops.value(item)
        case .request: asks.request(item.id)
        }
    }

    func allItems() async -> [SyncItemID] {
        tasks.tasks.map { SyncItemID(.task, $0.syncID) } + (note.current.map { [SyncItemID(.note, $0.id)] } ?? [])
    }

    func apply(_ changes: [SyncChange]) async {
        var incoming: [SyncTask] = []
        var deleted: [String] = []
        var macList: [SyncMac] = []
        var agents: [SyncAgent] = []
        var gone: [(SyncKind, String)] = []
        var requests: [SyncRequest] = []
        var replies: [SyncReply] = []
        var clips: [SyncClip] = []
        var chats: [SyncChat] = []
        var meetings: [SyncMeeting] = []
        var drops: [SyncDrop] = []
        var parts: [SyncDropPart] = []
        var dropsGone: [(SyncKind, String)] = []
        var libraryGone: [(SyncKind, String)] = []
        for change in changes {
            switch change {
            case .task(let task): incoming.append(task)
            case .deleted(.task, let id): deleted.append(id)
            case .note(let scratchpad) where scratchpad.id == SyncNote.scratchpad: note.store(scratchpad)
            case .note: break // Other notes come later.
            case .deleted(.note, _): break // The scratchpad is never deleted, only emptied.
            case .mac(let mac): macList.append(mac)
            case .agent(let agent): agents.append(agent)
            case .request(let request): requests.append(request)
            case .reply(let reply): replies.append(reply)
            case .clip(let clip): clips.append(clip)
            case .chat(let chat): chats.append(chat)
            case .meeting(let meeting): meetings.append(meeting)
            case .drop(let drop): drops.append(drop)
            case .dropPart(let part): parts.append(part)
            case .deleted(.drop, let id): dropsGone.append((.drop, id))
            case .deleted(.dropPart, _): break
            case .deleted(.meeting, let id): libraryGone.append((.meeting, id))
            case .deleted(.clip, let id): libraryGone.append((.clip, id))
            case .deleted(.chat, let id): libraryGone.append((.chat, id))
            // The Mac trims its old replies; the phone keeps its own history of them.
            case .deleted(.request, _), .deleted(.reply, _): break
            case .deleted(let kind, let id): gone.append((kind, id))
            }
        }
        if !incoming.isEmpty || !deleted.isEmpty { tasks.store(incoming, deleted: deleted) }
        if !macList.isEmpty || !agents.isEmpty || !gone.isEmpty { macs.apply(macs: macList, agents: agents, deleted: gone) }
        if !requests.isEmpty || !replies.isEmpty {
            asks.store(requests: requests, replies: replies)
            GuideAlerts.check(replies)
            if asks.hasLiveGuide { watchForAnswers() }
        }
        if !drops.isEmpty || !parts.isEmpty || !dropsGone.isEmpty {
            self.drops.apply(drops: drops, parts: parts, deleted: dropsGone)
        }
        if !clips.isEmpty || !chats.isEmpty || !meetings.isEmpty || !libraryGone.isEmpty {
            library.apply(clips: clips, chats: chats, meetings: meetings, deleted: libraryGone)
        }
    }
}
