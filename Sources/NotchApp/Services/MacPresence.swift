import AppKit
import Combine
import Foundation
import NotchSync

/// What NotchApp on iPhone shows of this Mac: its coding agents (working, waiting for you) and the
/// Mac at a glance (battery, what's playing). Written to iCloud only when something visible changes,
/// encrypted like everything else. Off with Settings › Tasks & Notes › Show This Mac on iPhone.
@MainActor
final class MacPresence {
    static let shared = MacPresence()

    /// A random ID for this Mac, picked once: not a hardware ID.
    static let macID: String = {
        if let id = UserDefaults.standard.string(forKey: "syncMacID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "syncMacID")
        return id
    }()

    private(set) var agents: [String: SyncAgent] = [:]
    private(set) var mac: SyncMac?
    private var watching: AnyCancellable?
    private var settingsWatch: AnyCancellable?
    private var publishWork: DispatchWorkItem?

    var syncIDs: [SyncItemID] {
        agents.keys.map { SyncItemID(.agent, $0) } + (mac.map { [SyncItemID(.mac, $0.id)] } ?? [])
    }

    func value(_ item: SyncItemID) -> (any Syncable)? {
        switch item.kind {
        case .agent: agents[item.id]
        case .mac: mac?.id == item.id ? mac : nil
        default: nil
        }
    }

    /// With sync: follows the agents, battery and music, and the setting.
    func start() {
        guard watching == nil else { return }
        // Once AgentMonitor has looked and the first publish is out: clear what earlier launches left.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { Task { await MacSync.shared.sweepAgents() } }
        let agentsMonitor = AgentMonitor.shared, battery = BatteryMonitor.shared, media = MediaController.shared
        let settings = AppSettings.shared
        watching = Publishers.MergeMany(
            agentsMonitor.$sessions.map { _ in () }.eraseToAnyPublisher(),
            battery.$level.map { _ in () }.eraseToAnyPublisher(),
            battery.$isCharging.map { _ in () }.eraseToAnyPublisher(),
            battery.$isPluggedIn.map { _ in () }.eraseToAnyPublisher(),
            media.$title.map { _ in () }.eraseToAnyPublisher(),
            media.$isPlaying.map { _ in () }.eraseToAnyPublisher(),
            media.$artwork.map { _ in () }.eraseToAnyPublisher(),
            settings.$agentsEnabled.map { _ in () }.eraseToAnyPublisher(),
            settings.$iPhoneShowMac.map { _ in () }.eraseToAnyPublisher(),
            AgentUsageStore.shared.$archive.map { _ in () }.eraseToAnyPublisher(),
            // The Duo: low power, the network, the volume (the charge is above).
            battery.$lowPowerMode.map { _ in () }.eraseToAnyPublisher(),
            NetworkMonitor.shared.$info.map { _ in () }.eraseToAnyPublisher(),
            AudioOutputManager.shared.$level.map { _ in () }.eraseToAnyPublisher(),
            AudioOutputManager.shared.$muted.map { _ in () }.eraseToAnyPublisher(),
            // A Mac without a battery: the processor's load, which its Duo shows instead.
            SystemMonitor.shared.$snapshot.filter { _ in !battery.hasBattery }.map { _ in () }.eraseToAnyPublisher(),
            // The switches the phone's control cards show.
            KeepAwake.shared.$isActive.map { _ in () }.eraseToAnyPublisher(),
            KeepAwake.shared.$endsAt.map { _ in () }.eraseToAnyPublisher(),
            TimerStore.shared.$state.map { _ in () }.eraseToAnyPublisher(),
            ControlsService.shared.$darkMode.map { _ in () }.eraseToAnyPublisher(),
            ControlsService.shared.$micMuted.map { _ in () }.eraseToAnyPublisher(),
            SystemTweaks.shared.$nightShiftOn.map { _ in () }.eraseToAnyPublisher(),
            SystemTweaks.shared.$desktopIconsHidden.map { _ in () }.eraseToAnyPublisher(),
            DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))
                .receive(on: DispatchQueue.main).map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] in self?.schedule() }
        schedule()
        WakeInfo.shared.start()
    }

    func stop() {
        watching = nil
        publishWork?.cancel()
        publishWork = nil
        WakeInfo.shared.stop()
    }

    /// What waking this Mac takes changed (its address, the proxies), or it woke.
    func wakeChanged() { schedule() }

    /// Sends this Mac as it is now, without the usual two-second wait, and waits until iCloud has it
    /// or `within` has passed: for "asleep", in the moment before the Mac sleeps.
    func publishNow(within limit: Duration) async {
        guard watching != nil else { return }
        publishWork?.cancel()
        publishWork = nil
        publish()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await MacSync.shared.syncNow() }
            group.addTask { try? await Task.sleep(for: limit) }
            await group.next()
            group.cancelAll()
        }
    }

    /// At most every two seconds, with whatever is current then: a track skip or a burst of agent
    /// updates is one write, and a reading that ticks all the time (the volume being dragged, the
    /// processor) can't hold it off forever. Only what changed visibly is sent (`publish`).
    private func schedule() {
        guard publishWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.publishWork = nil
                self?.publish()
            }
        }
        publishWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// The agents last sent to the phone, kept across launches.
    private static let publishedKey = "iPhonePublishedAgents"

    private func publish() {
        let settings = AppSettings.shared
        var changed: [SyncItemID] = []
        var removed: [SyncItemID] = []

        // Agents: the ones working or waiting, and the ones idle in the last half hour.
        var next: [String: SyncAgent] = [:]
        if settings.iPhoneShowMac && settings.agentsEnabled {
            let recent = Date().addingTimeInterval(-30 * 60)
            for session in AgentMonitor.shared.sessions.prefix(12) where session.state != .idle || session.updated > recent {
                var agent = Self.agent(session)
                if let before = agents[agent.id], before.sameContent(as: agent) {
                    agent = before
                } else {
                    changed.append(SyncItemID(.agent, agent.id))
                }
                next[agent.id] = agent
            }
        }
        // Gone since the last look, and gone since before NotchApp last quit (or crashed): those
        // records stay in iCloud, and on the phone, until this Mac deletes them.
        let published = Set(UserDefaults.standard.stringArray(forKey: Self.publishedKey) ?? []).union(agents.keys)
        removed += published.filter { next[$0] == nil }.map { SyncItemID(.agent, $0) }
        agents = next
        UserDefaults.standard.set(Array(next.keys), forKey: Self.publishedKey)

        // This Mac. Hidden: its record goes, and its agents with it.
        if settings.iPhoneShowMac {
            let next = currentMac()
            if mac.map({ !$0.sameContent(as: next) }) ?? true {
                mac = next
                changed.append(SyncItemID(.mac, next.id))
            }
        } else if let old = mac {
            mac = nil
            removed.append(SyncItemID(.mac, old.id))
        }

        MacSync.shared.changed(changed)
        MacSync.shared.deleted(removed)
    }

    private func currentMac() -> SyncMac {
        let battery = BatteryMonitor.shared, media = MediaController.shared
        let playing = media.title.isEmpty ? nil
            : SyncMac.Playing(title: media.title, artist: media.artist, app: media.appName, isPlaying: media.isPlaying,
                              artwork: artworkJPEG(media.artwork))
        return SyncMac(id: Self.macID, name: Host.current().localizedName ?? "Mac",
                       // In steps of 5: the phone doesn't need every percent, and iCloud doesn't need the writes.
                       battery: battery.hasBattery ? Int((Double(battery.level) / 5).rounded()) * 5 : nil,
                       charging: battery.isCharging, pluggedIn: battery.isPluggedIn, playing: playing,
                       agentsOn: AppSettings.shared.agentsEnabled, usage: usageToday(), duo: DuoGlyph.current.forSync,
                       usageHours: usageHours(), controls: controls(), agentIDs: agents.keys.sorted(),
                       wake: WakeInfo.shared.current)
    }

    /// The switches as they are now, read straight from the system (the services' own copies are
    /// only refreshed when the notch shows them).
    private func controls() -> SyncMac.Controls {
        let awake = KeepAwake.shared, timer = TimerStore.shared
        let dark = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark"
        // To ten seconds: the end doesn't move, but each reading of it differs by a hair.
        func steady(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 10).rounded() * 10) }
        let counting = timer.state == .running && timer.runningMode != .stopwatch
        return SyncMac.Controls(darkMode: dark, micMuted: ControlsService.inputMuted,
                                nightShift: NightShift.isEnabled ?? SystemTweaks.shared.nightShiftOn,
                                desktopIconsHidden: SystemTweaks.shared.desktopIconsHidden,
                                awake: awake.isActive, awakeUntil: awake.isActive ? awake.endsAt.map(steady) : nil,
                                timerEnds: counting ? steady(Date().addingTimeInterval(timer.displaySeconds)) : nil)
    }

    /// Today's value by the hour, to ten cents, for the bars under the total.
    private func usageHours() -> [Double]? {
        guard AppSettings.shared.agentsEnabled else { return nil }
        let series = AgentUsageStore.shared.summary(.today).series.map { ($0.cost * 10).rounded() / 10 }
        return series.contains { $0 > 0 } ? series : nil
    }

    /// The cover as a small JPEG, made once per image (a publish otherwise re-encodes it each time).
    private func artworkJPEG(_ image: NSImage?) -> Data? {
        guard let image else { return nil }
        if let cached = artworkCache, cached.image === image { return cached.data }
        let side = 120
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        // Filled to the square, cropped from the middle, as the notch shows it.
        let size = image.size
        let scale = CGFloat(side) / max(1, min(size.width, size.height))
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        image.draw(in: CGRect(x: (CGFloat(side) - drawn.width) / 2, y: (CGFloat(side) - drawn.height) / 2,
                              width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
        artworkCache = (image, data)
        return data
    }
    private var artworkCache: (image: NSImage, data: Data?)?

    /// Today's tokens and cost per tool, rounded so a busy agent doesn't mean a write a minute.
    private func usageToday() -> [SyncMac.Usage]? {
        guard AppSettings.shared.agentsEnabled else { return nil }
        let tools = AgentUsageStore.shared.summary(.today).tools.filter { $0.tokens.total > 0 }
        func round(_ n: Int) -> Int { Int((Double(n) / 10_000).rounded()) * 10_000 }
        return tools.map { tool in
            let plan = AgentUsageStore.shared.plan(for: tool.tool)
            return SyncMac.Usage(tool: tool.tool.rawValue, toolName: tool.tool.name,
                                 tokens: round(tool.tokens.total), cost: (tool.cost * 10).rounded() / 10,
                                 output: round(tool.tokens.output), cached: round(tool.tokens.cacheRead),
                                 plan: plan?.name, planMonthly: plan?.monthly, planIsAPI: plan?.isAPI)
        }
    }

    private static func agent(_ session: AgentMonitor.Session) -> SyncAgent {
        let state: SyncAgent.State = switch session.state {
        case .working: .working
        case .waiting: .waiting
        case .idle: .idle
        }
        return SyncAgent(id: session.id, tool: session.tool.rawValue, toolName: session.tool.name, title: session.title,
                         project: session.project, state: state, asksPermission: session.asksPermission,
                         lastWords: session.lastWords.map { String($0.prefix(400)) }, model: session.model,
                         updated: session.updated, macID: macID)
    }
}
