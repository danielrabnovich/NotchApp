import NotchDesign
import CloudKit
import NotchSync
import AVFoundation
import AppKit
import NotchKit
import SwiftUI
import Security

/// Developer hooks for previewing states without touching the mouse.
/// Enable with: defaults write com.notchapp.NotchApp debugHooks -bool YES
/// Then: swift scripts/debug.swift open home | close | volume 0.5 | snapshot /tmp/x.png …
///
/// Commands arrive as distributed notifications, which any app on the Mac can post (sandboxed ones
/// too), so each must start with a token NotchApp writes at launch to a file only this user can
/// read (`tokenFile`); scripts/debug.swift adds it. The log is private to this user as well.
@MainActor
enum DebugHooks {
    static let name = Notification.Name("com.notchapp.debug")
    /// While pinned, the mouse tracker won't close the notch.
    static var pinned = false

    /// ~/Library/Logs/NotchApp/debug.log: searches, answers and screen questions go in it, so it's
    /// readable only by this user (not /tmp, which every account can read).
    nonisolated static let logFile: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/NotchApp/debug.log")

    nonisolated static let tokenFile: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/NotchApp/debug-token")

    /// Appends a line to the debug log when debug hooks are enabled.
    /// The quick-drop stack stays fanned out as if hovered (`stackhover`).
    static var holdStack = false

    /// The line is only built when the log is on (it's an autoclosure): 130-odd call sites built
    /// theirs on every call before, some doing real work for it. Each line starts with the time and
    /// the app's memory (physical footprint, as Activity Monitor shows it), so a jump in memory
    /// lines up with what was happening.
    nonisolated static func log(_ line: @autoclosure () -> String) {
        guard UserDefaults.standard.bool(forKey: "debugHooks") else { return }
        let text = line()
        let stamp = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
            .secondFraction(.fractional(3)).locale(Locale(identifier: "en_GB")))
        let data = Data("\(stamp) [\(footprintMB())M] \(text)\n".utf8)
        logLock.withLock {
            let fm = FileManager.default
            // Kept to a few MB: the previous one is kept beside it as debug.1.log.
            if let size = (try? fm.attributesOfItem(atPath: logFile.path)[.size] as? Int), size > 8 << 20 {
                let old = logFile.deletingPathExtension().appendingPathExtension("1.log")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: logFile, to: old)
            }
            if let h = try? FileHandle(forWritingTo: logFile) { h.seekToEndOfFile(); h.write(data); try? h.close(); return }
            try? fm.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
            fm.createFile(atPath: logFile.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    /// Lines from several threads at once used to interleave.
    private nonisolated static let logLock = NSLock()

    /// The app's physical footprint in MB (what Activity Monitor's Memory column shows).
    nonisolated static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : -1
    }

    private static var token = ""

