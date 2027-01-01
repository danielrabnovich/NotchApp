import AppKit
import Combine
import Foundation
import IOKit.pwr_mgt
import NotchSync

/// What NotchApp on iPhone asks of this Mac, answered here:
/// - Ask: NotchApp's Search (an answer with sources, files, the weather, "timer 25 min"), as in the
///   chat window, but never about the screen.
/// - Agent: a Guide agent, with its fixed set of tools; its steps and result go back as it works.
/// - Command: one of a short fixed list (music, Keep Awake, the timer, stopping agents).
/// - Guide: Guide working on the screen a step at a time, each step OK'd on the phone (GuideRemote),
///   only when Let iPhone use Guide on this Mac is on.
/// Requests come through the person's own iCloud (end-to-end encrypted). Settings › iPhone Link ›
/// Let iPhone Ask This Mac turns it off. Coding agents' permission prompts are never answered from the phone.
@MainActor
final class PhoneRequests {
    static let shared = PhoneRequests()

    private(set) var replies: [UUID: SyncReply] = [:]
    /// Questions and answers per conversation, for follow-ups.
    private var conversations: [UUID: [(question: String, answer: String)]] = [:]
    private var agentWatch: AnyCancellable?
    /// Agent ID → the request it answers.
    private var agentRequests: [UUID: UUID] = [:]
    private var lastSent: [UUID: Date] = [:]
    private var pendingSend: [UUID: DispatchWorkItem] = [:]

