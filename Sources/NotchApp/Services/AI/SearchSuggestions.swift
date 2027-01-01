import AppKit
import NotchKit
import SwiftUI

/// What the search bar offers while you type, before pressing Return.
enum Suggestion: Identifiable, Equatable {
    case answer(QuickAnswers.Answer)
    case app(AppIndex.App)
    case file(URL)
    case search(String)
    case command(Command)
    /// Hand the request to the model to turn into tasks, notes or timers.
    case plan(String)
    /// Carry out an instruction in the app in front ("export this as a PDF").
    case doInApp(String, app: String)
    /// A request sent to a place of the person's choosing: the last one again ("actually, use Guide",
    /// "that's not what I meant"), or a new one that names it ("ask Guide to …").
    case send(String, to: SearchReroute)
    /// Words about the last answer ("what about tomorrow"), carried on in a chat.
    case followUp(String, about: String)

    var id: String {
        switch self {
        case .answer(let a): "answer:\(a.title)"
        case .app(let a): "app:\(a.id)"
        case .file(let u): "file:\(u.path)"
        case .search(let q): "search:\(q)"
        case .command(let c): "command:\(c.title)"
        case .plan(let q): "plan:\(q)"
        case .doInApp(let q, _): "app:do:\(q)"
        case .send(let q, let place): "send:\(place.title):\(q)"
        case .followUp(let q, _): "follow:\(q)"
        }
    }
}

/// Builds the live list: an instant answer, matching apps, files whose names match, and
/// "Search for …" (the full search, with AI when a model is ready).
@MainActor
final class SearchSuggestions: ObservableObject {
    static let shared = SearchSuggestions()

    @Published private(set) var items: [Suggestion] = []
    /// What's being asked, drawn above the rows while it's typed. Once it `leads` it stands for the
    /// first row: Return copies an answer, and starts a timer.
    @Published private(set) var card: LiveCard?
    @Published var selected = 0
    /// File matches are on their way: the list holds placeholder rows for them so they don't pop in.
    @Published private(set) var loadingFiles = false
    private var fileTask: Task<Void, Never>?

    /// Rows the list shows at most before it scrolls.
    static let maxRows = 5
    /// Placeholder rows held while file matches load. Files and screenshots can fill the list, so
    /// hold all of it: when fewer arrive the list shrinks, which reads better than rows popping in.
    var placeholderRows: Int { loadingFiles ? max(0, visibleRows - rows) : 0 }
    /// Rows there's room for: two under a card.
    var visibleRows: Int { card == nil ? Self.maxRows : 2 }
    /// Rows in the list; an answered card isn't one.
    private var rows: Int { items.count - (card?.leads == true ? 1 : 0) }
    private var query = ""
    var currentQuery: String { query }
    /// A timer was just started from its card, which stays up under the empty bar and runs down.
    private(set) var holding = false

