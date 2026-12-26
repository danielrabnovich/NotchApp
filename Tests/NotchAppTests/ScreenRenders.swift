import AppKit
import SwiftUI
import Testing
@testable import NotchApp

/// Screens drawn offscreen to look over: RENDER_DIR=<folder> swift test --filter ScreenRenders.
/// Run it with CFFIXED_USER_HOME set to a throwaway folder: it adds tasks and notes to show, and stops
/// before touching anything unless that folder is the one in use. Nothing is run. RENDER_ONLY=settings|search|tabs draws one group.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["RENDER_DIR"] != nil)) struct ScreenRenders {
    nonisolated private static let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RENDER_DIR"] ?? "/tmp", isDirectory: true)
    nonisolated private static let only = ProcessInfo.processInfo.environment["RENDER_ONLY"]

    init() throws {
        let home = try #require(ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], "set CFFIXED_USER_HOME to a throwaway folder")
        let real = String(cString: getpwuid(getuid()).pointee.pw_dir)
        func plain(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        let support = plain(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path)
        try #require(support.hasPrefix(plain(home) + "/") && !support.hasPrefix(plain(real) + "/"), "this would write to the real tasks and notes")
    }

    private func draw(_ name: String, size: CGSize, wait: Double = 0.45, dark: Bool = true, _ view: some View) async {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderBack(nil)
        try? await Task.sleep(for: .seconds(wait))
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: Self.dir.appendingPathComponent(name + ".png"))
        }
        window.orderOut(nil)
        window.contentView = nil
    }

    private func notch(_ name: String, _ size: CGSize = CGSize(width: 644, height: 250), wait: Double = 0.45, @ViewBuilder _ content: () -> some View) async {
        let view = content()
        await draw(name, size: CGSize(width: size.width + 32, height: size.height + 24), wait: wait,
                   view.frame(width: size.width, height: size.height).padding(.horizontal, 16).padding(.vertical, 12)
                       .foregroundStyle(.white).background(Color.black).environment(\.colorScheme, .dark).notchEnvironment())
    }

    @Test(.enabled(if: only == nil || only == "settings")) func settings() async {
        let panes = ProcessInfo.processInfo.environment["RENDER_PANES"]?.split(separator: ",").map(String.init)
        for pane in SettingsPane.allCases where panes?.contains(pane.rawValue) ?? true {
            print("RENDER \(pane.rawValue)") // the last one named is the one that hung, if one does
            SettingsRouter.shared.pane = pane
            await draw("settings-\(pane.rawValue)", size: CGSize(width: 900, height: 1100),
                       SettingsView().environmentObject(AppSettings.shared).environmentObject(CalendarManager.shared)
                           .background(Color(nsColor: .windowBackgroundColor)))
        }
    }

    @Test(.enabled(if: only == nil || only == "tabs")) func tabs() async throws {
        TaskStore.shared.add(TaskItem(title: "Send the contract to Maria"))
        TaskStore.shared.add(title: "Call the dentist tomorrow 10am")
        ScratchpadStore.shared.text = "Door code 4471\nPaint: warm white, eggshell"
        var stats = SystemSnapshot()
        stats.cpuUser = 0.32; stats.cpuSystem = 0.16; stats.gpu = 0.24; stats.cpuTemp = 71; stats.systemPower = 38.4
        stats.memory.total = 32 << 30; stats.memory.app = 14 << 30; stats.memory.wired = 4 << 30; stats.memory.compressed = 2 << 30
        stats.topCPU = [AppUsage(pid: 1, name: "Safari", bundlePath: "/Applications/Safari.app", cpu: 0.21, memory: 2 << 30),
                        AppUsage(pid: 2, name: "Music", bundlePath: "/System/Applications/Music.app", cpu: 0.04, memory: 1 << 30)]
        stats.topMemory = stats.topCPU; stats.topPower = stats.topCPU
        SystemMonitor.shared.preview(stats)
        defer { SystemMonitor.shared.preview(nil) }
        let model = NotchViewModel(notchSize: CGSize(width: 200, height: 32), hasPhysicalNotch: true, screenWidth: 1512)
        await notch("tab-tasks") { TasksTab(viewModel: model) }
        await notch("tab-timer") { TimerView(viewModel: model) }
        await notch("tab-shelf") { ShelfView(viewModel: model) }
        await notch("tab-controls", CGSize(width: 644, height: 160), wait: 1.2) { ControlsView(viewModel: model) }
        await notch("tab-mixer") { MixerView(viewModel: model) }
        await notch("tab-agents") { AgentsView() }
        await notch("tab-stats", wait: 1.5) { StatsView() }
        await notch("tab-home", CGSize(width: 644, height: 144)) { HomeView() }
        await notch("tab-ask") { AskView(viewModel: model) }
    }

    /// The chat window: its list of earlier chats (long, many-line and odd titles included), and a conversation.
    @Test(.enabled(if: only == nil || only == "chat")) func chat() async {
        let store = ChatStore.shared
        func window(_ name: String, _ size: CGSize = CGSize(width: 480, height: 540)) async {
            await draw("chat-" + name, size: size, ChatView().environmentObject(store).notchEnvironment().background(Color.gray))
        }
        store.clearHistory()
        store.newChat()
        store.browsing = true
        await window("history-empty")
        let long = "what am I supposed to put here\n\nI have the form open and it asks for a number I can't find anywhere, and the page before it asked for the same one"
        let day: TimeInterval = 86_400
        let chats: [(String, String, TimeInterval, String)] = [
            ("old one from last year", "It was the second one.", 400 * day, "chat"), ("Paint for the hallway", "Warm white, eggshell.", 40 * day, "chat"),
            ("Rename the invoices", "Renamed 12 files.", 12 * day, ChatStore.Saved.guide), ("red panda diet", "Mostly bamboo [1], about 1 to 2 kg a day [2].", 3 * day, ChatStore.Saved.search),
            ("/Users/someone/Documents/Mac/Cleanshot/CleanShot 2026-12-25 at 21.33.29.png This should be no right", "I can’t see the question.\nCould you add it?", day, "chat"),
            ("", "An answer with no title.", 60, "chat"), (long, "It’s the number printed on the back of the card.\n\n• Look under the barcode", 30, ChatStore.Saved.search),
        ]
        for c in chats {
            store.record(UUID(), title: c.0, lines: [.init(user: true, text: c.0.isEmpty ? "?" : c.0), .init(user: false, text: c.1)],
                         kind: c.3, updated: Date().addingTimeInterval(-c.2))
        }
        await window("history")
        await window("history-narrow", CGSize(width: 360, height: 320))
        store.open(store.history[0])
        await window("conversation")
        func list(_ name: String, _ list: ChatHistoryList) async {
            await draw("chat-list-" + name, size: CGSize(width: 360, height: 320),
                       list.environmentObject(store).foregroundStyle(.white).background(Color.black).environment(\.colorScheme, .dark).notchEnvironment())
        }
        await list("selected", ChatHistoryList(gutter: 10, fieldRadius: 17, selected: store.history[0].id))
        await list("clearing", ChatHistoryList(gutter: 10, fieldRadius: 17, clearing: true))
        await list("search", ChatHistoryList(gutter: 10, fieldRadius: 17, query: "panda"))
        await list("no-match", ChatHistoryList(gutter: 10, fieldRadius: 17, query: "zebra"))
        await draw("chat-list-hover", size: CGSize(width: 360, height: 60),
                   ChatHistoryRow(saved: store.history[0], selected: false, open: {}, delete: {}, hovering: true)
                       .foregroundStyle(.white).background(Color.black).environment(\.colorScheme, .dark).notchEnvironment())
        store.clearHistory()
        store.newChat()
    }

    @Test(.enabled(if: only == nil || only == "search")) func search() async {
        let store = AssistantStore.shared
        func result(_ name: String, height: CGFloat = 230, _ make: (inout AssistantStore.Job) -> Void) async {
            var job = AssistantStore.Job(query: "red panda diet")
            job.typed = "red panda diet"
            job.state = .done
            make(&job)
            await notch("search-" + name, CGSize(width: 644, height: height)) {
                ResultView(job: job, accent: .blue, excluded: .constant([]), selection: .constant(0), applyPlan: { _ in })
            }
        }
        let sources = ["Red panda | Diet, Habitat & Facts", "What do red pandas eat? A zookeeper explains", "Red Panda Network"].enumerated().map {
            WebSource(title: $0.element, url: URL(string: "https://example\($0.offset).org/red-panda")!, snippet: "Bamboo leaves and shoots make up most of what a red panda eats in a day.")
        }
        await result("running") { $0.state = .running(stage: "Thinking") }
        await result("slow") { $0.state = .running(stage: "Reading 3 pages"); $0.route = .web; $0.startedAt = Date().addingTimeInterval(-20) }
        await result("failed") { $0.route = .web; $0.state = .failed("Couldn’t reach Custom. Check it in Settings › Models, then try again.") }
        await result("guide-can") { $0.route = .actions; $0.guideCan = true; $0.state = .failed("That’s not something Search can do itself. Guide can do it on your Mac, and asks before anything risky.") }
        await result("web") { $0.route = .web; $0.sources = sources; $0.answer = "Red pandas mostly eat bamboo, about 1 to 2 kg a day [1].\n• They pick the tender leaf tips and shoots [2].\n• Fruit, eggs and small animals fill the gaps [1][3]." }
        await result("known") { $0.route = .web; $0.fromKnowledge = true; $0.answer = "Red pandas mostly eat bamboo leaves and shoots, with some fruit, eggs and insects." }
        await result("known-note") { $0.route = .web; $0.fromKnowledge = true; $0.note = "Nothing found on the web, so this wasn’t checked."; $0.answer = "Red pandas mostly eat bamboo leaves and shoots." }
        await result("links") { $0.route = .web; $0.sources = sources; $0.note = "The model didn’t answer, so here are the results." }
        await result("plan") {
            $0.route = .actions
            $0.plan = CommandPlanner.Plan(summary: "Adds a note and starts a timer", commands: [
                Command(action: .appendNote("Buy bamboo"), title: "Jot down “Buy bamboo”", subtitle: "Notes", icon: "note.text"),
                Command(action: .appendNote("x"), title: "Start a 10 min timer", subtitle: "Timer", icon: "timer"),
            ])
        }
        store.clear()
        let suggestions = SearchSuggestions.shared
        for (name, q) in [("list-question", "what do red pandas eat"), ("list-command", "timer 10 min"), ("list-miss", "define relationship goals"),
                          ("list-sum", "15% of 240"), ("list-directed", "search the web for kayaks")] {
            suggestions.update(q)
            try? await Task.sleep(for: .milliseconds(400))
            await notch("search-" + name) { SuggestionList(items: suggestions.items, selected: .constant(0), copied: nil, perform: { _ in }) }
        }
        UserDefaults.standard.set(true, forKey: "debugDryRun")
        store.ran([Command(action: .appendNote("red panda diet"), title: "Jot down", icon: "note.text")], for: "red panda diet")
        store.clear()
        UserDefaults.standard.removeObject(forKey: "debugDryRun")
        for (name, q) in [("list-reroute", "actually, use guide"), ("list-complaint", "that's not what i meant")] {
            suggestions.update(q)
            await notch("search-" + name, CGSize(width: 644, height: 420)) { SuggestionList(items: suggestions.items, selected: .constant(0), copied: nil, perform: { _ in }) }
        }
        suggestions.clear()
    }
}
