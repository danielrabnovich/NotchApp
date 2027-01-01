import AppKit
import NotchKit
import SwiftUI
import Testing
@testable import NotchApp

/// Screens drawn offscreen to look over: RENDER_DIR=<folder> swift test --filter ScreenRenders.
/// Run it with CFFIXED_USER_HOME set to a throwaway folder: it adds tasks and notes to show, and stops
/// before touching anything unless that folder is the one in use. Nothing is run. RENDER_ONLY=settings|schemes|search|tabs|chat|chatfiles|chatrows draws one group.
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

    /// Every window that follows the Mac's light or dark, in both, with something in it. RENDER_SCHEME=light|dark draws one.
    @Test(.enabled(if: only == nil || only == "schemes")) func schemes() async {
        seed()
        let wanted = ProcessInfo.processInfo.environment["RENDER_SCHEME"]
        let app = NSApplication.shared // none yet in a test run
        defer { app.appearance = nil }
        for dark in [false, true] where wanted == nil || wanted == (dark ? "dark" : "light") {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let mode = dark ? "dark" : "light"
            func both(_ name: String, _ w: CGFloat, _ h: CGFloat, _ view: some View) async {
                await draw("\(mode)-\(name)", size: CGSize(width: w, height: h), dark: dark,
                           view.environmentObject(AppSettings.shared).environmentObject(CalendarManager.shared)
                               .background(Color(nsColor: .windowBackgroundColor)))
            }
            // Glances' open from a stage that's drawn dark whatever the Mac is; Controls' don't.
            for item in [LiveItem.music, .timer, .cpu] { await both("popover-glance-\(item.rawValue)", 290, 230, ActivityOptions(item: item) {}.followsTheMac().environment(\.colorScheme, .dark)) }
            for action in [ControlAction.wifi, .keepAwake, .cleaner] { await both("popover-action-\(action.rawValue)", 290, 230, QuickActionDetails(action: action) {}) }
            for pane in SettingsPane.allCases {
                SettingsRouter.shared.pane = pane
                await both("settings-\(pane.rawValue)", 900, 1900, SettingsView())
            }
            for step in 0...1 { await both("welcome-\(step)", 560, 680, OnboardingView(step: step) {}) }
            let data = DataBrowserModel()
            for section in DataSection.allCases {
                data.section = section
                data.refresh()
                await both("data-\(section.rawValue)", 1080, 700, DataBrowserView(model: data))
            }
            await both("note", 390, 330, FloatingEditor())
            await both("sheet-workflow", 560, 560, WorkflowEditor(flow: NotchWorkflow(name: "Morning"), store: .shared))
            await both("sheet-snippet", 460, 380, LibraryEditor(item: LauncherItem(kind: .snippet, keyword: "sig", content: "Best,\nAda"), library: .shared))
            await both("sheet-snippet-error", 460, 380, LibraryEditor(item: LauncherItem(kind: .quicklink, keyword: "", content: "nope"), library: .shared))
            await both("sheet-unsloth", 560, 760, UnslothSetup())
            await both("sheet-licences", 560, 560, AcknowledgementsView())
            let files = GuideFileJob(changes: [
                .init(kind: .makeFolder, source: nil, target: URL(fileURLWithPath: "/tmp/Invoices")),
                .init(kind: .rename, source: URL(fileURLWithPath: "/tmp/scan 1.pdf"), target: URL(fileURLWithPath: "/tmp/Water bill.pdf")),
                .init(kind: .move, source: URL(fileURLWithPath: "/tmp/b.pdf"), target: URL(fileURLWithPath: "/tmp/Invoices/b.pdf"), problem: "A file has that name")])
            await both("guide-files", 480, 190, GuideFileList(job: files))
        }
    }

    /// Made-up captures, calls, clips, chats and tasks, for the throwaway folder `init` insists on.
    private func seed() {
        for item in [LiveItem.music, .timer, .cpu] { LiveActivities.shared.pin(item) }
        let now = Date()
        for (i, (app, name, title)) in [("com.apple.Safari", "Safari", "Lisbon in March"), ("com.apple.dt.Xcode", "Xcode", "NotchPanel.swift"), ("com.apple.mail", "Mail", "Re: The contract"), ("com.apple.Notes", "Notes", "Groceries")].enumerated() {
            for n in 0..<4 {
                RecallStore.shared.insert(.init(time: now.addingTimeInterval(Double(-i * 1800 - n * 240)), bundleID: app, appName: name, title: title,
                                                location: i == 0 ? "https://example.com/lisbon" : nil, text: "Warm by day, cool at night. Pack a jumper."))
            }
        }
        MeetingAssistant.shared.save(.init(title: "Design review", app: "Zoom", started: now.addingTimeInterval(-5400), ended: now.addingTimeInterval(-3600),
                                           lines: [.init(speaker: .you, text: "Shall we ship the lighter one?", at: now.addingTimeInterval(-5300)),
                                                   .init(speaker: .them, text: "Yes, once the contrast is right.", at: now.addingTimeInterval(-5200))],
                                           notes: "## Decisions\n- Ship the lighter one\n- Check contrast first", actions: ["Ada: measure the greys (Friday)"]))
        for (i, text) in ["https://developer.apple.com/design", "Let's move the review to Thursday at 3.", "#FF6B4A", "#F4F4F0", "brew install xcodegen"].enumerated() {
            ClipboardHistory.shared.add(.init(id: UUID(), kind: i == 0 ? .link : .text, text: text, date: now.addingTimeInterval(Double(-i * 600)), pinned: i == 1, sourceBundleID: "com.apple.Safari"))
        }
        ChatStore.shared.open(.init(id: UUID(), title: "Trip ideas", updated: now, lines: [
            .init(user: true, text: "Where's warm in March?"),
            .init(user: false, text: "**Lisbon** and `Seville` are around 20°C.\n\n```swift\nlet warm = true // yes\n```\n\n- [Weather](https://example.com)")]))
        ScratchpadStore.shared.text = "# Groceries\n- oat milk\n- lemons"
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

    /// What asks before it acts: Guide's strip, an agent at a permission question, the cleaner, the uninstaller.
    @Test(.enabled(if: only == nil || only == "asking")) func asking() async {
        let guide = GuideStore.shared
        defer { guide.preview(.idle) }
        let long = "Compare the cheapest flights to Lisbon in the first two weeks of March from every airport within two hours, with bags, and write a table with the total for two people and the links to book each of them"
        func strip(_ name: String) async { await notch("strip-" + name, CGSize(width: 520, height: GuideStrip.height)) { GuideStripView() } }
        guide.preview(.offering, offer: .init(kind: .task, job: "Mute the dev channel"))
        await strip("offer")
        guide.preview(.offering, offer: .init(kind: .agent(title: "Flights to Lisbon"), job: long + "\n\n" + long))
        await strip("offer-long")
        func step(_ say: String, _ effect: String?) -> GuideStore.RunStep { .init(number: 3, say: say, waiting: true, kind: .click, risky: true, effect: effect) }
        guide.preview(.doing, step: step("Confirm: send it", "Presses “Send” in Mail"))
        await strip("risky")
        guide.preview(.doing, step: step("Confirm: send the reply you asked for to everyone who was on the call this morning", "Types “" + long + "” and presses Return in Slack"))
        await strip("risky-long")

        func session(_ n: Int, _ words: String?, permission: Bool) -> AgentMonitor.Session {
            var s = AgentMonitor.Session(id: "claude:\(n)", tool: .claude, title: "Fix login", directory: "/Users/someone/Code/site\(n)", state: .waiting, updated: Date(), pid: 1)
            s.lastWords = words; s.asksPermission = permission
            return s
        }
        AgentMonitor.shared.preview([session(1, "Run: rm -rf build && npm run build -- --mode production --config ./config/a/very/long/path/that/keeps/going.json && ./deploy.sh staging", permission: true),
                                     session(2, "Should the button say Save or Done?\n\n1. Save\n2. Done\n3. Neither", permission: false), session(3, nil, permission: true)])
        await notch("agents-asking") { AgentsView() }
        AgentMonitor.shared.preview([])

        func items(_ count: Int, _ prefix: String) -> [Cleaner.Item] {
            (1...count).map { .init(url: URL(fileURLWithPath: "/Users/someone/Downloads/\(prefix) \($0).dmg"), size: Int64(900 - $0) << 20, date: Date().addingTimeInterval(-86_400 * 40)) }
        }
        Cleaner.shared.preview([.init(id: .appCaches, items: items(60, "Cache")), .init(id: .installers, items: items(45, "Installer")),
                                .init(id: .trash, items: items(1, "Trash"))])
        await notch("cleaner") { CleanerPane() }
        AppUninstaller.shared.preview(.init(appURL: URL(fileURLWithPath: "/Applications/Safari.app"), name: "A Rather Long Application Name", bundleID: "com.example.app", appSize: 1 << 30, leftovers: []),
                                      message: "A Rather Long Application Name is also in Applications, so its settings and data stay")
        await notch("uninstall-copy") { CleanerPane() }
        AppUninstaller.shared.preview(nil)
        // As a new install sees it, and with the update checks picked.
        let settings = AppSettings.shared, checks = settings.updateChecks, controls = settings.controlsEnabled
        defer { settings.updateChecks = checks; settings.controlsEnabled = controls }
        for on in [false, true] {
            settings.updateChecks = on
            await draw("welcome-updates-\(on ? "on" : "off")", size: CGSize(width: 560, height: 680),
                       OnboardingView {}.environmentObject(settings).background(Color(nsColor: .windowBackgroundColor)))
        }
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
        await chatOffers()
    }

    /// What comes up over the chat's field as you type, and what it becomes once it's sent.
    private func chatOffers() async {
        let store = ChatStore.shared
        LiveCards.shared.loadNow(from: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Places.tsv"))
        let small = CGSize(width: 360, height: 320)
        func typed(_ name: String, _ draft: String, _ size: CGSize = CGSize(width: 480, height: 540)) async {
            await draw("chat-type-" + name, size: size, ChatView(draft: draft).environmentObject(store).notchEnvironment().background(Color.gray))
        }
        func say(_ q: String) async {
            store.send(q)
            for _ in 0..<200 where store.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
        }
        await typed("sum", "22*300")
        await typed("colour", "#ff6a3d")
        await typed("json-narrow", #"{"id":42,"name":"Ada","tags":["a","b"],"active":true}"#, small)
        await typed("sum-narrow", "22*30+15", small)
        await typed("rows", "settings")
        await typed("command", "timer 10m")
        await typed("command-narrow", "volume 40", small)
        EmojiPicker.shared.load(from: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Emoji.json"))
        for _ in 0..<100 where EmojiPicker.shared.catalog == nil { try? await Task.sleep(for: .milliseconds(50)) }
        await typed("emoji", "well done :tad")
        await typed("emoji-narrow", ":heart", small)
        await typed("sentence", "how do magnets work and why do some metals not stick to them")
        for q in ["22*300", "how far is tokyo from paris", "((4+5)*3-7)/2^3 + 22*30 + 15*2 - 7 + 1234567", "flip a coin"] { await say(q) }
        await typed("replies", "")
        await typed("replies-narrow", "", small)
        await typed("over-replies", "100 / 3")
        for q in ["chmod 755", "sha256 hello", "http 404", "this month"] { await say(q) }
        await typed("dev-replies", "")
        await typed("over-replies-narrow", "15 + 27 + 3 + 40 + 8", small)
        store.newChat()
        await say("timer 10m")
        await typed("timer", "")
        TimerStore.shared.pause()
        await typed("timer-paused-narrow", "", small)
        TimerStore.shared.reset()
        await typed("timer-over", "")
        store.newChat()
        store.clearHistory()
    }

    /// Files in chats: sent, waiting to go, being read, gone; and a reply's other endings.
    @Test(.enabled(if: only == nil || only == "chatfiles")) func chatFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("render files \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kept = ChatPictures.folder
        ChatPictures.folder = folder.appendingPathComponent("kept")
        defer { ChatPictures.folder = kept; try? FileManager.default.removeItem(at: folder) }
        func picture(_ name: String, _ w: Int, _ h: Int, _ color: NSColor) throws -> URL {
            let image = NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
                NSGradient(starting: color, ending: .white)?.draw(in: rect, angle: 60)
                NSString(string: "\(w) × \(h)").draw(at: NSPoint(x: 12, y: 8), withAttributes: [.font: NSFont.systemFont(ofSize: CGFloat(min(w, h)) / 5, weight: .bold)])
                return true
            }
            let url = folder.appendingPathComponent(name)
            try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])).write(to: url)
            return url
        }
        let wide = try picture("Screenshot 2026-01-15 at 09.30.00 with a very long name indeed.png", 900, 560, .systemBlue)
        let sliver = try picture("one line.png", 900, 60, .systemOrange)
        let tall = try picture("page.png", 400, 1400, .systemGreen)
        let tiny = try picture("icon.png", 48, 48, .systemRed)
        let notes = folder.appendingPathComponent("meeting notes from the long planning day, final version (2).txt")
        try Data("Hello".utf8).write(to: notes)
        let long = folder.appendingPathComponent("log.txt")
        try Data(String(repeating: "line of the log\n", count: 4000).utf8).write(to: long)

        let store = ChatStore.shared
        store.clearHistory()
        store.newChat()
        func window(_ name: String, _ size: CGSize = CGSize(width: 480, height: 540)) async {
            await draw("files-" + name, size: size, wait: 0.7, ChatView().environmentObject(store).notchEnvironment().background(Color.gray))
        }
        func sent(_ urls: [URL]) throws -> [SentFile] {
            try urls.map { url in
                let a = try ChatAttachments.load(url)
                if case .image(let data) = a.content { ChatPictures.save(data, as: a.id) }
                var file = SentFile(a)
                file.path = url.path
                return file
            }
        }
        func line(_ text: String, _ files: [SentFile]) -> ChatStore.Saved.Line {
            .init(user: true, text: text, files: files.map(\.name), attached: files)
        }
        let answer = ChatStore.Saved.Line(user: false, text: "Leave them all unticked [1]. See https://example.com/help/forms, or [the guide](https://example.com/guide).",
                                          sources: [.init(title: "Help", url: URL(string: "https://example.com/help")!, snippet: "")])
        func open(_ lines: [ChatStore.Saved.Line]) { store.open(.init(id: UUID(), title: "which of these should I pick", updated: Date(), lines: lines)) }

        open([line("which of these should I pick", try sent([wide])), answer])
        await window("one")
        await window("one-narrow", CGSize(width: 360, height: 320))
        open([line("", try sent([sliver])), answer, line("and this", try sent([tall]))])
        await window("sliver-tall")
        open([line("compare these", try sent([wide, sliver, tall, tiny])), answer, line("these too", try sent([notes, tiny]))])
        await window("several")
        await window("several-narrow", CGSize(width: 360, height: 480))
        // A chat from before pictures were kept, and one whose picture is gone.
        open([.init(user: true, text: "which of these should I pick", files: ["Screenshot 2026-01-15 at 09.30.00.png"]), answer,
              line("and here", [SentFile(name: "gone.png", picture: UUID(), width: 900, height: 500, bytes: 81_000)])])
        await window("gone")

        open([line("which of these should I pick", []), answer, line("sure?", []), answer])
        store.edit(store.messages[2])
        await window("editing")
        store.cancelEdit()
        store.attach([wide, notes, long, tall, tiny])
        try await Task.sleep(for: .seconds(0.6))
        await window("waiting")
        await window("waiting-narrow", CGSize(width: 360, height: 320))
        store.newChat()
        store.attach([wide])
        try await Task.sleep(for: .seconds(0.4))
        await window("waiting-empty")
        store.newChat()
        store.clearHistory()
    }

    @Test(.enabled(if: only == nil || only == "chatrows")) func chatRows() async {
        let store = ChatStore.shared
        func row(_ name: String, height: CGFloat, _ message: ChatStore.Message, hovering: Bool = false, isLast: Bool = true) async {
            await draw("row-" + name, size: CGSize(width: 440, height: height),
                       MessageRow(message: message, isLast: isLast, hovering: hovering).padding(12).environmentObject(store)
                           .foregroundStyle(.white).background(Color.black).environment(\.colorScheme, .dark).notchEnvironment())
        }
        var mine = ChatStore.Message(role: .user, text: "a long question that takes up all the room there is on its line, and then goes on to another")
        await row("mine-hover", height: 90, mine, hovering: true)
        mine.unread = [URL(fileURLWithPath: "/tmp/Screenshot 2026-01-15 at 09.30.00 with a very long name indeed.png")]
        await row("mine-reading", height: 140, mine)
        await row("stopped", height: 90, ChatStore.Message(role: .assistant, text: "", state: .failed(ChatStore.Message.stopped)))
        await row("failed", height: 110, ChatStore.Message(role: .assistant, text: "", state: .failed("Couldn't reach the server. Check that it's running, then try again.")))
        await row("broke-off", height: 140, ChatStore.Message(role: .assistant, text: "It's the second one, because", state: .failed("The network connection was lost.")))
    }

    /// Scrolled up to read, the chat stays there; at the end, it keeps to the end.
    @Test(.enabled(if: only == nil || only == "chatrows")) func chatKeepsYourPlace() async throws {
        let store = ChatStore.shared
        store.open(.init(id: UUID(), title: "long", updated: Date(), lines: (0..<16).map {
            .init(user: $0 % 2 == 0, text: String(repeating: "Line \($0) of a long conversation. ", count: 6))
        }))
        let host = NSHostingView(rootView: ChatView().environmentObject(store).notchEnvironment())
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 480, height: 540), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil; store.newChat() }
        func settle() async { try? await Task.sleep(for: .seconds(0.4)); host.layoutSubtreeIfNeeded() }
        func scrollers(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrollers) }
        await settle()
        let scroll = try #require(scrollers(host).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        func below() -> CGFloat { (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.maxY }
        func resize(_ height: CGFloat) async { window.setContentSize(NSSize(width: 480, height: height)); await settle() }
        #expect(below() < 40)
        await resize(400)
        #expect(below() < 40, "kept to the end as the room shrank")
        // Up to read, then the room changes again.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 200))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle()
        let up = below()
        #expect(up > 100)
        await resize(360)
        #expect(below() > 100, "left where it was")
        await resize(420)
        #expect(below() > 100, "and again")
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: Self.dir.appendingPathComponent("row-scrolled-up.png"))
        }
        // A trackpad arrives in steps, not one jump; then back down to the end.
        for _ in 0..<200 where below() > 1 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY + min(60, below())))
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(5))
        }
        await settle()
        await resize(340)
        #expect(below() < 40, "keeping up again")
    }

    /// A very long chat still opens at once (its rows are all laid out, for exact scrolling).
    @Test(.enabled(if: only == nil || only == "chatrows")) func aLongChatOpensQuickly() {
        let store = ChatStore.shared
        store.open(.init(id: UUID(), title: "long", updated: Date(), lines: (0..<200).map {
            .init(user: $0 % 2 == 0, text: String(repeating: "Line \($0) of a **long** conversation, with `code` in it [1].\n- and a point\n", count: 4))
        }))
        defer { store.newChat() }
        let took = ContinuousClock().measure {
            let host = NSHostingView(rootView: ChatView().environmentObject(store).notchEnvironment())
            host.sizingOptions = []
            host.frame = CGRect(x: 0, y: 0, width: 480, height: 540)
            host.layoutSubtreeIfNeeded()
        }
        print("LONGCHAT \(took)")
        #expect(took < .seconds(1.5))
    }

    /// The cards that aren't dots, wide and in a narrow chat.
    @Test(.enabled(if: only == nil || only == "dev")) func dev() async {
        func part(_ s: String) -> String { Data(s.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "") }
        func jwt(_ body: String) -> String { part(#"{"alg":"HS256","typ":"JWT"}"#) + "." + part(body) + ".c2lnbmF0dXJlc2lnbmF0dXJlc2ln" }
        let now = Int(Date().timeIntervalSince1970)
        let suggestions = SearchSuggestions.shared
        defer { suggestions.clear(); LiveCards.shared.pretend = nil }
        LiveCards.shared.pretend = { f in
            f.clipboard = { "The quick brown fox jumps over the lazy dog.\nIt did so twice on Tuesday, and once more on Friday with order 66." }
            f.copies = { ("func greet() {\n    print(\"hi\")\n}\n// done", "func greet(_ name: String) {\n    print(\"hi \\(name)\")\n}\n// done") }
        }
        let json = #"{"id":42,"name":"Ada","tags":["a","b"],"active":true,"manager":null,"address":{"city":"London","zip":"N1 9GU"}}"#
        let good = jwt("{\"sub\":\"1234567890\",\"name\":\"Ada Lovelace\",\"role\":\"admin\",\"iat\":\(now - 2400),\"exp\":\(now + 1300)}")
        let gone = jwt("{\"sub\":\"42\",\"iat\":\(now - 400_000),\"exp\":\(now - 200_000)}")
        let colours = ["#ff6a3d", "#1e293b", "#ffe14d", "contrast #777 on white", "contrast #ffd000 on #ffffff", "#ff0080 to #7928ca", "gradient #0f2027 to #203a43 to #2c5364 135deg"]
        let times = ["0 9 * * 1-5", "*/15 * * * *", "cron every monday and thursday at 17:30", "0 */6 1 * *", "1789583400", "timestamp"]
        let ids = ["uuid", "uuid v7", "sha256 hello", "md5 hello", "sha512 the quick brown fox", "sha256", good, gone]
        let code = [json, "{\n  \"a\": 1,\n  \"b\" 2,\n  \"c\": 3\n}", "json", "diff", "regex \\d+ in order 66 and 12 of 2027", "regex \\b\\w{5}\\b", "regex [0-9 in abc"]
        let web = ["http 404", "http 200", "http 503", "http 431", "10.0.0.0/22", "192.168.1.77/24", "chmod 755", "chmod 6", "-rw-r--r--"]
        let text = ["base64 Hello, World!", "base64 decode SGVsbG8sIFdvcmxkIQ==", "url encode name=Zoë & co", "url encode plain", "camel case user profile image url", "title case the quick brown fox jumps over"]
        let shapes = ["1920x1080 aspect ratio", "9:16 at 1080", "3440x1440 ratio", "cubic-bezier(.34, 1.56, .64, 1)", "ease-in-out", "unicode é", "u+1f600", "→", "u+fdfa"]
        let rest = ["qr https://example.com/hello", "strong password", "password 40", "lorem", "lorem 40 words", "word count", "5 GB at 100 Mbps", "80 gb at 2.5 gbps", "define serendipity", "define run", "define ephemeral", "define set", "define kubernetes", "this month", "august 2026", "february 2027"]
        for (i, q) in (colours + times + ids + code + web + text + shapes + rest).enumerated() {
            suggestions.update(q)
            guard let card = suggestions.card else { Issue.record("no card: \(q)"); continue }
            let height = LiveCardView.height(of: card)
            for (kind, width) in [("wide", 634.0), ("slim", 326)] {
                let view = LiveCardView(card: card, selected: true, copied: false).frame(width: width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black).environment(\.colorScheme, .dark)
                await draw(String(format: "dev-%@-%02d", kind, i), size: CGSize(width: width + 12, height: height + 10), wait: 0.05, view)
            }
        }
    }

    /// The cards that show while you type, at the widths and wordings most likely to go wrong.
    @Test(.enabled(if: only == nil || only == "live")) func live() async {
        LiveCards.shared.loadNow(from: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Places.tsv"))
        let suggestions = SearchSuggestions.shared
        for (name, q) in [("far", "how far is"), ("far-one", "how far is tokyo"), ("far-two", "how far is tokyo from paris"), ("far-close", "how far is oxford from london"),
                          ("far-across", "how far is auckland from madrid"), ("far-long", "distance between san francisco de macorís and ho chi minh city"),
                          ("time", "what time is it"), ("time-there", "what time is it in tokyo"), ("time-day", "what time is it in new york"),
                          ("time-long", "what time is it in petropavlovsk-kamchatsky"), ("bill-start", "$184 dinner"), ("bill-four", "$184 dinner, 4 people"),
                          ("bill-tip", "$184 dinner, 4 people, 20% tip"), ("bill-many", "$2,450,000.55 dinner for 24 people with 18% tip"), ("bill-seven", "€96 lunch, 7 people")] {
            suggestions.update(q)
            await notch("live-" + name, CGSize(width: 644, height: 190), wait: 0.6) {
                SuggestionList(items: suggestions.items, card: suggestions.card, selected: .constant(0), copied: nil, perform: { _ in })
                    .padding(SuggestionList.inset)
                    .notchSurface(RoundedRectangle(cornerRadius: SuggestionList.radius, style: .continuous))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        // The rest of them, with a made-up day, battery and sky.
        LiveCards.shared.pretend = { f in
            let day = Calendar.current.startOfDay(for: Date())
            f.busy = { start in [(9.0, 9.5), (10, 11.5), (15, 16), (16, 16.5)].map { DateInterval(start: start.addingTimeInterval($0.0 * 3600), end: start.addingTimeInterval($0.1 * 3600)) } }
            f.now = day.addingTimeInterval(13.2 * 3600)
            f.near = f.places?.named("new york")
            f.battery = { .init(level: 64, charging: true, minutes: 48) }
            f.storage = { (212_000_000_000, 994_000_000_000) }
            f.memory = { (9 << 30, 32 << 30) }
            f.weather = { place, n in
                let kinds: [String: LiveFacts.Weather.Kind] = ["Lisbon": .clear, "London": .rain, "Oslo": .snow, "Miami": .storm, "San Francisco": .fog, "Paris": .partly, "Berlin": .cloud]
                return place?.name == "Tokyo" ? nil : .init(place: place?.name ?? "Here", temperature: "\(61 + n)°", detail: "feels 58° · 52° to 66°", kind: kinds[place?.name ?? ""] ?? .clear, night: place == nil)
            }
            f.luck = 11
        }
        let more = ["am i free tomorrow", "am i free today", "my day friday", "3pm in tokyo", "3pm in tokyo and london", "9am in paris, tokyo, sydney and london", "timer 10 min", "timer 1 min", "pomodoro", "battery", "storage",
                    "ram", "sunset in lisbon", "sunset in tokyo", "daylight", "moon", "full moon", "weather", "weather in lisbon", "weather in paris", "weather in berlin", "weather in london", "weather in oslo", "weather in miami",
                    "weather in san francisco", "weather in tokyo", "flip a coin", "roll a die", "roll 2 dice", "roll 10 dice", "random number between 1 and 100", "pick pizza, sushi or tacos", "wake up at 7",
                    "$300k over 30 years at 6%", "15% of 240", "20% off $80", "12 x 7", "5 miles in km", "72 f in c", "250 kg in lbs", "days until christmas", "days until halloween", "year progress", "#ff6a3d", "navy hex", "ivory hex",
                    "y = x^2 - 4", "y = sin(x)", "y = tan(x)", "plot 1/x", "y = x^3 - 4x + 2 sin(x) - 1", "255 in binary", "4026531840 in binary", "sos in morse", "hello there in morse",
                    "22*300", "22*30+15", "1234567 * 89", "1500 - 275", "100 / 3", "15 + 27 + 3 + 40 + 8", "240 + 15%", "240 - 15%", "2^10", "sqrt(2)*3", "-22*3", "2^1000", "22*30+", "99999999*99999999", "((4+5)*3-7)/2^3 + 22*30+15*2-7",
                    "average of 4, 8 and 15", "80 is what percent of 240", "percent change from 80 to 60", "2x + 3 = 11", "x^2 - 4 = 0", "sin(x) = 0.5", "5 ft 11 in in cm", "180 cm in feet", "days since march 3", "what day is july 4",
                    "45 days from now", "time difference tokyo london", "what time should i go to bed", "timer 90 seconds", "60*60*24*365 + 12345.678 * 2", "3 + 4", "$1.5m / 12", "15000 - 2750", "10k + 2.5k + 999", "100 / 4", "1000 / 24", "3.5*2.2", "5000*2", "999*999*999", "1/3", "1 x 9", "50*50", "0o755", "2026 in hex", "255 in binary", "18446744073709551615 in binary", "ff in octal", "1201 base 3 to decimal", "0xff + 0b101 in hex", "-5 in binary", "2026 in roman numerals", "5 choose 2", "log base 2 of 8", "1295 in base 36"]
        // (RENDER_HALF=0 or 1: every other one, for two runs side by side.)
        let half = ProcessInfo.processInfo.environment["RENDER_HALF"].flatMap(Int.init)
        for (i, q) in more.enumerated() where half == nil || i % 2 == half {
            suggestions.update(q)
            await notch(String(format: "more-%02d", i), CGSize(width: 644, height: 114), wait: 0.12) {
                SuggestionList(items: suggestions.items, card: suggestions.card, selected: .constant(0), copied: nil, perform: { _ in }).frame(height: 104, alignment: .top).clipped()
            }
        }
        LiveCards.shared.pretend = nil

        // The whole page, in the height the notch gives it: the bar, the card and its rows all fit.
        let model = NotchViewModel(notchSize: CGSize(width: 200, height: 32), hasPhysicalNotch: true, screenWidth: 1512)
        model.tab = .ask
        model.isOpen = true
        for (name, q) in [("page-empty", ""), ("page-far", "how far is tokyo from paris"), ("page-bill", "$184 dinner"), ("page-sum", "22*30+15"), ("page-maybe", "24/7"), ("page-define", "define serendipity"), ("page-json", #"{"id":42,"name":"Ada","tags":["a","b"],"active":true}"#), ("page-colour", "#ff6a3d"), ("page-tools", "dev tools")] {
            suggestions.update(q)
            let height = model.openSize.height - model.notchSize.height
            suggestions.clear()
            Task { try? await Task.sleep(for: .milliseconds(250)); suggestions.update(q) }
            await notch("live-" + name, CGSize(width: 644, height: height - 24), wait: 1.4) { AskView(viewModel: model) }
        }
        // The line under an empty bar when AI is on, with each of its examples.
        for (i, example) in AIStatusLine.examples.enumerated() {
            await notch("live-hint-\(i)", CGSize(width: 644, height: 40), wait: 0.1) { AIStatusLine(ready: example) }
        }
        // Return on "timer 10 min", a little later.
        suggestions.clear()
        let timer = TimerStore.shared
        timer.mode = .timer; timer.timerMinutes = 10; timer.start()
        suggestions.holdTimer()
        let held = model.openSize.height - model.notchSize.height
        suggestions.clear()
        Task { try? await Task.sleep(for: .milliseconds(250)); suggestions.holdTimer() }
        await notch("live-page-timer", CGSize(width: 644, height: held - 24), wait: 1.4) { AskView(viewModel: model) }
        timer.reset()
        suggestions.clear()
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