    func update(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        query = q
        fileTask?.cancel()
        loadingFiles = false
        guard !q.isEmpty else {
            LiveCards.shared.forgetWeather()
            if !holding { set([]) }
            return
        }
        holding = false
        if let rows = guiding(q) {
            set(rows)
            return
        }
        if q.lowercased() == "float note" {
            let show = Command.Closure(id: "floatNote") { FloatingNote.shared.show(); return nil }
            set([.command(Command(action: .perform(show), title: "Float scratchpad", icon: "note.text", verb: "Open"))])
            return
        }
        if let rows = LauncherLibrary.shared.commands(q) ?? WorkflowStore.shared.commands(q) {
            offer(rows, for: q)
            return
        }
        AppIndex.shared.refreshIfNeeded()
        // A search may look for pictures by description: have MobileCLIP loaded by the time it runs.
        if q.count >= 3 { VisualSearch.prewarm() }

        // Commands ("task …", "note …", "timer 10m") lead; the "/" list shows nothing else.
        let commands = CommandParser.parse(q)
        if !commands.isEmpty, commands.allSatisfy({ if case .template = $0.action { true } else { false } }) {
            // The "/" list is asked for as a list; anything else can be searched for too.
            if q.hasPrefix("/") || ["?", "help", "commands"].contains(q.lowercased()) { set(commands.map { .command($0) }) }
            else { offer(commands, for: q) }
            return
        }
        let acts = commands.contains { if case .show = $0.action { false } else if case .settings = $0.action { false } else { true } }

        // Settings: "turn off haptics" / "settings glances" lead; a plain "haptics" offers them after search.
        let (settingRows, explicitSettings) = PaletteCommands.settings(q)
        if explicitSettings, !settingRows.isEmpty {
            offer(settingRows, for: q)
            return
        }
        // AI Commands: "ai …" lists them; a command's name on its own offers it.
        let (aiCommands, explicitAI) = AICommandStore.shared.matches(q)
        let aiRows = aiCommands.map { c in
            Command(action: .aiCommand(c.id), title: c.name,
                    subtitle: c.output == .replace ? "Replaces the selected text" : "On the selected text",
                    icon: c.icon, verb: c.output == .replace ? "Replace" : "Run")
        }
        if explicitAI {
            offer(aiRows, for: q)
            return
        }
        // Menus of the app in front: "menu …" searches them all; otherwise a couple of close ones.
        MenuSearch.shared.prepare()
        let explicitMenu = q.lowercased().hasPrefix("menu ")
        let menuQuery = explicitMenu ? String(q.dropFirst(5)) : q
        let menuRows = (explicitMenu || q.count >= 3) ? MenuSearch.shared.matches(menuQuery, limit: explicitMenu ? 6 : 2).map { ref in
            Command(action: .menuItem(ref), title: ref.item.title,
                    subtitle: ([ref.appName] + ref.item.path).joined(separator: " › ") + (ref.item.shortcut.map { "  \($0)" } ?? ""),
                    icon: "filemenu.and.selection", verb: "Run")
        } : []
        if explicitMenu, !menuRows.isEmpty {
            offer(menuRows, for: q)
            return
        }
        // Shortcuts from the Shortcuts app: "shortcut …" lists them; a name (or "run …") offers it.
        let shortcuts = ShortcutsApp.shared
        shortcuts.refreshIfStale()
        let lowerQ = q.lowercased()
        if let prefix = ["shortcuts", "shortcut"].first(where: { lowerQ == $0 || lowerQ.hasPrefix($0 + " ") }) {
            let rows = shortcuts.matches(String(q.dropFirst(prefix.count)), limit: 6).map { shortcuts.command($0, context: AppActions.shared.context) }
            offer(rows.isEmpty ? [Command(action: .openURL(URL(string: "shortcuts://")!), title: "No Shortcut matches",
                                          subtitle: "Open the Shortcuts app", icon: "square.2.layers.3d", verb: "Open").missed]
                               : rows, for: q)
            return
        }

        var head: [Suggestion] = commands.filter { !$0.isMiss }.map { .command($0) }
        // "export this as pdf" with an app in front: do it there.
        if AssistantStore.shared.aiAvailable(for: .search), AppDo.looksLikeInstruction(q), let app = AppActions.shared.context?.appName {
            head.append(.doInApp(q, app: app))
        }
        // What fits the app in front ("summ" in Safari → Summarize page).
        head += AppActions.shared.matches(q, limit: 2).map { .command($0) }
        // With a model, "plan a trip to Lisbon" or "remind me to … and …" can become a set of actions.
        if AssistantStore.shared.aiAvailable(for: .search), CommandPlanner.looksLikeRequest(q) { head.append(.plan(q)) }
        var card = LiveCards.shared.read(raw)
        // A command says what it does better than an answer about its words.
        if card?.isAnswer == true, acts, !head.isEmpty { card = nil }
        let answer = card?.isAnswer == true ? card.map(QuickAnswers.Answer.init) : QuickAnswers.answer(q)
        if let answer { head.insert(.answer(answer), at: card?.isAnswer == true ? 0 : head.count) }
        if answer != nil, card?.isAnswer == false { card = nil }
        // A timer: to start, or the one that's going.
        if case .command(let c)? = head.first {
            if case let .startTimer(minutes, seconds) = c.action { card = LiveCards.timer(seconds: minutes * 60 + seconds) }
            if case .startPomodoro = c.action { card = LiveCards.timer(seconds: TimerStore.shared.focusMinutes * 60) }
        }
        if ["timer", "time left", "timer left", "how long left", "how much time is left", "pause timer", "stop timer", "resume timer"].contains(q.lowercased()),
           let running = LiveCards.running { card = running }
        let (appQuery, explicit) = AppIndex.stripLaunchPrefix(q)
        let apps = AppIndex.shared.search(appQuery, limit: explicit ? 3 : 2)
        // A Shortcut whose name starts with what's typed leads, like a strong app match.
        let shortcutHits = appQuery.count >= 3 ? shortcuts.matches(appQuery, limit: 2) : []
        let leading = shortcutHits.filter { $0.name.lowercased().hasPrefix(appQuery.lowercased()) }
        head += leading.map { .command(shortcuts.command($0, context: AppActions.shared.context)) }
        // A strong app match (its name's start, or its words' starts: "lms", "vsc") goes first;
        // otherwise the full search does.
        let strong = apps.first.map { explicit || ($0.score >= 80 && !q.contains(" ")) } ?? false
        if strong, let top = apps.first { head.append(.app(top.app)) }
        head.append(.search(q))
        // "24/7" is a search first, but it could have been a sum: the answer's under it, and how to ask for it.
        if answer == nil, let sum = QuickAnswers.maybeSum(q) { head.append(.answer(sum)) }
        head += commands.filter(\.isMiss).map { .command($0) }
        head += shortcutHits.filter { !leading.contains($0) }.prefix(1).map { .command(shortcuts.command($0, context: AppActions.shared.context)) }
        head += aiRows.prefix(2).map { .command($0) }
        head += settingRows.prefix(2).map { .command($0) }
        head += menuRows.map { .command($0) }
        head += apps.dropFirst(strong ? 1 : 0).filter { explicit || $0.score >= 60 }.map { .app($0.app) }
        set(Array(head.prefix(6)), card: card)

        // File names, after a short pause so every keystroke doesn't hit Spotlight.
        guard q.count >= 3, !acts, answer == nil else { return }
        loadingFiles = true
        publishRows()
        fileTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            await FolderAccess.shared.ensure()
            let files = await Task.detached { FileFinder.quickMatches(q, limit: 3) }.value
            guard !Task.isCancelled, let self, self.query == q else { return }
            // Screenshots whose text matches, read on this Mac.
            let shots = AppSettings.shared.screenshotSearch ? ScreenshotText.shared.search(q, limit: 2).filter { !files.contains($0) } : []
            self.loadingFiles = false
            self.set(Self.withFiles(head, files.map { .file($0) } + shots.map { .file($0) }), card: card)
        }
    }

    /// Commands for what's typed, with the search always there too: what looks like a command may be
    /// the start of an ordinary question. Ones that found nothing come after it.
    private func offer(_ rows: [Command], for q: String) {
        set(rows.filter { !$0.isMiss }.map { .command($0) } + [.search(q)] + rows.filter(\.isMiss).map { .command($0) })
    }

    /// Words that steer Search rather than ask it something new: where to send the last request, that
    /// its result was wrong, a follow-up to its answer, or a request that names its place.
    private func guiding(_ q: String) -> [Suggestion]? {
        let assistant = AssistantStore.shared
        guard assistant.context == nil else { return nil }
        if let asked = assistant.redirectable, asked.query.lowercased() != q.lowercased() {
            let places = assistant.reroutes(from: asked.route)
            if let place = SearchReroute.parse(q), places.contains(place) { return [.send(asked.query, to: place), .search(q)] }
            if SearchReroute.isComplaint(q) { 
                // Guide goes third, where it's seen without scrolling: it can do what the others can't.
                var order = places.filter { $0 != .guide }
                if places.contains(.guide) { order.insert(.guide, at: min(2, order.count)) }
                return order.map { .send(asked.query, to: $0) } + [.search(q)]
            }
            if SearchReroute.looksLikeFollowUp(q), let answer = asked.answer, ChatStore.canContinue(answer) {
                return [.followUp(q, about: asked.query), .search(q)]
            }
        }
        if let (place, request) = SearchReroute.directed(q), assistant.reroutes(from: nil).contains(place) {
            return [.send(request, to: place), .search(q)]
        }
        return nil
    }

    /// The list with the files that matched. Up to two files always get in: the end of the list
    /// (menu items, settings, apps that matched less well) gives way for them, but never "Search
    /// for …". On a common word the rows above used to fill the list, and no file showed at all.
    static func withFiles(_ head: [Suggestion], _ files: [Suggestion], rows: Int = 6) -> [Suggestion] {
        guard !files.isEmpty else { return Array(head.prefix(rows)) }
        var kept = Array(head.prefix(max(0, rows - min(files.count, 2))))
        if let search = head.first(where: { if case .search = $0 { true } else { false } }), !kept.contains(search), !kept.isEmpty {
            kept[kept.count - 1] = search
        }
        return Array((kept + files).prefix(rows))
    }

    /// Re-runs the current query, for results that arrive later (a port lookup).
    func refresh() {
        guard !query.isEmpty else { return }
        let keep = selected
        update(query)
        selected = min(keep, max(items.count - 1, 0))
    }

    /// Stops at the first and last row, as results do (and Spotlight): wrapping round made ↓ at
    /// the bottom jump back to the top, away from where you were looking.
    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        selected = min(max(selected + delta, 0), items.count - 1)
    }

    /// After its card's Return: the timer running down, with what can be done to it.
    func holdTimer() {
        fileTask?.cancel()
        loadingFiles = false
        query = ""
        guard let card = LiveCards.running else { clear(); return }
        holding = true
        let paused = TimerStore.shared.state == .paused
        let rows = [paused ? Command(action: .resumeTimer, title: "Resume the timer", icon: "play.fill", verb: "Resume")
                        : Command(action: .pauseTimer, title: "Pause the timer", icon: "pause.fill", verb: "Pause"),
                    Command(action: .stopTimer, title: "Stop the timer", icon: "stop.fill", verb: "Stop")]
        set(rows.map { .command($0) }, card: card)
        selected = 0
    }

    /// Return on a coin or dice: once more.
    func throwAgain() {
        LiveCards.shared.throwAgain()
        refresh()
    }

    var current: Suggestion? { items.indices.contains(selected) ? items[selected] : nil }

    func clear() {
        fileTask?.cancel()
        loadingFiles = false
        query = ""
        holding = false
        LiveCards.shared.forgetWeather()
        set([])
    }

    private func set(_ new: [Suggestion], card: LiveCard? = nil) {
        let keep = current
        items = new
        if self.card != card { self.card = card }
        // Keep the highlight on the same item when the list refines; otherwise the top one.
        selected = keep.flatMap { k in new.firstIndex(of: k) } ?? 0
        AssistantStore.shared.suggesting = !new.isEmpty
        publishRows()
    }

    private func publishRows() {
        let rows = min(rows + placeholderRows, visibleRows)
        if AssistantStore.shared.suggestionCard != (card != nil) { AssistantStore.shared.suggestionCard = card != nil }
        if AssistantStore.shared.suggestionRows != rows { AssistantStore.shared.suggestionRows = rows }
    }
}

extension Command.Action {
    /// Starts, pauses or stops a countdown.
    var isTimer: Bool {
        switch self {
        case .startTimer, .startPomodoro, .pauseTimer, .resumeTimer, .stopTimer: true
        default: false
        }
    }
}