    /// Requests already answered (or turned down), so a re-fetch doesn't run one twice.
    private var handled: [String] {
        get { UserDefaults.standard.stringArray(forKey: "phoneRequestsHandled") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(300)), forKey: "phoneRequestsHandled") }
    }

    /// Requests made here rather than on the phone: Guide walkthroughs handed over to it.
    private var own: [UUID: SyncRequest] = [:]

    var syncIDs: [SyncItemID] {
        replies.keys.map { SyncItemID(.reply, $0.uuidString) } + own.keys.map { SyncItemID(.request, $0.uuidString) }
    }

    func reply(_ id: String) -> SyncReply? { UUID(uuidString: id).flatMap { replies[$0] } }
    func ownRequest(_ id: String) -> SyncRequest? { UUID(uuidString: id).flatMap { own[$0] } }

    /// A Guide walkthrough on the Mac, carried on from the phone: a run like one asked for there,
    /// in a new conversation that shows up in the phone's Ask, with each step OK'd there.
    func handToPhone(goal: String, done: [String]) {
        let request = SyncRequest(conversation: UUID(), mode: .guide, text: goal, macID: MacPresence.macID)
        own[request.id] = request
        if own.count > 20, let oldest = own.values.min(by: { $0.created < $1.created }) { own[oldest.id] = nil }
        handled.append(request.syncID)
        MacSync.shared.changed([SyncItemID(.request, request.syncID)])
        DebugHooks.log("Phone: handing “\(goal.prefix(120))” to iPhone")
        GuideRemote.shared.start(request, done: done)
    }

    // MARK: Taking requests

    /// When a request last came from an iPhone: Settings › iPhone Link shows it.
    static var lastHeard: Date? { UserDefaults.standard.object(forKey: "iPhoneLastHeard") as? Date }

    func receive(_ requests: [SyncRequest]) {
        if let newest = requests.map(\.created).max(), newest > (Self.lastHeard ?? .distantPast) {
            UserDefaults.standard.set(min(newest, Date()), forKey: "iPhoneLastHeard")
        }
        for request in requests.sorted(by: { $0.created < $1.created }) {
            guard request.macID == nil || request.macID == MacPresence.macID,
                  !handled.contains(request.syncID) else { continue }
            handled.append(request.syncID)
            let age = Date().timeIntervalSince(request.created)
            guard age < 24 * 3600 else { continue } // Long gone: not worth a word.
            guard AppSettings.shared.iPhoneRequests else {
                answer(request, state: .failed, text: "Asking this Mac from iPhone is off in NotchApp's Settings › iPhone Link.")
                continue
            }
            guard age < 15 * 60 else {
                // The Mac was asleep or away: running an old command now would surprise.
                answer(request, state: .failed, text: "Your Mac only saw this \(Int(age / 60)) minutes later, so it didn't run it. Ask again if you still want it.")
                continue
            }
            DebugHooks.log("Phone: \(request.mode.rawValue) “\(request.text.prefix(120))”")
            switch request.mode {
            case .ask: ask(request)
            case .agent: Task { await startAgent(request) }
            case .command where request.command == .guideAnswer: GuideRemote.shared.answer(request)
            case .command: run(request)
            case .guide: GuideRemote.shared.start(request)
            }
        }
    }

    // MARK: Ask

    private func ask(_ request: SyncRequest) {
        if RecallSearch.looksLikeRecall(request.text) && !AppSettings.shared.iPhoneRecall {
            answer(request, state: .failed, text: "Searching Recall from iPhone is off. Turn it on in NotchApp's Settings › iPhone Link on your Mac.")
            return
        }
        answer(request, state: .working, stage: "Thinking")
        // Carrying on a chat from the Mac's chat window: what was said there comes first.
        if conversations[request.conversation] == nil, let saved = ChatStore.shared.history.first(where: { $0.id == request.conversation }) {
            var pairs: [(String, String)] = []
            var question: String?
            for line in saved.lines {
                if line.user { question = line.said } else if let q = question { pairs.append((q, line.text)); question = nil }
            }
            conversations[request.conversation] = pairs
        }
        let past = conversations[request.conversation] ?? []
        let transcript = past.isEmpty ? nil
            : past.map { "User: \($0.question)\n\nAssistant: \(String($0.answer.prefix(2000)))" }.joined(separator: "\n\n")
        _ = AITool.$current.withValue(.search) {
            AssistantStore.shared.runForChat(request.text, conversation: transcript, after: past.last?.answer, allowScreen: false) { job in
                PhoneRequests.shared.update(request, from: job)
            }
        }
    }

    private func update(_ request: SyncRequest, from job: AssistantStore.Job) {
        let text = ChatStore.Message.words(for: job)
        let sources = job.sources.prefix(8).map { SyncReply.Source(title: $0.title, url: $0.url) }
        let files = job.files.prefix(12).map(\.url.lastPathComponent)
        switch job.state {
        case .running(let stage):
            answer(request, state: .working, stage: stage, text: text, sources: Array(sources), files: Array(files))
        case .done:
            answer(request, state: .done, text: text.isEmpty ? "Done." : text, sources: Array(sources), files: Array(files))
            conversations[request.conversation, default: []].append((request.text, text))
        case .failed(let error):
            answer(request, state: .failed, text: error)
        }
    }

    // MARK: Agents

    private func startAgent(_ request: SyncRequest) async {
        do {
            let title = String(request.text.prefix(48))
            let agent = try await GuideAgents.shared.start(title: title, task: request.text)
            agentRequests[agent.id] = request.id
            answer(request, state: .working, stage: "Started: \(agent.title)")
            watchAgents()
        } catch {
            answer(request, state: .failed, text: error.localizedDescription)
        }
    }

    private func watchAgents() {
        guard agentWatch == nil else { return }
        agentWatch = GuideAgents.shared.$agents.sink { agents in
            Task { @MainActor in PhoneRequests.shared.agentsChanged(agents) }
        }
    }

    private func agentsChanged(_ agents: [GuideAgents.Agent]) {
        for agent in agents {
            guard let requestID = agentRequests[agent.id], let reply = replies[requestID] else { continue }
            let request = SyncRequest(id: requestID, conversation: reply.conversation, mode: .agent, text: agent.task)
            switch agent.state {
            case .working:
                answer(request, state: .working, stage: agent.status)
            case .done, .failed, .stopped:
                let folder = GuideAgents.shared.folder(of: agent)
                let result = (try? String(contentsOf: folder.appendingPathComponent("result.md"), encoding: .utf8))
                let made = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                    .filter { $0 != "agent.json" && !$0.hasPrefix(".") }.sorted()
                let text = (result ?? agent.summary ?? agent.status).prefix(20_000)
                answer(request, state: agent.state == .done ? .done : .failed, text: String(text), files: made)
                agentRequests[agent.id] = nil
            }
        }
        if agentRequests.isEmpty { agentWatch = nil }
    }

    // MARK: Commands

    /// Turns the display on and keeps the Mac from dozing straight off again, for half a minute.
    private static func wakeDisplay() {
        var id: IOPMAssertionID = 0
        guard IOPMAssertionDeclareUserActivity("NotchApp: woken from iPhone" as CFString, kIOPMUserActiveLocal, &id) == kIOReturnSuccess else { return }
        DebugHooks.log("Phone: woke the display")
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { IOPMAssertionRelease(id) }
    }

    private func run(_ request: SyncRequest) {
        guard let command = request.command else {
            answer(request, state: .failed, text: "This Mac's NotchApp doesn't know that command yet. Update it.")
            return
        }
        let done: String
        switch command {
        case .playPause:
            MediaController.shared.togglePlayPause()
            done = MediaController.shared.title.isEmpty ? "Play/pause sent." : "Play/pause: \(MediaController.shared.title)"
        case .nextTrack:
            MediaController.shared.nextTrack()
            done = "Skipped to the next track."
        case .previousTrack:
            MediaController.shared.previousTrack()
            done = "Back a track."
        case .keepAwake:
            // A length in minutes from the phone ("0": no end); an hour from phones before that.
            let minutes = Int(request.text.trimmingCharacters(in: .whitespaces)) ?? 60
            let length: KeepAwake.Length = minutes <= 0 ? .indefinitely : .minutes(minutes)
            KeepAwake.shared.start(length)
            done = minutes <= 0 ? "Your Mac stays awake until you turn it off." : "Your Mac stays awake for \(length.label)."
        case .stopKeepAwake:
            KeepAwake.shared.stop()
            done = "Keep Awake is off."
        case .timer25:
            let timer = TimerStore.shared
            timer.reset()
            timer.mode = .timer
            let minutes = min(max(Int(request.text.trimmingCharacters(in: .whitespaces)) ?? 25, 1), 1440)
            timer.timerMinutes = minutes
            timer.start()
            done = "A \(KeepAwake.Length.minutes(minutes).label) timer is running in the notch."
        case .stopTimer:
            TimerStore.shared.reset()
            done = "Timer stopped."
        case .setClipboard:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(request.text, forType: .string)
            done = "On your Mac's clipboard."
        case .darkMode, .muteMic, .nightShift, .desktopIcons:
            done = flip(command, to: request.text)
        case .lockScreen:
            ControlsService.shared.lockScreen()
            done = "Your Mac is locked."
        case .sleep:
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["sleepnow"]
            try? p.run()
            done = "Your Mac is going to sleep."
        case .emptyTrash:
            done = "Emptying the Trash…"
            ControlsService.shared.emptyTrashNow { [weak self] ok in
                self?.answer(request, state: ok ? .done : .failed,
                             text: ok ? "The Trash is empty." : "Allow NotchApp to control Finder on the Mac (Privacy & Security › Automation).")
            }
            answer(request, state: .working, stage: done)
            return
        case .ring:
            ring()
            done = "Your Mac is playing a sound."
        case .stopAgents:
            let working = GuideAgents.shared.working
            working.forEach { GuideAgents.shared.stop($0) }
            done = working.isEmpty ? "No agents were running." : "Stopped \(working.count) agent\(working.count == 1 ? "" : "s")."
        case .guideAnswer:
            GuideRemote.shared.answer(request) // Normally routed before here; answered by the run itself.
            return
        case .wake:
            // iCloud's push woke the Mac in the background to deliver this; now the display, as a key
            // press would. Not for a request that took minutes to get here (held until a later wake,
            // say): a screen lighting up long after anyone asked would only surprise.
            if Date().timeIntervalSince(request.created) < 180 {
                Self.wakeDisplay()
                done = "Your Mac is awake."
            } else {
                done = "Your Mac got the request late, so it left the screen off."
            }
        }
        answer(request, state: .done, text: done)
    }

    /// A switch from the phone: to "on" or "off" when it says which (so a second tap from a stale
    /// screen doesn't undo the first), else the other way.
    private func flip(_ command: SyncRequest.Command, to target: String) -> String {
        let controls = ControlsService.shared, tweaks = SystemTweaks.shared
        controls.refresh()
        tweaks.refresh()
        let current: Bool = switch command {
        case .darkMode: controls.darkMode
        case .muteMic: controls.micMuted
        case .nightShift: tweaks.nightShiftOn
        default: tweaks.desktopIconsHidden
        }
        let want = target == "on" ? true : target == "off" ? false : !current
        if want != current {
            switch command {
            case .darkMode: controls.toggleDarkMode()
            case .muteMic: controls.toggleMic()
            case .nightShift: tweaks.toggleNightShift()
            default: tweaks.toggleDesktopIcons()
            }
        }
        return switch command {
        case .darkMode: want ? "Dark Mode is on." : "Dark Mode is off."
        case .muteMic: want ? "The microphone is muted." : "The microphone is on."
        case .nightShift: want ? "Night Shift is on." : "Night Shift is off."
        default: want ? "Desktop icons are hidden." : "Desktop icons are back."
        }
    }

    /// A few seconds of a chime loud enough to follow, at the volume the Mac is set to.
    private func ring() {
        guard let sound = NSSound(named: "Glass") else { return }
        ringing?.cancel()
        ringing = Task { @MainActor in
            for _ in 0..<6 where !Task.isCancelled {
                sound.stop()
                sound.play()
                try? await Task.sleep(for: .milliseconds(900))
            }
        }
    }
    private var ringing: Task<Void, Never>?

    // MARK: Replying

    /// A Guide run's step (GuideRemote). A step waiting for an answer, and the end, go out at once.
    func guideUpdate(_ request: SyncRequest, state: SyncReply.State, step: GuideStep, text: String = "") {
        let reply = SyncReply(id: request.id, conversation: request.conversation, state: state, stage: step.say, text: text,
                              guide: step, macID: MacPresence.macID)
        replies[request.id] = reply
        trimOld()
        send(request.id, now: state != .working || step.awaiting)
    }

    private func answer(_ request: SyncRequest, state: SyncReply.State, stage: String? = nil, text: String = "",
                        sources: [SyncReply.Source] = [], files: [String] = []) {
        let reply = SyncReply(id: request.id, conversation: request.conversation, state: state, stage: stage, text: text,
                              sources: sources, files: files, macID: MacPresence.macID)
        replies[request.id] = reply
        trimOld()
        send(request.id, now: state != .working)
    }

    /// Progress goes out at most every second and a half; the end at once.
    private func send(_ id: UUID, now: Bool) {
        pendingSend[id]?.cancel()
        let since = Date().timeIntervalSince(lastSent[id] ?? .distantPast)
        if now || since > 1.5 {
            lastSent[id] = Date()
            MacSync.shared.changed([SyncItemID(.reply, id.uuidString)])
            if now { Task { await MacSync.shared.syncNow() } }
            return
        }
        let work = DispatchWorkItem { MainActor.assumeIsolated { PhoneRequests.shared.send(id, now: false) } }
        pendingSend[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 - since, execute: work)
    }

    /// Keeps the last 60 replies; older ones are deleted everywhere (the phone keeps its own copy).
    private func trimOld() {
        guard replies.count > 60 else { return }
        let old = replies.values.sorted { $0.modified < $1.modified }.prefix(replies.count - 60)
        for reply in old { replies[reply.id] = nil }
        MacSync.shared.deleted(old.map { SyncItemID(.reply, $0.id.uuidString) })
    }
}