    static func install(controllers: @escaping () -> [NotchWindowController]) {
        #if NOTCH_DEBUG
        guard UserDefaults.standard.bool(forKey: "debugHooks") else {
            try? FileManager.default.removeItem(at: tokenFile)
            return
        }
        // A fresh secret each launch, in a file only this user can read.
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return }
        token = bytes.map { String(format: "%02x", $0) }.joined()
        let fm = FileManager.default
        try? fm.removeItem(at: tokenFile)
        guard fm.createFile(atPath: tokenFile.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600]) else { return }
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { note in
            let raw = note.object as? String ?? ""
            MainActor.assumeIsolated {
                // "<token> <command>": anything without the token is ignored.
                guard let space = raw.firstIndex(of: " "), !token.isEmpty,
                      constantTimeEqual(String(raw[..<space]), token) else { return }
                run(String(raw[raw.index(after: space)...]), controllers())
            }
        }
        #else
        // Public builds carry no debug commands; a token left by an earlier build goes.
        _ = controllers
        try? FileManager.default.removeItem(at: tokenFile)
        #endif
    }

    #if NOTCH_DEBUG
    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func run(_ command: String, _ controllers: [NotchWindowController]) {
        let parts = command.split(separator: " ").map(String.init)
        guard let verb = parts.first, let c = controllers.first else { return }
        switch verb {
        case "pin": pinned = parts[safe: 1] != "0"
        case "open": c.viewModel.open(tab: parts.count > 1 ? NotchTab(rawValue: parts[1]) : nil, takeKeyboard: false)
        case "openkey": c.viewModel.open(tab: parts.count > 1 ? NotchTab(rawValue: parts[1]) : nil, reason: .keyboard)
        case "addtask": TaskStore.shared.add(title: parts.dropFirst().joined(separator: " "))
        case "done": if let t = TaskStore.shared.open.first { TaskStore.shared.setDone(t.id, true) }
        case "phoneask": // phoneask <text>: as if NotchApp on iPhone asked it (logs the reply when it's done)
            let request = SyncRequest(conversation: UUID(), mode: .ask, text: parts.dropFirst().joined(separator: " "))
            PhoneRequests.shared.receive([request])
            Task { @MainActor in
                for _ in 0..<60 {
                    try? await Task.sleep(for: .seconds(1))
                    if let reply = PhoneRequests.shared.reply(request.syncID), reply.state != .working {
                        log("PHONE \(reply.state.rawValue): \(reply.text.prefix(300))")
                        return
                    }
                }
                log("PHONE no answer in a minute")
            }
        case "cloudcheck": // cloudcheck: what's in NotchApp's iCloud zone, read directly (not through the sync engine)
            Task {
                let db = CKContainer(identifier: MacSync.containerID).privateCloudDatabase
                do {
                    let zones = try await db.allRecordZones().map(\.zoneID.zoneName)
                    let changes = try await db.recordZoneChanges(inZoneWith: RecordCodec.zoneID, since: nil)
                    let types = changes.modificationResultsByID.values.compactMap { try? $0.get().record.recordType }
                    log("CLOUD zones=\(zones) records=\(types.count) types=\(Dictionary(grouping: types, by: { $0 }).mapValues(\.count)) deleted=\(changes.deletions.count) status=\(MacSync.shared.status)")
                } catch {
                    log("CLOUD error \(error)")
                }
            }
        case "deletetask": // deletetask <exact title>: every task with that title, open or done
            let title = parts.dropFirst().joined(separator: " ")
            for task in TaskStore.shared.tasks where task.title == title { TaskStore.shared.delete(task.id) }
        case "page": // page <offset>: holds the pages there, as a finger would; "page release" lets go
            if parts[safe: 1] == "release" { c.viewModel.slide(to: c.viewModel.tab, velocity: 0) } else {
                c.viewModel.ensureNeighbors()
                c.viewModel.pager.drag(to: CGFloat(Double(parts[safe: 1] ?? "0") ?? 0))
            }
        case "pager": log(c.viewModel.pager.debugState)
        case "drag":
            // drag files <path…>: the drop bins as for those files (one-drop conversions included)
            c.viewModel.dragPreview = DragPreview(taskTitle: "Reply to Sarah about the Q3 budget", hasFiles: parts[safe: 1] == "files", icon: "envelope.fill",
                                                  files: parts.dropFirst(2).map { URL(fileURLWithPath: $0) })
            c.viewModel.isDragActive = parts[safe: 1] != "0"
        case "duesoon":
            TaskStore.shared.add(TaskItem(title: "Send updated deck to Sarah", due: Date().addingTimeInterval(95 * 60)))
        case "brief": BriefingService.shared.maybeShowBrief(force: true)
        case "hooksfile": // hooksfile <path> on|off: Claude Code hooks written into that settings file instead of the real one
            do { try AgentHooks.write(parts[safe: 2] != "off", to: URL(fileURLWithPath: parts[safe: 1] ?? "")); log("HOOKS ok") } catch { log("HOOKS \(error)") }
        case "agentlive": log("AGENTLIVE \(AgentHooks.shared.live)")
        case "ghfake": GitHubService.shared.simulate(fail: parts[safe: 1] == "fail") // ghfake [fail]: a pretend Actions run on the ring
        case "ghfollow": // ghfollow <owner/repo> <sha> <branch>: follow a real commit's runs
            if parts.count >= 4 { GitHubService.shared.follow(repo: parts[1], sha: parts[2], branch: parts[3]) }
        case "vercelfake": VercelService.shared.simulate(fail: parts[safe: 1] == "fail") // vercelfake [fail]: a pretend two-project build
        case "linearfake": LinearService.shared.simulate()
        case "cmdk": log("CMDK \(ActionPanel.shared.toggle()) \(ActionPanel.shared.actions.map(\.title))") // ⌘K over Search's highlighted result
        case "nooverlay": NotchPresenter.shared.dismissOverlay(close: false) // takes down a Prompt or brief over the open notch
        case "devstate":
            log("VERCEL \(VercelService.shared.connection) recent=\(VercelService.shared.recent.count) followed=\(VercelService.shared.followed.map { "\($0.title) \($0.ring.jobsDone)/\($0.ring.jobsTotal)" })")
            log("LINEAR \(LinearService.shared.connection) mine=\(LinearService.shared.mine.map(\.identifier)) notices=\(LinearService.shared.notices.count)")
        case "ghstate":
            let g = GitHubService.shared
            log("GITHUB \(g.connection) inbox=\(g.inbox.count) pulls=\(g.pulls.map(\.id)) needsYou=\(g.needsYouCount) runs=\(g.runs.map { "\($0.id) \($0.ring.done)/\($0.ring.total) \($0.ring.outcome)" })")
        case "tipnote": // tipnote glanceClicked|glanceHeld|shelfDrop|trayShaken|copied|clipboardOpened [count]
            let events: [String: Tips.Event] = ["glanceClicked": .glanceClicked, "glanceHeld": .glanceHeld, "shelfDrop": .shelfDrop,
                                                "trayShaken": .trayShaken, "copied": .copied, "clipboardOpened": .clipboardOpened]
            if let event = events[parts[safe: 1] ?? ""] { for _ in 0..<(Int(parts[safe: 2] ?? "") ?? 1) { Tips.shared.note(event) } }
        case "state":
            log("STATE appActive=\(NSApp.isActive) panelKey=\(c.panelContentView?.window?.isKeyWindow ?? false) frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")")
        case "frames":
            if parts[safe: 1] == "stop" { FrameProbe.shared.stop() } else { FrameProbe.shared.start(view: c.panelContentView) }
        case "swipe": c.simulateSwipe(left: parts[safe: 1] != "right")
        case "webshelf":
            if let job = AssistantStore.shared.current, let first = job.sources.first {
                ShelfStore.shared.addLink(first.url, title: first.title)
                ShelfStore.shared.addAnswer(question: job.query, answer: job.answer ?? "", sources: job.sources)
            }
        case "clear": AssistantStore.shared.clear()
        case "ask": AssistantStore.shared.run(parts.dropFirst().joined(separator: " "))
        case "routelearn": // routelearn <route> <query…>: as if that search had been sent there by hand
            if let to = parts[safe: 1].flatMap(AssistantStore.Route.init(rawValue:)) {
                let q = parts.dropFirst(2).joined(separator: " ")
                Task { @MainActor in
                    let routed = await Router.route(q, useAI: true)
                    RoutingMemory.shared.record(q, from: routed.understanding.route, to: to)
                }
            }
        case "routelearned": // routelearned: what's been learned, and the last retraining
            Task { @MainActor in
                let m = RoutingMemory.shared
                DebugHooks.log("ROUTELEARNED \(m.learned.count): " + m.learned.map { "\($0.query) → \($0.route) ×\($0.count)" }.joined(separator: " | ")
                               + " || \(m.lastTraining ?? "not retrained") || personal model: \(m.personalModel != nil)")
            }
        case "fixtures": // fixtures <edge.json> | off: Search sees that file's made-up events, notes and files until "off"
            if parts[safe: 1] == "off" { PersonalContext.fixtures = nil }
            else if let data = try? Data(contentsOf: URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))),
                    let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let fixtures = root["fixtures"] as? [String: [String]] {
                PersonalContext.fixtures = fixtures.flatMap { kind, titles in
                    titles.compactMap { t in PersonalMatch.Kind(rawValue: kind).map { PersonalContext.Item(kind: $0, title: t, detail: "Fri, Dec 19") } }
                }
            }
        case "spares": log("SPARES waiting \(CLIAgent.Spares.shared.waiting)")
        case "parts": // parts <bom file>: buys it (PartsShopper), as Search would
            if parts.count >= 2, let bom = try? String(contentsOfFile: parts[1], encoding: .utf8) {
                Task { @MainActor in PartsShopper.shared.start(bom) }
            }
        case "partsbom": // partsbom <file>: how the list reads, nothing bought
            if parts.count >= 2, let bom = try? String(contentsOfFile: parts[1], encoding: .utf8) {
                for l in BOM.parse(bom) { log("BOM \(l.qty) × \(l.mpn ?? "-") | \(l.about)") }
                Task { @MainActor in log("BOM request: \(String(describing: PartsShopper.request(from: bom)).prefix(40))") }
            }
        case "partscart": // partscart <digikey|mouser|lcsc>: what the shop window reads in that cart
            if parts.count >= 2, let site = PartsShopper.Site(rawValue: parts[1]) {
                Task { @MainActor in await PartsShopper.shared.logCart(site) }
            }
        case "partsonly": // partsonly digikey,mouser (or "all")
            Task { @MainActor in
                PartsShopper.onlySites = parts.count < 2 || parts[1] == "all" ? nil
                    : Set(parts[1].split(separator: ",").compactMap { PartsShopper.Site(rawValue: String($0)) })
            }
        case "unsloth": // unsloth use (Search on it, and start it) | start | stop
            Task { @MainActor in
                let u = UnslothServer.shared
                u.refresh()
                if parts[safe: 1] == "use" { u.use(everywhere: false) }
                if parts[safe: 1] == "stop" { u.stop() } else { u.start() }
                log("UNSLOTH \(parts[safe: 1] ?? "start") \(u.chosen)")
            }
        case "partsstop": Task { @MainActor in PartsShopper.shared.stop() }
        case "partsgo": Task { @MainActor in PartsShopper.shared.carryOn() }
        case "partsstate":
            Task { @MainActor in
                let s = PartsShopper.shared
                log("PARTS \(s.phase) · \(s.status) · reader \(s.readerName)")
                for p in s.parts { log("PARTS  \(p.qty)× \(p.title): \(p.state) buy \(p.buySite?.name ?? "-") \(p.buyQty) $\(p.buyTotal) offers \(p.offers.values.map { "\($0.site.name) \($0.breaks.first.map { "\($0.qty)@\($0.price)" } ?? "")" })") }
                for p in s.plan { log("PARTS  plan \(p.site.name): \(p.count) parts $\(p.parts) + $\(p.shipping)") }
            }
        case "knownbench": // knownbench <known.jsonl> <out.tsv>: KnownAnswer on each question with the current model, nothing searched
            if parts.count >= 3 {
                let input = URL(fileURLWithPath: parts[1]), output = URL(fileURLWithPath: parts[2])
                Task { @MainActor in
                    let lines = (try? String(contentsOf: input, encoding: .utf8))?.split(separator: "\n") ?? []
                    var out = "q\twant_search\tkeywords\tneeds_web\toutcome\tms\ttext\n"
                    for line in lines {
                        guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                              let q = row["q"] as? String else { continue }
                        let started = Date()
                        // As Search asks it: in the search feature's context.
                        let result = try? await AITool.$current.withValue(.search) { try await KnownAnswer.answer(q, conversation: nil) { _ in } }
                        let ms = Int(Date().timeIntervalSince(started) * 1000)
                        let (kind, text): (String, String) = switch result {
                            case .answer(let t)?: ("answer", t)
                            case .search(let query)?: ("search", query)
                            case nil: ("error", "")
                        }
                        let needs = RouteClassifier.guess(q).map { String(format: "%.2f", $0.needsWeb) } ?? "-"
                        let keywords = (row["keywords"] as? [String] ?? []).joined(separator: "|")
                        out += "\(q)\t\(row["search"] as? Bool ?? false)\t\(keywords)\t\(needs)\t\(kind)\t\(ms)\t\(text.replacingOccurrences(of: "\n", with: " / ").replacingOccurrences(of: "\t", with: " "))\n"
                    }
                    try? out.write(to: output, atomically: true, encoding: .utf8)
                    DebugHooks.log("KNOWNBENCH done: \(lines.count) → \(output.path)")
                }
            }
        case "edgebench": // edgebench <edge.json> <out.tsv>: full routing with made-up events, notes and files, nothing run
            let input = URL(fileURLWithPath: parts[safe: 1] ?? "scripts/routing/edge.json")
            let output = URL(fileURLWithPath: parts[safe: 2] ?? "/tmp/edgebench.tsv")
            Task { await RouteBench.edge(input: input, output: output) }
        case "routecheck": // routecheck <queries.txt> <out.tsv>: which of Search's layers claims each line, in order; nothing runs
            let input = URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/routecheck.txt")
            let output = URL(fileURLWithPath: parts[safe: 2] ?? "/tmp/routecheck.tsv")
            Task { await RouteBench.layers(input: input, output: output) }
        case "routebench": // routebench <bench.jsonl> <out.tsv>: classifier vs the model's routing, nothing run
            let input = URL(fileURLWithPath: parts[safe: 1] ?? "scripts/routing/bench.jsonl")
            let output = URL(fileURLWithPath: parts[safe: 2] ?? "/tmp/routebench.tsv")
            Task { await RouteBench.run(input: input, output: output) }
        case "guide": GuideStore.shared.ask(typed: parts.dropFirst().joined(separator: " ")) // guide <question>: as if said out loud
        case "guidearea": // guidearea x y w h <question>: as if that box (global, top-left points) were dragged first
            let n = parts.dropFirst().prefix(4).compactMap { Double($0) }
            if n.count == 4 {
                let box = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
                GuideStore.shared.ask(typed: parts.dropFirst(5).joined(separator: " "), area: box)
                GuideOverlay.shared.mark(box)
            }
        case "guidescene": // guidescene: the controls Guide would offer the model, and the picture's size
            Task {
                let scene = try? await GuideScene.capture(picture: true)
                log("GUIDESCENE \(scene.map { "\($0.elements.count) controls, \(Int($0.imageSize.width))x\(Int($0.imageSize.height)), display \($0.display)\n" + $0.describe(vision: true) } ?? "failed")")
            }
        case "guidepoint": // guidepoint <x> <y> [label]: the pointer to that spot (screen points, top-left origin)
            if let x = Double(parts[safe: 1] ?? ""), let y = Double(parts[safe: 2] ?? "") {
                GuideOverlay.shared.point(at: GuideTarget(rect: nil, point: CGPoint(x: x, y: y), label: parts.dropFirst(3).joined(separator: " ")))
            }
        case "guidestop": GuideStore.shared.cancel()
        case "guidetap": // guidetap: a tap of the Guide key (listen hands-free until a pause)
            GuideStore.shared.keyDown()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { GuideStore.shared.keyUp() }
        case "guidedo": GuideRemote.shared.startOnMac(goal: parts.dropFirst().joined(separator: " ")) // guidedo <goal>: Guide does it on this Mac
        case "guidesay": // guidesay <words>: as if said to a Mac run's waiting step (yes, no, done, stop, or anything)
            let said = parts.dropFirst().joined(separator: " ")
            let decision = GuideRemote.decision(for: said)
            GuideRemote.shared.answerOnMac(decision, text: decision == .reply ? said : nil)
        case "guideblind": GuideStore.shared.ask(typed: parts.dropFirst().joined(separator: " "), picture: false) // guide without the screenshot
        case "guidefilesok": GuideStore.shared.confirmFiles()       // the OK on Guide's file list
        case "guidefilescancel": GuideStore.shared.cancelFiles()
        case "guidefilesundo": GuideStore.shared.undoFiles()
        case "guidefiles": // guidefiles: the list Guide proposed, and where it stands
            if let job = GuideStore.shared.fileJob { log("GUIDEFILES \(job.summary)\n\(job.transcript)") } else { log("GUIDEFILES none") }
        case "remote": // remote <goal>: a Guide run as if from the phone (needs iPhoneGuide on)
            GuideRemote.shared.start(SyncRequest(conversation: UUID(), mode: .guide, text: parts.dropFirst().joined(separator: " ")))
        case "remoteanswer": // remoteanswer approve|approveSafe|skip|didIt|reply|here|stop [text | x y]: answers the step waiting
            if let decision = GuideAnswer.Decision(rawValue: parts.count > 1 ? parts[1] : "") {
                let rest = parts.count > 2 ? parts.dropFirst(2).joined(separator: " ") : nil
                let point = decision == .here ? parts.dropFirst(2).compactMap { Double($0) } : nil
                GuideRemote.shared.debugAnswer(decision, text: decision == .here ? nil : rest, point: point)
            }
        case "tophone": // tophone <goal>: hands a Guide run to the iPhone, as Continue on iPhone does (real sync)
            PhoneRequests.shared.handToPhone(goal: parts.dropFirst().joined(separator: " "), done: [])
        case "agent": // agent <title> | <task>: starts a Guide agent directly
            let rest = parts.dropFirst().joined(separator: " ")
            let bits = rest.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            Task { @MainActor in
                do { try await GuideAgents.shared.start(title: bits.count > 1 ? bits[0] : "", task: bits.last ?? rest) }
                catch { log("Agent: didn't start: \(error.localizedDescription)") }
            }
        case "agentstop": GuideAgents.shared.working.forEach { GuideAgents.shared.stop($0) }
        case "agentopen": if let a = GuideAgents.shared.agents.first { GuideAgents.shared.open(a) } // the newest agent's result
        case "agentclose": AgentResultWindow.shared.close()
        case "yourdata": DataBrowserWindow.shared.show(parts.count > 1 ? DataSection(rawValue: parts[1]) : nil) // yourdata [recall|calls|clipboard|chats|other]
        case "yourdatafront": DataBrowserWindow.shared.debugFront(parts[safe: 1] != "close") // yourdatafront [close]
        case "yourdatasize": DataBrowserWindow.shared.debugSize(CGFloat(Double(parts[safe: 1] ?? "") ?? 1040), CGFloat(Double(parts[safe: 2] ?? "") ?? 680))
        case "yourdatashot": DataBrowserWindow.shared.debugSnapshot(to: URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")))
        case "fakecall": MeetingAssistant.shared.debugMeeting()
        case "recfile", "recplay": // recfile <path>: a call whose other side is that sound file (recplay plays it out loud for the tap)
            MeetingAssistant.shared.debugRecordFile(URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")), play: verb == "recplay")
        case "record": MeetingAssistant.shared.record()
        case "stoprecord": MeetingAssistant.shared.stopRecording()
        case "meetinglog": MeetingAssistant.shared.debugLog()
        case "meetingplay", "meetingnotes", "meetingdelete", "meetingredo": // <id prefix> [seconds]
            if let m = MeetingAssistant.shared.meetings.first(where: { $0.id.uuidString.lowercased().hasPrefix((parts[safe: 1] ?? "-").lowercased()) }) {
                switch verb {
                case "meetingplay": MeetingPlayer.shared.play(m.id, from: Double(parts[safe: 2] ?? "0") ?? 0)
                case "meetingnotes": MeetingAssistant.shared.showNotes(m.id)
                case "meetingredo": MeetingAssistant.shared.debugRedo(m.id)
                default: MeetingAssistant.shared.delete(m.id)
                }
            }
        case "meetingvoices", "meetingname", "meetingattendees":
            // meetingvoices <id prefix> | meetingname <id prefix> <voice> [name…] | meetingattendees <id prefix> <Name One, Name Two>
            if let m = MeetingAssistant.shared.meetings.first(where: { $0.id.uuidString.lowercased().hasPrefix((parts[safe: 1] ?? "-").lowercased()) }) {
                switch verb {
                case "meetingvoices": MeetingAssistant.shared.debugVoices(m.id)
                case "meetingname":
                    if let n = Int(parts[safe: 2] ?? "") { MeetingAssistant.shared.nameVoice(n, in: m.id, as: parts.dropFirst(3).joined(separator: " ")) }
                default:
                    let names = parts.dropFirst(2).joined(separator: " ").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    MeetingAssistant.shared.debugAttendees(m.id, names)
                }
            }
        case "meetingpause": MeetingPlayer.shared.pause()
        case "callquiet": MeetingMonitor.shared.debugQuiet()
        case "callask": // a simulated call, offered for recording as a detected one is
            MeetingMonitor.shared.debugSimulate(true, minutes: 0)
            if let call = MeetingMonitor.shared.call { MeetingAssistant.shared.callStarted(call) }
        case "micstatus": log("MIC authorized=\(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) systemAudio=\(AudioSpectrum.permitted)")
        case "playerlog": log("PLAYER meeting=\(MeetingPlayer.shared.meeting?.uuidString ?? "-") playing=\(MeetingPlayer.shared.playing) position=\(MeetingPlayer.shared.position) duration=\(MeetingPlayer.shared.duration)")
        case "dictate": RambleStore.shared.toggleDictation()
        case "ramblelog": log("RAMBLE dictating=\(RambleStore.shared.dictating) hearing=\(RambleStore.shared.hearing) text=\(RambleStore.shared.text.suffix(200))")
        case "soundtest": SoundAlerts.shared.debugAnyOutput = parts[safe: 1] != "0"; SoundAlerts.shared.reconcile()
        case "soundlog": SoundAlerts.shared.reconcile(); log("SOUNDS on=\(AppSettings.shared.soundAlerts) output=\(AudioOutputManager.shared.current?.name ?? "-") transport=\(AudioOutputManager.shared.current?.transport ?? 0)")
        case "planlog": // the proposed commands under review
            log("PLAN " + (AssistantStore.shared.current?.plan?.commands.map { "[\($0.title) | \($0.subtitle ?? "")]" }.joined(separator: " ") ?? "none"))
        case "meetingsclear": // removes kept calls with this exact title
            let title = parts.dropFirst().joined(separator: " ")
            MeetingAssistant.shared.meetings.filter { $0.title == title }.forEach { MeetingAssistant.shared.delete($0.id) }
        case "followup": AssistantStore.shared.runFollowUp()
        case "askstate": // where the last question is up to, and its answer
            let job = AssistantStore.shared.current
            log("ASKSTATE status=\(AssistantStore.shared.status) route=\(String(describing: job?.route)) state=\(String(describing: job?.state)) answer=\((job?.answer ?? "").prefix(300))")
        case "chat": // chat [follow-up]: carries the current answer on in the chat window
            if let job = AssistantStore.shared.current { ChatWindow.shared.open(from: job) }
            let text = parts.dropFirst().joined(separator: " ")
            if !text.isEmpty { ChatStore.shared.send(text) }
        case "hittest": // hittest <x> <y>: the view under a point in the notch window (top-left origin, points)
            if let window = c.panelContentView?.window, let root = window.contentView,
               let x = Double(parts[safe: 1] ?? ""), let y = Double(parts[safe: 2] ?? "") {
                let p = NSPoint(x: x, y: window.frame.height - y)
                var chain: [String] = []
                var v = root.hitTest(root.superview?.convert(p, from: nil) ?? p)
                while let view = v {
                    let areas = view.trackingAreas.map { "[\($0.rect.integral) opts=\($0.options.rawValue)]" }.joined()
                    chain.append("\(type(of: view)) \(view.convert(view.bounds, to: nil).integral) vis=\(view.visibleRect.integral) \(areas)")
                    v = view.superview
                }
                log("HITTEST \(p): " + chain.joined(separator: " < "))
            }
        case "newchat": ChatWindow.shared.toggleNewChat()
        case "chatsend": ChatStore.shared.send(parts.dropFirst().joined(separator: " "))
        case "route": // route <query>: where Search would send it (the model's choice, else the fallback's), without searching
            let query = parts.dropFirst().joined(separator: " ")
            Task {
                let fallback = Router.understandWithoutAI(query).route.rawValue
                let routed = await AITool.$current.withValue(.search) { try? await Router.understand(query) }
                log("ROUTE \(query) → \(routed?.route.rawValue ?? "model failed") (fallback: \(fallback))")
            }
        case "chatmodel": // chatmodel <provider|model> | search: this chat's model (Settings untouched)
            let arg = parts.dropFirst().joined(separator: " ")
            ChatStore.shared.use(arg == "search" ? nil : ToolModel(encoded: arg))
            log("CHATMODEL \(ChatStore.shared.pinned?.encoded ?? "search") → \(AppSettings.describe(ChatStore.shared.nextModel, settings: .shared))")
        case "chatattach": // chatattach <path> [path…]: files for the next message
            ChatStore.shared.attach(parts.dropFirst().map { URL(fileURLWithPath: $0) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                log("CHATATTACH \(ChatStore.shared.attachments.map { "\($0.name)\($0.isImage ? " (picture)" : "")\($0.trimmed ? " (trimmed)" : "")" }) notice=\(ChatStore.shared.notice ?? "-")")
            }
        case "chatstop": ChatStore.shared.stop()
        case "chatretry": ChatStore.shared.retry()
        case "chatopen": // chatopen <n>: the nth earlier chat, newest first
            if let saved = ChatStore.shared.history[safe: Int(parts[safe: 1] ?? "") ?? -1] { ChatStore.shared.open(saved) }
        case "chatdelete": // chatdelete <n>
            if let saved = ChatStore.shared.history[safe: Int(parts[safe: 1] ?? "") ?? -1] { ChatStore.shared.delete(saved) }
        case "chatclose": ChatWindow.shared.close()
        case "chatclear": ChatStore.shared.clearHistory()
        case "chathistory": log("CHATS " + ChatStore.shared.history.map { "\($0.title) (\($0.lines.count))" }.joined(separator: " | "))
        case "chatstate":
            for m in ChatStore.shared.messages { log("CHAT \(m.role) \(m.state) route=\(m.job?.route.map { $0.rawValue } ?? "-") ran=\(m.job?.ranTitle ?? "-") sources=\(m.sources.count) by=\(m.by?.name ?? "-")\(m.by?.local == true ? " (this Mac)" : "") files=\(m.files): \(m.text.prefix(300))") }
            log("CHAT next=\(AppSettings.describe(ChatStore.shared.nextModel, settings: .shared)) pinned=\(ChatStore.shared.pinned?.encoded ?? "-") notice=\(ChatStore.shared.notice ?? "-")")
        case "plan": AssistantStore.shared.run(parts.dropFirst().joined(separator: " "), route: .actions)
        case "doinapp": AssistantStore.shared.run(parts.dropFirst().joined(separator: " "), route: .app)
        case "cmd": CommandCenter.shared.run(Array(CommandParser.parse(parts.dropFirst().joined(separator: " ")).prefix(1)))
        case "applyplan": if let plan = AssistantStore.shared.current?.plan { CommandCenter.shared.run(plan.commands); AssistantStore.shared.clear() }
        case "fakeplay": MediaController.shared.debugSetPlaying(parts[safe: 1] != "0")
        case "expand": SystemMonitor.shared.debugExpand = "\(parts[safe: 1] ?? "")#\(Date().timeIntervalSince1970)"
        case "timer":
            switch parts[safe: 1] {
            case "start": TimerStore.shared.start()
            case "pause": TimerStore.shared.pause()
            case "skip": TimerStore.shared.skip()
            case "mode": // timer mode timer|pomodoro|stopwatch
                if let mode = TimerStore.Mode(rawValue: parts[safe: 2] ?? "") { TimerStore.shared.mode = mode }
            default: TimerStore.shared.reset()
            }
        case "pane": // pane notes|tasks|downloads|shelf
            let p = parts[safe: 1] ?? ""
            let key = ["notes", "tasks"].contains(p) ? "tasks.pane" : ["network", "vpn", "cleaner", "devices", "cables"].contains(p) ? "tools.pane" : "shelf.pane"
            UserDefaults.standard.set(p, forKey: key)
        case "sim": DebugSimulator.run(parts[safe: 1] ?? "", Array(parts.dropFirst(2)))
        case "appearance": // appearance light|dark|system: this app only, the Mac stays as it is
            NSApp.appearance = ["light": NSAppearance(named: .aqua), "dark": NSAppearance(named: .darkAqua)][parts[safe: 1] ?? ""] ?? nil
        case "spane": // spane <pane raw value…>: opens Settings on a pane at 900×1100
            SettingsWindowController.shared.show(pane: SettingsPane(rawValue: parts.dropFirst().joined(separator: " ")))
            SettingsWindowController.shared.debugResize(width: 900, height: 1100)
        case "sresize": // sresize <w> <h>: resizes Settings (taller than the screen, to snapshot a long pane)
            SettingsWindowController.shared.debugResize(width: CGFloat(Double(parts[safe: 1] ?? "") ?? 900), height: CGFloat(Double(parts[safe: 2] ?? "") ?? 1100))
        case "sshot": SettingsWindowController.shared.debugSnapshot(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/settings.png"))
        case "smove", "sclick", "srclick": // x y in points, top-left of the content
            let x = CGFloat(Double(parts[safe: 1] ?? "") ?? 0), y = CGFloat(Double(parts[safe: 2] ?? "") ?? 0)
            let w = SettingsWindowController.shared
            switch verb {
            case "smove": w.debugMouse(.mouseMoved, x: x, y: y)
            case "srclick": w.debugMouse(.rightMouseDown, x: x, y: y); w.debugMouse(.rightMouseUp, x: x, y: y)
            default: w.debugMouse(.mouseMoved, x: x, y: y); w.debugMouse(.leftMouseDown, x: x, y: y); w.debugMouse(.leftMouseUp, x: x, y: y)
            }
        case "sdrag": // sdrag x1 y1 x2 y2: press, drag in steps, release (points, top-left of the content)
            let v = parts.dropFirst().compactMap { Double($0) }.map { CGFloat($0) }
            guard v.count == 4 else { break }
            let w = SettingsWindowController.shared
            w.debugMouse(.mouseMoved, x: v[0], y: v[1])
            w.debugMouse(.leftMouseDown, x: v[0], y: v[1])
            for i in 1...12 {
                let t = CGFloat(i) / 12
                w.debugMouse(.leftMouseDragged, x: v[0] + (v[2] - v[0]) * t, y: v[1] + (v[3] - v[1]) * t)
            }
            w.debugMouse(.leftMouseUp, x: v[2], y: v[3])
        case "clipsuggest": // clipsuggest <kind> <text…>: logs what the clipboard would offer (runs nothing)
            let kind = ClipboardHistory.Clip.Kind(rawValue: parts[safe: 1] ?? "") ?? .text
            let text = parts.dropFirst(2).joined(separator: " ").replacingOccurrences(of: "\\n", with: "\n")
            let clip = ClipboardHistory.Clip(id: UUID(), kind: kind, text: text, date: Date())
            log("SUGGEST [\(text.replacingOccurrences(of: "\n", with: "⏎"))] → " + ClipActions.suggestions(for: clip).map(\.title).joined(separator: " | "))
        case "nmove", "nclick", "nrclick": // x y in points, top-left of the notch panel's content
            guard let window = c.panelContentView?.window, let view = window.contentView else { break }
            // The panel only takes the mouse while the real pointer is over it; pinned, let it.
            window.ignoresMouseEvents = false
            let x = CGFloat(Double(parts[safe: 1] ?? "") ?? 0), y = CGFloat(Double(parts[safe: 2] ?? "") ?? 0)
            let point = view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
            let types: [NSEvent.EventType] = verb == "nmove" ? [.mouseMoved]
                : verb == "nrclick" ? [.mouseMoved, .rightMouseDown, .rightMouseUp] : [.mouseMoved, .leftMouseDown, .leftMouseUp]
            for type in types {
                if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
            }
        case "nbounds": log("NBOUNDS shape=\(c.viewModel.shapeSize) open=\(c.viewModel.openSize) \(c.panelContentView?.bounds ?? .zero) flipped=\(c.panelContentView?.isFlipped ?? false) ignores=\(c.panelContentView?.window?.ignoresMouseEvents ?? true)")
        case "cliprun": // cliprun <index> <action id>: runs a clip's suggestion like the card does
            let clips = ClipboardHistory.shared.clips
            guard let i = Int(parts[safe: 1] ?? ""), clips.indices.contains(i) else { break }
            let all = ClipActions.suggestions(for: clips[i])
            let pick = all.first { $0.id == parts[safe: 2] }
            log("CLIPRUN \(clips[i].title.prefix(30)) offers [\(all.map(\.id).joined(separator: ","))] → \(pick?.run() ?? "no such action")")
        case "notestrim": // notestrim <text…>: removes that line from the end of Notes (undoes a test)
            let line = parts.dropFirst().joined(separator: " ")
            let store = ScratchpadStore.shared
            if store.text.hasSuffix("\n" + line) { store.text.removeLast(line.count + 1) }
            else if store.text == line { store.text = "" }
        case "notes": log("NOTES-TAIL \(ScratchpadStore.shared.text.suffix(80))")
        case "tiles": log("TILES \(ControlTiles.shared.tiles.map(\.rawValue).joined(separator: ","))")
        case "skey": // skey <keycode> <chars> [cmd,opt,ctrl,shift]
            var flags: NSEvent.ModifierFlags = []
            for m in (parts[safe: 3] ?? "").split(separator: ",") {
                switch m { case "cmd": flags.insert(.command); case "opt": flags.insert(.option)
                case "ctrl": flags.insert(.control); case "shift": flags.insert(.shift); default: break }
            }
            SettingsWindowController.shared.debugKey(code: UInt16(parts[safe: 1] ?? "") ?? 0, characters: parts[safe: 2] ?? "", modifiers: flags)
        case "keywin": log("KEYWIN \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none") open=\(c.viewModel.isOpen)")
        case "overrides": log("OVERRIDES \(AppSettings.shared.hotKeyOverrides.mapValues(\.display))")
        case "window": // window <action> [pid]: snaps that app's focused window (default: the one in front)
            if let action = WindowManager.Action(rawValue: parts[safe: 1] ?? "") { WindowManager.apply(action, pid: parts[safe: 2].flatMap { pid_t($0) }) }
        case "zipto": // zipto <output.zip> <files…>: the zip a drag would make
            let out = URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/test.zip")
            let files = parts.dropFirst(2).map { URL(fileURLWithPath: $0) }
            Task.detached { log("ZIP \(ShelfStore.makeZip(files, to: out)) \(ShelfStore.zipName(for: files))") }
        case "fakeupgrade": UpdateChecker.shared.debugUpgrading(Array(parts.dropFirst())) // fakeupgrade [names…]; none clears
        case "hotkeys": log("HOTKEYS failed=\(HotKeys.shared.failed.map(\.rawValue).sorted()) window=\(HotKeys.Action.allCases.filter { $0.windowAction != nil }.map { "\($0.rawValue)=\(HotKeys.combo(for: $0)?.display ?? "off")" })")
        case "selbarshot": // selbarshot <path> [dark]: Settings' selection bar editor, offscreen
            let view = Form { SelectionBarEditor() }
                .formStyle(.grouped)
                .environmentObject(AppSettings.shared)
                .frame(width: 640, height: 470)
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(x: 0, y: 0, width: 640, height: 470)
            let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: parts[safe: 2] == "light" ? .aqua : .darkAqua)
            w.contentView = host
            w.setFrameOrigin(NSPoint(x: -4000, y: -4000))
            w.orderBack(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/selbar.png"))
                }
                w.orderOut(nil)
            }
        case "settingsshot": // settingsshot <path> <pane title…>
            SettingsWindowController.shared.show(pane: SettingsPane(rawValue: parts.dropFirst(2).joined(separator: " ")))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                SettingsWindowController.shared.snapshot(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/settings.png"))
            }
        case "batteryglyphs": // batteryglyphs <path>: every battery state, rendered side by side
            let states: [(Int, Bool, Bool, Bool)] = [(100, false, false, false), (82, false, false, false), (64, true, true, false),
                                                     (100, false, true, false), (45, false, false, true), (18, false, false, false),
                                                     (7, false, false, false), (7, true, true, false)]
            let view = HStack(spacing: 14) {
                ForEach(states.indices, id: \.self) { i in
                    let s = states[i]
                    BatteryGlyph(level: s.0, charging: s.1, pluggedIn: s.2, lowPower: s.3)
                }
            }
            .padding(14)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 4
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/battery.png"))
            }
        case "askscreen": // what the "Ask about this" shortcut does
            AssistantStore.shared.clear()
            AssistantStore.shared.captureContext()
            c.viewModel.open(tab: .ask, reason: .keyboard)
        case "askarea": // what the "Ask about an area" shortcut does (debugAreaImage stands in for the drag)
            HotKeys.askAboutArea(c.viewModel, reason: .keyboard)
        case "ctx": // what the captured window holds
            switch AssistantStore.shared.context {
            case let .ready(x, _)?:
                log("CTX \(x.label) | area=\(x.isArea) src=\(x.textSource) chars=\(x.text.count) sel=\(x.selection?.count ?? 0) loc=\(x.location ?? "-") img=\(x.image.map { "\($0.width)x\($0.height)" } ?? "none")")
                log("CTX-TEXT " + x.text.prefix(300).replacingOccurrences(of: "\n", with: " ⏎ "))
            case .capturing?: log("CTX capturing")
            case .failed(let m)?: log("CTX failed: \(m)")
            case nil: log("CTX none")
            }
        case "cloudtest": // cloudtest <provider> <key> [model]: one request straight through CloudLLM (no Keychain)
            guard let provider = AIProvider(rawValue: parts[safe: 1] ?? ""), let url = URL(string: provider.defaultBaseURL) else { break }
            let config = CloudLLM.Config(provider: provider, key: parts[safe: 2], model: parts[safe: 3] ?? provider.suggestedModel, baseURL: url)
            Task {
                do { let reply = try await CloudLLM.chat(config, system: "", user: "Say hi", images: [], json: false, quick: true); log("CLOUD ok: " + reply) }
                catch { log("CLOUD error: \(error.localizedDescription)") }
                do { let models = try await CloudLLM.models(config); log("CLOUD models: \(models.prefix(5))") }
                catch { log("CLOUD models error: \(error.localizedDescription)") }
            }
        case "agentwords": // what each running Claude Code session last said (read-only)
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
            for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "json" {
                guard let data = try? Data(contentsOf: url), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = obj["sessionId"] as? String, let cwd = obj["cwd"] as? String else { continue }
                let words = AgentReply.lastWords(sessionID: id, cwd: cwd)
                log("WORDS \((cwd as NSString).lastPathComponent) permission=\(words?.permission ?? false): \(words?.text.prefix(140) ?? "nil")")
            }
        case "energychannels": // every channel in IOReport's Energy Model group, with watts over 1s
            Task.detached {
                guard let reader = EnergyReader() else { return }
                _ = reader.sampleAll()
                try? await Task.sleep(for: .seconds(Double(parts[safe: 1] ?? "") ?? 1))
                let all = reader.sampleAll().sorted { $0.value > $1.value }
                log("ENERGY " + all.map { String(format: "%@=%.3fW", $0.key, $0.value) }.joined(separator: " | "))
            }
        case "smcpower": // every SMC key starting with P, and its value
            Task.detached {
                guard let smc = SMCReader() else { return log("SMC unavailable") }
                let keys = smc.allKeys().filter { $0.hasPrefix("P") }
                log("SMCP " + keys.compactMap { k in smc.value(k).map { String(format: "%@=%.2f", k, $0) } }.joined(separator: " "))
            }
        case "bright": // bright [value]: logs the display brightness, or sets it (0–1)
            let controls = ControlsService.shared
            controls.refresh()
            if let v = Float(parts[safe: 1] ?? "") { controls.setBrightness(v) }
            log("BRIGHT \(controls.brightness)")
        case "suggestrun": // runs the highlighted suggestion if it's a command
            if case .command(let command)? = SearchSuggestions.shared.current { CommandCenter.shared.run([command]) }
            log("SUGGESTIONS " + SearchSuggestions.shared.items.map { if case .command(let c) = $0 { c.title } else { $0.id } }.joined(separator: " | "))
        case "aicmd": // aicmd <index>: runs an AI Command on the selection
            let commands = AICommandStore.shared.commands
            if let i = Int(parts[safe: 1] ?? ""), commands.indices.contains(i) { AICommandRunner.run(commands[i]) }
        case "compact": // compact <item> [0]: a pinned Glance's compact form on or off
            if let item = LiveItem(rawValue: parts[safe: 1] ?? "") { LiveActivities.shared.update(item) { $0.compact = parts[safe: 2] != "0" } }
        case "codeshot": // codeshot <path>: sample code in each language, highlighted
            let samples: [(String?, String)] = [
                ("python", "# average of the prices\ndef average(prices: list[float]) -> float:\n    if not prices:\n        return 0.0  # empty CSV\n    return sum(prices) / len(prices)\n\n@dataclass\nclass Item:\n    name: str = \"widget\""),
                ("swift", "@MainActor\nfunc load(_ url: URL) async throws -> [Price] {\n    let (data, _) = try await URLSession.shared.data(from: url)\n    return try JSONDecoder().decode([Price].self, from: data) // 3 tries\n}"),
                (nil, "const total = items.reduce((sum, x) => sum + x.price, 0);\nconsole.log(`Total: ${total.toFixed(2)}`);"),
                ("json", "{\"name\": \"notch\", \"version\": 2, \"beta\": true, \"tags\": [\"mac\", null]}"),
                ("bash", "#!/bin/zsh\n# rebuild and install\nexport APP=$HOME/Applications\nswift build -c release && ./build.sh install"),
            ]
            let view = VStack(alignment: .leading, spacing: 10) {
                ForEach(samples.indices, id: \.self) { i in
                    Text(SyntaxHighlighter.highlight(samples[i].1, language: samples[i].0))
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(10)
                        .frame(width: 560, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
                }
            }
            .padding(14)
            .background(Color.black)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/code.png"))
            }
        case "pins": // pins item,item… (empty clears); saves nothing else
            let items = (parts[safe: 1] ?? "").split(separator: ",").compactMap { LiveItem(rawValue: String($0)) }
            LiveActivities.shared.slots.forEach { LiveActivities.shared.unpin($0.item) }
            items.forEach { LiveActivities.shared.pin($0) }
        case "speedtest": SpeedTest.shared.start()
        case "clipshown": // clipshown <text|link|image|files>: how many clips that filter shows
            let kind = ClipboardHistory.Clip.Kind(rawValue: parts[safe: 1] ?? "")
            log("CLIPSHOWN \(parts[safe: 1] ?? "all") \(ClipboardHistory.shared.shown(matching: "", kind: kind).count)")
        case "convops": // convops <path>: logs the conversions offered for that file
            let url = URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))
            log("CONVOPS \(url.lastPathComponent): " + MediaConverter.operations(for: [url]).map(\.rawValue).joined(separator: ","))
        case "convjobs": // logs every conversion job's state
            for job in MediaConverter.shared.jobs { log("CONVJOB \(job.source.lastPathComponent) \(job.operation.rawValue) \(job.state)") }
        case "convertsave": // convertsave <copy|same|replace> <operation> <path>
            let saving: MediaConverter.Saving = parts[safe: 1] == "replace" ? .replace : parts[safe: 1] == "same" ? .sameName : .copy
            if let op = MediaConverter.Operation(rawValue: parts[safe: 2] ?? "") {
                MediaConverter.shared.convert([URL(fileURLWithPath: parts.dropFirst(3).joined(separator: " "))], op, saving: saving)
            }
        case "convert": // convert <operation> <path>
            if let op = MediaConverter.Operation(rawValue: parts[safe: 1] ?? "") {
                MediaConverter.shared.convert([URL(fileURLWithPath: parts.dropFirst(2).joined(separator: " "))], op)
            }
        case "ytdl": if let url = URL(string: parts[safe: 1] ?? "") { VideoDownloader.shared.download(url, format: parts[safe: 2] == "audio" ? .audio : .video, height: Int(parts[safe: 2] ?? "")) }
        case "ports": PortScanner.shared.refresh(); PortScanner.shared.listOpen = parts[safe: 1] != "0"
        case "uninstall": AppUninstaller.shared.inspect(URL(fileURLWithPath: parts.dropFirst().joined(separator: " ")))
        case "peek":
            ActivityCenter.shared.show(parts[safe: 1] == "download" ? .download(name: "Report-final.pdf")
                                                                    : .timer(message: "Short break · 5 min"), for: 5)
        case "settings": SettingsWindowController.shared.show(pane: SettingsPane(rawValue: parts.dropFirst().joined(separator: " ")))
        case "pull": AssistantStore.shared.pullModel(parts[safe: 1])
        case "cancelpull": AssistantStore.shared.cancelPull()
        case "shelfadd": // shelfadd <path…>: a quick drop, as if dragged onto the notch
            ShelfStore.shared.add(parts.dropFirst().map { URL(fileURLWithPath: $0) })
        case "shelfclearquick": ShelfStore.shared.remove(ShelfStore.shared.stack)
        case "shelfselect": // shelfselect <n>: picks the first n files on the shelf (0 lets go)
            ShelfStore.shared.selection = Set(ShelfStore.shared.shown.prefix(Int(parts[safe: 1] ?? "") ?? 0).map(\.id))
        case "convertpicker": ShelfStore.shared.convertPicker = parts.count > 1 ? parts.dropFirst().map { URL(fileURLWithPath: $0) } : nil
        case "replytest": // a banner with a Reply box, like a chat app's (replies are logged)
            Notifier.debugReplyBanner(from: parts.dropFirst().joined(separator: " "))
        case "fakenotify": NotificationMirror.shared.debugFake()
        case "fakereply": if let item = NotificationMirror.shared.recent.first { NotchPresenter.shared.presentReply(to: item) }
        case "notifydump": NotificationMirror.shared.debugDump()
        case "notifyscan": NotificationMirror.shared.scan()
        case "prompter": // prompter start|stop|pause|voice
            switch parts[safe: 1] {
            case "start":
                if Teleprompter.shared.script.isEmpty {
                    Teleprompter.shared.script = "Good morning everyone, and thanks for joining. Today I want to walk you through three things: where the launch stands, what we learned from the beta, and what we need from each team over the next two weeks. Let's start with the launch. We are on track for the twenty-first, and the last open question is pricing for teams."
                }
                Teleprompter.shared.start()
            case "pause": Teleprompter.shared.togglePause()
            default: Teleprompter.shared.stop()
            }
        case "clipselect": // clipselect <n>: picks the first n clips
            ClipboardHistory.shared.selection = Set(ClipboardHistory.shared.clips.prefix(Int(parts[safe: 1] ?? "") ?? 0).map(\.id))
        case "ql": QuickLookPreview.shared.show(parts.dropFirst().map { URL(fileURLWithPath: $0) })
        case "call": MeetingMonitor.shared.debugSimulate(parts[safe: 1] != "0")
        case "convertall": // convertall <operation> [path…]: those files (else every file on the shelf), as one batch
            let files = parts.count > 2 ? parts.dropFirst(2).map { URL(fileURLWithPath: $0) } : ShelfStore.shared.items.map(\.url)
            if let op = MediaConverter.Operation(rawValue: parts[safe: 1] ?? "") { MediaConverter.shared.convert(files, op) }
        case "stackhover": holdStack = parts[safe: 1] != "0"; c.viewModel.stackHovered = holdStack // stackhover 1|0: held, as if hovered
        case "glancepeek": // glancepeek <item> (none: ends it): what resting the pointer on a Glance shows
            if let item = LiveItem(rawValue: parts[safe: 1] ?? "") { c.viewModel.hoverGlance(item, true) } else { c.viewModel.endGlancePeek() }
            log("GLANCEMIDX \(c.viewModel.glanceMidX.map { "\($0.key.rawValue)=\(Int($0.value))" }.sorted()) width=\(Int(c.viewModel.collapsedSize.width))")
        case "focus": // what the Focus Glance sees
            FocusMonitor.shared.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let f = FocusMonitor.shared
                DebugHooks.log("FOCUS readable=\(f.readable) current=\(f.current.map { "\($0.name) \($0.symbol) since=\(String(describing: $0.since)) until=\(String(describing: $0.until))" } ?? "none") shortcut=\(f.shortcut?.name ?? "-")")
            }
        case "shelfdrop": // shelfdrop <path>: takes that file's item off the Shelf (the file stays)
            let path = parts.dropFirst().joined(separator: " ")
            ShelfStore.shared.remove(ShelfStore.shared.items.filter { $0.url.path == path })
            log("SHELF " + ShelfStore.shared.items.suffix(3).map { $0.url.path }.joined(separator: " ; "))
        case "shelfname": // shelfname <path>: its made-up name and the file it would leave as
            let url = URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))
            log("SHELFNAME on=\(ShelfNames.isOn(for: url)) alias=\(ShelfNames.alias(for: url)) out=\(ShelfNames.outgoing(url).path)")
        case "clipdrop": // clipdrop <text>: deletes clipboard-history entries with exactly that text
            let text = parts.dropFirst().joined(separator: " ")
            let gone = ClipboardHistory.shared.clips.filter { $0.text == text }
            gone.forEach { ClipboardHistory.shared.delete($0) }
            log("CLIPDROP \(gone.count)")
        case "shotcatch": // shotcatch <path>|<path>…: screenshots arriving at once (twins make one)
            ScreenshotWatcher.shared.debugCatch(parts.dropFirst().joined(separator: " ").split(separator: "|").map { URL(fileURLWithPath: String($0)) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                DebugHooks.log("SHELF " + ShelfStore.shared.items.suffix(3).map { $0.url.path }.joined(separator: " ; "))
            }
        case "recallnow": Recall.shared.captureNow("debug", force: true)   // one capture of the window in front, idle or not
        case "recallstats": Task { await Recall.shared.refreshStats(); log("RECALL on=\(AppSettings.shared.recall) capturing=\(Recall.shared.isCapturing) paused=\(Recall.shared.paused) blocker=\(Recall.shared.blocker() ?? "none") count=\(Recall.shared.count) bytes=\(Recall.shared.bytes)") }
        case "recallseed": // made-up captures (no pictures) to check the parser and ranking against
            let now = Date(), cal = Calendar.current
            let yesterday = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!.addingTimeInterval(15 * 3600)
            let weekday = cal.component(.weekday, from: now) // 1 = Sunday
            let tuesday = cal.date(byAdding: .day, value: -((weekday - 3 + 7) % 7 == 0 ? 7 : (weekday - 3 + 7) % 7), to: cal.startOfDay(for: now))!.addingTimeInterval(11 * 3600)
            let seeds: [RecallStore.Capture] = [
                .init(time: yesterday, bundleID: "com.apple.Terminal", appName: "Terminal", title: "phil — zsh — 120×40",
                      text: "$ swift build\nerror: cannot find 'RecallStore' in scope\nerror: build had 1 command failure"),
                .init(time: yesterday.addingTimeInterval(1800), bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", title: "#design — Slack",
                      text: "Sam: the new onboarding flow ships Thursday\nAlex: can we move the launch review to 3pm?"),
                .init(time: tuesday, bundleID: "com.apple.Safari", appName: "Safari", title: "Pricing — Linear", location: "https://linear.app/pricing",
                      text: "Free $0 Basic $8 per user/month Business $14 per user/month Enterprise contact sales"),
                .init(time: now.addingTimeInterval(-600), bundleID: "com.apple.Safari", appName: "Safari", title: "Swift Forums", location: "https://forums.swift.org",
                      text: "Discussion about strict concurrency and Sendable closures"),
                .init(time: now.addingTimeInterval(-2 * 86_400), bundleID: "com.apple.dt.Xcode", appName: "Xcode", title: "AppDelegate.swift",
                      location: "/tmp/AppDelegate.swift", text: "func applicationDidFinishLaunching error handling"),
            ]
            Task.detached { seeds.forEach { RecallStore.shared.insert($0) }; await Recall.shared.refreshStats(); await MainActor.run { log("RECALL seeded \(seeds.count)") } }
        case "recallquery": // recallquery <text…>: the filter both ways, whether Search would route it, and the top hits
            let text = parts.dropFirst().joined(separator: " ")
            Task {
                log("RECALLQ \(text) | routes=\(RecallSearch.looksLikeRecall(text)) sentence=\(RecallSearch.wantsSentence(text))")
                log("RECALLQ heuristic: \(RecallSearch.parseWithoutModel(text))")
                if AppleModel.isAvailable {
                    let parsed = await RecallSearch.parseWithModel(text)
                    log("RECALLQ model: \(parsed.map(String.init(describing:)) ?? "failed")")
                }
                let filter = await RecallSearch.parse(text)
                let hits = await Task.detached { RecallSearch.search(filter, query: text) }.value
                for (i, hit) in hits.prefix(5).enumerated() {
                    log("RECALLQ #\(i + 1) \(String(format: "%.3f", hit.score)) \(hit.time.formatted(date: .abbreviated, time: .shortened)) \(hit.appName ?? "?") “\(hit.title ?? "")” \(hit.location ?? "") | \(hit.snippet.prefix(100))")
                }
                if hits.isEmpty { log("RECALLQ no hits") }
            }
        case "suggest": SearchSuggestions.shared.update(parts.dropFirst().joined(separator: " "))
        case "suggestlog": // suggestlog <query…>: what the list offers for it
            SearchSuggestions.shared.update(parts.dropFirst().joined(separator: " "))
            log("SUGGEST " + SearchSuggestions.shared.items.map { item in
                if case .command(let c) = item { return "[\(c.title) | \(c.subtitle ?? "")]" }
                return "\(item)".prefix(40).description
            }.joined(separator: " "))
        case "shortcuts": // shortcuts [glance <name…>]: the Shortcuts app's list, or one added to/removed from the Glance
            let sc = ShortcutsApp.shared
            if parts[safe: 1] == "glance", let s = sc.all.first(where: { $0.name.lowercased() == parts.dropFirst(2).joined(separator: " ").lowercased() }) {
                sc.toggleGlance(s)
            }
            log("SHORTCUTS \(sc.all.count): \(sc.all.prefix(8).map { "\($0.name)\($0.folder.map { " [\($0)]" } ?? "")" }) glance=\(sc.glanceShortcuts.map(\.name))")
        case "spectrum":
            let sp = AudioSpectrum.shared
            log("spectrum live=\(sp.isLive) permitted=\(AudioSpectrum.permitted) playing=\(MediaController.shared.isPlaying) app=\(MediaController.shared.bundleID ?? "-") levels=\(sp.levels.map { String(format: "%.2f", $0) })")
        case "visual": parts[safe: 1] == "remove" ? VisualSearch.shared.remove() : VisualSearch.shared.install()
        case "lookalike":
            let q = parts.dropFirst().joined(separator: " ")
            for hit in ImageIndexStore.shared.visualSearch(q, limit: 5) {
                log(String(format: "lookalike %.3f z%.1f %@", hit.similarity, hit.standout, hit.url.lastPathComponent))
            }
        case "taildrop": TaildropService.shared.offer([URL(fileURLWithPath: parts.dropFirst().joined(separator: " "))])
        case "mirror": c.viewModel.mirror = parts[safe: 1] != "0"
        case "selfupdate": // checks NotchApp's own releases, then logs what it found
            AppUpdater.shared.check()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { log("SELFUPDATE \(AppUpdater.currentVersion) → \(AppUpdater.shared.state)") }
        case "updates":
            if parts[safe: 1] == "list" { UpdateChecker.shared.listOpen = true } else { UpdateChecker.shared.check() }
        case "awake":
            if let m = Int(parts[safe: 1] ?? "") { KeepAwake.shared.start(.minutes(m)) } else { KeepAwake.shared.stop() }
        case "awakedisplay": AppSettings.shared.keepAwakeDisplay = parts[safe: 1] != "0"   // live, mid-session
        case "appactions": // what the row under the empty bar offers for the app in front
            let a = AppActions.shared
            log("APPACTIONS \(a.context.map { "\($0.appName) \($0.kind) url=\($0.url?.absoluteString ?? "-") file=\($0.filePath ?? "-") sel=\($0.selection?.prefix(40) ?? "-") editable=\($0.selectionEditable)" } ?? "none") → \(a.items.map(\.title))")
        case "apprun", "appstar": // apprun|appstar <title…>: runs (or stars as a Glance) an app action by title
            let title = parts.dropFirst().joined(separator: " ").lowercased()
            if let command = AppActions.shared.items.first(where: { $0.title.lowercased() == title }) {
                if parts[0] == "apprun" { CommandCenter.shared.run([command]) } else { AppActions.shared.toggleStar(command) }
            }
            log("APPSTARS \(AppActions.shared.stars) glance=\(AppActions.shared.glanceActions.map(\.title))")
        case "meeting": MeetingMonitor.shared.debugSimulate(parts[safe: 1] != "end")
        case "golden": log("GOLDEN \(GoldenHour.now().map { "\($0.text) golden=\($0.golden) near=\($0.near) \($0.detail)" } ?? "nil") days=\(TodayWeather.shared.report?.days.prefix(2).map { "\($0.sunrise.map(String.init(describing:)) ?? "-")/\($0.sunset.map(String.init(describing:)) ?? "-")" } ?? [])")
        case "close": c.viewModel.close()
        case "hover": c.viewModel.isHovering = parts.count > 1 ? parts[1] == "1" : true
        case "volume": ActivityCenter.shared.show(.volume(level: Float(parts[safe: 1] ?? "0.6") ?? 0.6, muted: false), for: 5)
        case "brightness": ActivityCenter.shared.show(.brightness(level: Float(parts[safe: 1] ?? "0.4") ?? 0.4), for: 5)
        case "terminal": TerminalWindow.shared.toggle()
        case "lockdemo": // lockdemo on|off: the lock-screen player, shown without locking
            parts[safe: 1] == "off" ? LockScreenPlayer.shared.debugHide() : LockScreenPlayer.shared.debugShow()
        case "localsend": // localsend: scan, then log who answered
            LocalSendService.shared.scan()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
                log("LOCALSEND " + LocalSendService.shared.devices.map { "\($0.alias) \($0.ip)" }.joined(separator: " | "))
            }
        case "powerhour": log("POWERHOUR span=\(PowerHistory.shared.span) " + PowerHistory.shared.top().map { "\($0.name) \(String(format: "%.2f", $0.watts))W" }.joined(separator: " | "))
        case "kbflash": ActivityCenter.shared.show(.brightness(level: Float(parts[safe: 1] ?? "0.4") ?? 0.4, keyboard: true), for: 5)
        case "markup": // markup <image path>: the markup window for it
            if let path = parts[safe: 1] { MarkupWindow.shared.open(URL(fileURLWithPath: path)) }
        case "markupdemo": // markupdemo <image path>: an arrow, words and a hidden block, saved
            if let path = parts[safe: 1], let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let m = MarkupModel(url: URL(fileURLWithPath: path), image: image)
                m.marks = [.blur(CGRect(x: 0.33, y: 0.33, width: 0.36, height: 0.08)),
                           .arrow(from: CGPoint(x: 0.85, y: 0.85), to: CGPoint(x: 0.62, y: 0.52)),
                           .text(at: CGPoint(x: 0.5, y: 0.9), "this address is wrong")]
                m.save()
            }
        case "shelftool": // shelftool combine|split|strip|trim <paths…>
            let urls = parts.dropFirst(2).map { URL(fileURLWithPath: String($0)) }
            switch parts[safe: 1] {
            case "combine": ShelfTools.combine(urls)
            case "split": if let u = urls.first { ShelfTools.split(u) }
            case "strip": ShelfTools.strip(urls)
            case "trim": if let u = urls.first { ShelfTools.trim(u) }
            default: break
            }
        case "charging": ActivityCenter.shared.show(.charging(level: BatteryMonitor.shared.level), for: 5)
        case "plug": // plug <level> 1|0: as if the charger were plugged in or out; plug alone: the real battery again
            if let level = Int(parts[safe: 1] ?? "") { BatteryMonitor.shared.preview(level: level, charging: parts[safe: 2] != "0") }
            else { BatteryMonitor.shared.preview(level: nil) }
        case "meetingflash": ActivityCenter.shared.show(.meeting(title: "Design review", minutes: 5, color: .systemOrange), for: 6)
        case "screenshot": ActivityCenter.shared.show(.screenshot(count: 1), for: 5)
        case "key": // key <keyCode> [cmd|shift|ctrl|opt…] [chars]: a key press posted to this notch's own window only
            guard let code = UInt16(parts[safe: 1] ?? ""), let window = c.panelContentView?.window else { break }
            var flags: NSEvent.ModifierFlags = []
            var chars = ""
            for word in parts.dropFirst(2) {
                switch word {
                case "cmd": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "ctrl": flags.insert(.control)
                case "opt": flags.insert(.option)
                default: chars = word
                }
            }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: chars,
                                            charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                    NSApp.postEvent(e, atStart: false)
                }
            }
        case "shaketest": ShakeDetector.runSynthetic().forEach { log("SHAKE " + $0) }
        case "tray": // tray [x y]: the shake tray at that point (screen points from the top-left), or mid-screen
            let screen = NSScreen.main?.frame ?? .zero
            let x = Double(parts[safe: 1] ?? "").map { screen.minX + $0 } ?? screen.midX
            let y = Double(parts[safe: 2] ?? "").map { screen.maxY - $0 } ?? screen.midY
            ShelfTray.shared.show(at: NSPoint(x: x, y: y))
        case "trayshake": ShelfTray.shared.shaken(at: NSEvent.mouseLocation) // what a shake does (needs a drag's files)
        case "trayadd": ShelfTray.shared.debugAdd(parts.dropFirst().map { URL(fileURLWithPath: $0) }) // trayadd <path…>
        case "traytarget": ShelfTray.shared.targeted = parts[safe: 1] != "0"
        case "trayhover": ShelfTray.shared.hovered = parts[safe: 1] != "0" // hold it with `pin 1`
        case "trayclose": ShelfTray.shared.close()
        case "traystate": log(ShelfTray.shared.debugState())
        case "traysnap": ShelfTray.shared.debugSnapshot(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/tray.png"))
        case "pill": SelectionPill.shared.debugOffer(pid: parts[safe: 1].flatMap { pid_t($0) })
        case "pillsnap": SelectionPill.shared.debugSnapshot(to: URL(fileURLWithPath: parts[safe: 1] ?? "/tmp/pill.png"))
        case "pillask": SelectionPill.shared.debugAsk(parts.dropFirst().joined(separator: " "))
        case "homeshot": HomeShots.run(dir: parts[safe: 1] ?? "/tmp/homeshots")
        case "repostate":
            RepoMonitor.shared.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                log("REPOS " + RepoMonitor.shared.repos.map { "\($0.name) [\($0.branch ?? "-")→\($0.upstream ?? "none")] \($0.summary)\($0.worktree ? " (worktree)" : "")" }.joined(separator: " | "))
            }
        case "homeedit": parts[safe: 1] == "off" ? HomeEditing.shared.end() : HomeEditing.shared.begin()
        case "snapshot":
            let path = parts[safe: 1] ?? "/tmp/notch.png"
            c.snapshot(to: URL(fileURLWithPath: path))
        default: break
        }
    }
    #endif
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension NotchWindowController {
    /// Renders this notch window's content to a PNG (own windows need no screen-recording permission).
    func snapshot(to url: URL) {
        guard let view = panelContentView else { return }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Composite on a grey backdrop so the black notch is visible.
        let image = NSImage(size: view.bounds.size)
        image.lockFocus()
        NSColor(white: 0.55, alpha: 1).setFill()
        view.bounds.fill()
        rep.draw(in: view.bounds)
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
           let png = bmp.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}

/// Debug: records time between display-link frames to find dropped frames.
@MainActor
final class FrameProbe: NSObject {
    static let shared = FrameProbe()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var gaps: [Double] = []

    func start(view: NSView?) {
        guard let view else { return }
        gaps = []
        last = 0
        Self.measuring = true
        link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    /// Named moments (open, settle…) to blame slow frames on. Kept only while frames are being
    /// measured (`frames`), on the main thread, and only the latest few.
    nonisolated(unsafe) static var marks: [(String, CFTimeInterval)] = []
    nonisolated(unsafe) private static var measuring = false
    nonisolated static func mark(_ name: String) {
        guard measuring, Thread.isMainThread else { return }
        marks.append((name, CACurrentMediaTime()))
        if marks.count > 64 { marks.removeFirst(marks.count - 64) }
    }
    private var slow: [String] = []

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 {
            let gap = (link.timestamp - last) * 1000
            gaps.append(gap)
            if gap > 20, let m = Self.marks.last(where: { $0.1 <= link.timestamp }) {
                slow.append(String(format: "%.0fms@%@+%.0fms", gap, m.0, (link.timestamp - m.1) * 1000))
            }
        }
        last = link.timestamp
    }

    func stop() {
        link?.invalidate()
        link = nil
        Self.measuring = false
        Self.marks = []
        if !slow.isEmpty { DebugHooks.log("SLOW " + slow.joined(separator: " ")) }
        slow = []
        guard !gaps.isEmpty else { return }
        let sorted = gaps.sorted()
        let budget = sorted[sorted.count / 2] // the display's normal frame interval
        let dropped = gaps.filter { $0 > budget * 1.5 }
        DebugHooks.log(String(format: "FRAMES n=%d median=%.1fms p95=%.1fms max=%.1fms dropped=%d (%.0f%%) worst=%@",
                              gaps.count, budget, sorted[Int(Double(sorted.count) * 0.95)], sorted.last!, dropped.count,
                              100 * Double(dropped.count) / Double(gaps.count),
                              dropped.sorted(by: >).prefix(6).map { String(format: "%.0f", $0) }.joined(separator: ",")))
    }
}

#if NOTCH_DEBUG
/// `sim <event>`: shows what a real event would, through the same code, for screenshots.
@MainActor
enum DebugSimulator {
    static func run(_ event: String, _ args: [String]) {
        switch event {
        case "reply": // a made-up message's reply box; nothing is sent unless Send is clicked
            NotchPresenter.shared.present(.message(.init(id: "debug", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Alex",
                                                         subtitle: "", body: "Are we still on for dinner tonight?", date: Date(), canReply: false)))
        case "meeting":
            ActivityCenter.shared.show(.meeting(title: "Design review", minutes: 3, color: .systemPurple), for: 8)
            let link = MeetingLinks.Link(url: URL(string: "https://zoom.us/j/123456789")!, service: "Zoom")
            NotchPresenter.shared.offer(Prompt(icon: "video.fill", tint: .systemPurple, title: "Design review",
                                               detail: "Starts in 3 min · Zoom",
                                               actions: [.init(title: "Join Zoom", primary: true) { MeetingLinks.join(link) }]), peek: false)
        case "devserver":
            NotchPresenter.shared.offer(Prompt(icon: "server.rack", tint: .systemGreen, title: "localhost:5173 is up", detail: "node · notch-site",
                                               actions: [.init(title: "Copy URL") {}, .init(title: "Open", primary: true) {}]))
        case "offline": ConnectionWatcher.alertOffline()
        case "online": ConnectionWatcher.alertOnline("Home Wi-Fi")
        case "vpnup": ConnectionWatcher.alertVPN("ProtonVPN", up: true, detail: "Zurich, Switzerland", fullTunnel: true)
        case "vpndown": ConnectionWatcher.alertVPN("ProtonVPN", up: false, detail: nil, fullTunnel: true)
        case "ip": ConnectionWatcher.alertIP(VPNMonitor.Exit(ip: "185.159.157.12", city: "Zurich", country: "Switzerland", countryCode: "CH"))
        case "battery":
            ActivityCenter.shared.show(.notice(title: "AirPods Pro · 15%", detail: "Battery low", icon: "airpodspro", tone: .warning), for: 5)
        case "mic":
            ActivityCenter.shared.show(.notice(title: "Microphone on", detail: "Zoom", icon: "mic.fill", tone: .info), for: 5)
        case "agentdone":
            ActivityCenter.shared.show(.notice(title: "Claude Code finished", detail: "NotchApp", icon: "sparkles.rectangle.stack.fill"), for: 5)
        case "agentwaiting":
            ActivityCenter.shared.show(.notice(title: "Claude Code needs you", detail: "NotchApp", icon: "hand.raised.fill", tone: .warning), for: 5)
        case "lowdisk":
            ActivityCenter.shared.show(.notice(title: "8.2 GB free", detail: "Low disk space · Tools → Cleaner",
                                               icon: "externaldrive.fill.badge.exclamationmark", tone: .warning), for: 5)
        case "speed":
            ActivityCenter.shared.show(.notice(title: "↓ 748  ↑ 118 Mbps", detail: "Speed test", icon: "speedometer"), for: 5)
        case "converted":
            ActivityCenter.shared.show(.notice(title: "Compress Video", detail: "48.2 MB → 9.6 MB (−80%)", icon: "wand.and.stars"), for: 5)
        case "convertfail":
            ActivityCenter.shared.show(.notice(title: "Conversion failed", detail: "Clip.mov", icon: "wand.and.stars", tone: .warning), for: 5)
        default:
            DebugHooks.log("sim: unknown event \(event)")
        }
    }
}
#endif

#if NOTCH_DEBUG
/// Debug (`routebench`): each benchmark question through the on-device classifier and the model's
/// routing call (Search's model), with how long each took. Only routes: nothing is searched or run.
enum RouteBench {
    @MainActor
    static func run(input: URL, output: URL) async {
        let lines = ((try? String(contentsOf: input, encoding: .utf8)) ?? "").split(separator: "\n")
        var out = "q\twant\twant_fresh\tclassifier\tconfidence\tneeds_web\tclassifier_ms\tmodel\tmodel_ms\n"
        for line in lines {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let q = row["q"] as? String else { continue }
            let t0 = Date()
            let guess = RouteClassifier.guess(q)
            let classifierMS = Date().timeIntervalSince(t0) * 1000
            let t1 = Date()
            let model = await AITool.$current.withValue(.search) { try? await Router.understand(q) }
            let modelMS = Date().timeIntervalSince(t1) * 1000
            out += [q, row["route"] as? String ?? "", "\(row["fresh"] as? Bool ?? false)", guess?.route.rawValue ?? "-",
                    String(format: "%.2f", guess?.confidence ?? 0), String(format: "%.2f", guess?.needsWeb ?? 0),
                    String(format: "%.2f", classifierMS), model?.route.rawValue ?? "-", String(format: "%.0f", modelMS)].joined(separator: "\t") + "\n"
        }
        try? out.write(to: output, atomically: true, encoding: .utf8)
        DebugHooks.log("ROUTEBENCH done: \(lines.count) questions → \(output.path)")
    }

    /// Each line through Search's layers in the order `AssistantStore.run` tries them: the first that
    /// claims it is where it goes. Reads only (the clipboard too, for a parts list); runs nothing.
    @MainActor
    static func layers(input: URL, output: URL) async {
        let lines = ((try? String(contentsOf: input, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        var out = "q\tlayer\tdetail\n"
        for q in lines where !q.trimmingCharacters(in: .whitespaces).isEmpty && !q.hasPrefix("#") {
            var layer = "", detail = ""
            let (appName, explicit) = AppIndex.stripLaunchPrefix(q)
            let instant = AssistantStore.instantCommands(q)
            if explicit, let app = AppIndex.shared.search(appName, limit: 1).first, app.score >= 45 {
                layer = "LAUNCH"; detail = "\(app.app.name) \(app.score)"
            } else if instant.count == 1, instant[0].runsWithoutReview {
                layer = "INSTANT"; detail = instant[0].title
            } else if let r = PartsShopper.request(from: q) {
                layer = "PARTS"; if case .noList = r { detail = "no list" } else { detail = "list" }
            } else if RecallSearch.looksLikeRecall(q) {
                layer = "recall"; detail = RecallSearch.resolveTime(q.lowercased())?.label ?? ""
                detail += " apps=" + RecallSearch.apps(in: q.lowercased()).names.joined(separator: ",")
            } else if AppSettings.shared.screenQuestions && Router.isAboutScreen(q) {
                layer = "screen"
            } else if AppSettings.shared.guideEnabled && RecallSearch.asksToChangeFiles(q) {
                layer = "GUIDE"
            } else if let dev = DevSearch.route(for: q) {
                layer = dev.rawValue
            } else if HelpBrain.isAvailable && Router.isAboutApp(q) {
                layer = "help"
            } else {
                let routed = await Router.route(q, useAI: true)
                layer = routed.understanding.route.rawValue; detail = "by " + routed.how
            }
            if !instant.isEmpty, layer != "INSTANT" { detail += " [commands: " + instant.map(\.title).joined(separator: "; ") + "]" }
            out += "\(q)\t\(layer)\t\(detail)\n"
        }
        try? out.write(to: output, atomically: true, encoding: .utf8)
        DebugHooks.log("ROUTECHECK done: \(lines.count) lines → \(output.path)")
    }

    /// The tricky cases (scripts/routing/edge.json): Search's whole routing decision, with the
    /// file's made-up calendar, notes and files in place of the real ones.
    @MainActor
    static func edge(input: URL, output: URL) async {
        guard let data = try? Data(contentsOf: input),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fixtures = root["fixtures"] as? [String: [String]], let cases = root["cases"] as? [[String: Any]] else {
            DebugHooks.log("EDGEBENCH: couldn't read \(input.path)"); return
        }
        PersonalContext.fixtures = fixtures.flatMap { kind, titles in
            titles.compactMap { t in PersonalMatch.Kind(rawValue: kind).map { PersonalContext.Item(kind: $0, title: t, detail: "fixture") } }
        }
        defer { PersonalContext.fixtures = nil }
        var out = "q\twant\twant_also\tgot\tgot_also\thow\tms\n"
        for c in cases {
            guard let q = c["q"] as? String else { continue }
            let t = Date()
            let routed = await Router.route(q, useAI: true)
            out += [q, c["route"] as? String ?? "", c["also"] as? String ?? "-", routed.understanding.route.rawValue,
                    routed.also?.route.rawValue ?? "-", routed.how, String(format: "%.0f", Date().timeIntervalSince(t) * 1000)]
                .joined(separator: "\t") + "\n"
        }
        try? out.write(to: output, atomically: true, encoding: .utf8)
        DebugHooks.log("EDGEBENCH done: \(cases.count) cases → \(output.path)")
    }
}
#endif

