import ActivityKit
import Foundation
import NotchSync
import Observation
import UserNotifications
import WidgetKit

/// Your Macs as they sync in: battery, what's playing, coding agents. Read-only: each Mac writes
/// its own. Tells you when an agent starts waiting for you, and keeps the Live Activity current.
@MainActor @Observable
final class MacStore {
    private(set) var snapshot = MacSnapshot.read()
    /// Notify when an agent is waiting for you (asks for permission the first time it's turned on).
    var notifyWhenWaiting: Bool = UserDefaults.standard.bool(forKey: "notifyWhenWaiting") {
        didSet {
            UserDefaults.standard.set(notifyWhenWaiting, forKey: "notifyWhenWaiting")
            if notifyWhenWaiting { Task { await requestNotifications() } }
        }
    }
    /// Show agents in the Dynamic Island and on the Lock Screen while they work.
    var liveActivity: Bool = UserDefaults.standard.object(forKey: "agentLiveActivity") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(liveActivity, forKey: "agentLiveActivity")
            Task { await updateActivity(); await updateTimerActivity() }
        }
    }

    var mac: SyncMac? { snapshot.macs.max { $0.modified < $1.modified } }

    func apply(macs: [SyncMac], agents: [SyncAgent], deleted: [(SyncKind, String)]) {
        var next = snapshot
        for mac in macs {
            next.macs.removeAll { $0.id == mac.id }
            next.macs.append(mac)
        }
        let before = Dictionary(uniqueKeysWithValues: snapshot.agents.map { ($0.id, $0) })
        for agent in agents {
            next.agents.removeAll { $0.id == agent.id }
            next.agents.append(agent)
        }
        for (kind, id) in deleted {
            if kind == .agent { next.agents.removeAll { $0.id == id } }
            if kind == .mac {
                next.macs.removeAll { $0.id == id }
                next.agents.removeAll { $0.macID == id }
            }
        }
        // Each Mac lists the agents it shows. Others of it that are older than the list are
        // deletions this phone missed (its own copies outlived them); newer ones are newer news.
        for mac in macs {
            guard let ids = mac.agentIDs else { continue }
            let showing = Set(ids)
            next.agents.removeAll { $0.macID == mac.id && !showing.contains($0.id) && $0.modified < mac.modified }
        }
        guard next != snapshot else { return }
        snapshot = next
        next.write()
        WidgetCenter.shared.reloadAllTimelines()

        // Started waiting since we last heard: that's the moment to tell you.
        for agent in agents where agent.state == .waiting && before[agent.id]?.state != .waiting {
            notifyWaiting(agent)
        }
        Task {
            await updateActivity()
            await updateTimerActivity()
        }
    }

    // MARK: Notifications

    private func requestNotifications() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        if !granted { notifyWhenWaiting = false }
    }

    private func notifyWaiting(_ agent: SyncAgent) {
        guard notifyWhenWaiting else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(agent.toolName) is waiting for you"
        content.subtitle = agent.project
        content.body = agent.asksPermission
            ? "It wants to use a tool. Answer it on your Mac." + (agent.lastWords.map { " (\($0))" } ?? "")
            : (agent.lastWords ?? agent.title)
        content.sound = .default
        content.threadIdentifier = "agents"
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(identifier: "agent-\(agent.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: Live Activity

    /// Starts, updates or ends the Live Activity to match the agents. iOS only lets an app start
    /// one while it's open, so a run that begins with the app closed shows up once it's opened.
    func updateActivity() async {
        let active = snapshot.activeAgents
        guard liveActivity, ActivityAuthorizationInfo().areActivitiesEnabled, let top = active.first else {
            await Self.show(nil, macName: "")
            return
        }
        let state = AgentActivityAttributes.ContentState(
            working: snapshot.working.count, waiting: snapshot.waiting.count, tool: top.tool, toolName: top.toolName,
            title: top.title, project: top.project, lastWords: top.lastWords, asksPermission: top.asksPermission,
            since: active.map(\.updated).min() ?? top.updated)
        await Self.show(state, macName: mac?.name ?? "Mac")
    }

    /// The timer's Live Activity, from the Mac's record: started when a countdown is running there,
    /// ended when it isn't (finished, stopped). Moves when the end moves (paused and resumed).
    func updateTimerActivity() async {
        guard liveActivity, ActivityAuthorizationInfo().areActivitiesEnabled,
              let mac, let ends = mac.controls?.timerEnds, ends > Date() else {
            await Self.showTimer(nil, macName: "")
            return
        }
        await Self.showTimer(ends, macName: mac.name)
    }

    nonisolated private static func showTimer(_ ends: Date?, macName: String) async {
        let current = Activity<TimerActivityAttributes>.activities.first
        guard let ends else {
            await current?.end(nil, dismissalPolicy: .immediate)
            return
        }
        // Ten seconds either way is the same timer (the Mac rounds its end to ten seconds).
        if let current, abs(current.content.state.ends.timeIntervalSince(ends)) < 11 { return }
        let started = current?.content.state.started ?? Date()
        let content = ActivityContent(state: TimerActivityAttributes.ContentState(started: min(started, ends), ends: ends), staleDate: ends)
        if let current {
            await current.update(content)
        } else {
            _ = try? Activity.request(attributes: TimerActivityAttributes(macName: macName), content: content, pushType: nil)
        }
    }

    /// Off the main actor: ActivityKit's activities aren't Sendable, so they stay in one place.
    nonisolated private static func show(_ state: AgentActivityAttributes.ContentState?, macName: String) async {
        let current = Activity<AgentActivityAttributes>.activities.first
        guard let state else {
            await current?.end(nil, dismissalPolicy: .immediate)
            return
        }
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(30 * 60))
        if let current {
            await current.update(content)
        } else {
            _ = try? Activity.request(attributes: AgentActivityAttributes(macName: macName), content: content, pushType: nil)
        }
    }

    #if DEBUG
    /// Screenshots (`-NPDemo`): shown, never written or synced.
    func showDemo(_ snapshot: MacSnapshot) { self.snapshot = snapshot }
    #endif
}
