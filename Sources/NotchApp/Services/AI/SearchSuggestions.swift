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
    /// The search bar's, and the chat field's: the same list, made the same way.
    enum Place { case bar, chat }
    static let shared = SearchSuggestions(.bar)
    static let chat = SearchSuggestions(.chat)

    /// Something looked up has arrived (the cities, the weather, a port): whoever's asking sees it.
    static func refreshAll() {
        shared.refresh()
        chat.refresh()
    }

    let place: Place
    private init(_ place: Place) { self.place = place }
    /// The reply before what's being typed in a chat.
    private var after: String?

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
    /// Rows there's room for: two under a card, one under a tall one.
    var visibleRows: Int { Self.rows(under: card) }
    static func rows(under card: LiveCard?) -> Int { card.map { $0.isTall ? 1 : 2 } ?? maxRows }
    /// Rows in the list; an answered card isn't one.
    private var rows: Int { items.count - (card?.leads == true ? 1 : 0) }
    private var query = ""
    var currentQuery: String { query }
    /// A timer was just started from its card, which stays up under the empty bar and runs down.
    private(set) var holding = false

    func update(_ raw: String, after: String? = nil) {
        self.after = after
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
        // (In a chat, sending it is how it's steered.)
        if place == .bar, let rows = guiding(q) {
            set(rows)
            return
        }
        if q.lowercased() == "float note" {
            let show = Command.Closure(id: "floatNote") { FloatingNote.shared.show(); return nil }
            set([.command(Command(action: .perform(show), title: "Float scratchpad", icon: "note.text", verb: "Open"))], sure: true)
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
            if q.hasPrefix("/") || ["?", "help", "commands"].contains(q.lowercased()) { set(commands.map { .command($0) }, sure: true) }
            else { offer(commands, for: q) }
            return
        }
        let acts = commands.contains { if case .show = $0.action { false } else if case .settings = $0.action { false } else { true } }

        // "settings": the Mac's, then NotchApp's and the pages in them.
        if let app = AppIndex.shared.systemSettings(for: q) {
            let pages = PaletteCommands.settings(q).commands.prefix(3).map { Suggestion.command($0) }
            set([.app(app), .command(CommandParser.notchSettings), .search(q)] + pages, sure: after == nil)
            return
        }

        // Settings: "turn off haptics" / "settings glances" lead; a plain "haptics" offers them after search.
        let (settingRows, explicitSettings) = PaletteCommands.settings(q)
        if explicitSettings, !settingRows.isEmpty {
            offer(settingRows, for: q)
            return
        }
        // AI Commands: "ai …" lists them; a command's name on its own offers it.
        let (aiCommands, explicitAI) = AICommandStore.shared.matches(q)
        // (In a chat the result is a reply.)
        func replaces(_ c: AICommand) -> Bool { place == .bar && c.output == .replace }
        let aiRows = aiCommands.map { c in
            Command(action: .aiCommand(c.id), title: c.name,
                    subtitle: replaces(c) ? "Replaces the selected text" : "On the selected text",
                    icon: c.icon, verb: replaces(c) ? "Replace" : "Run")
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
        if let asked = card, AssistantStore.answersAQuestion(asked, after: after) { card = nil }
        // A command says what it does better than an answer about its words.
        // (A definition is the whole point of asking for one: opening Dictionary comes under it.)
        if card?.isAnswer == true, card?.isEntry == false, acts, !head.isEmpty { card = nil }
        if card?.isEntry == true, card?.isAnswer == true, case .command(let c)? = head.first, case .openURL = c.action {
            head[0] = .command(Command(action: c.action, title: "Open in Dictionary", subtitle: "The whole entry, with examples and where it’s from", icon: c.icon, verb: c.verb))
        }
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
        // (Of more than a word, only a name typed from its start: "final c", "system s".)
        let strong = apps.first.map { found in
            explicit || (found.score >= 80 && (!q.contains(" ") || ([found.app.name] + found.app.aliases).contains { $0.lowercased().hasPrefix(q.lowercased()) }))
        } ?? false
        if strong, let top = apps.first { head.append(.app(top.app)) }
        // On the way to "settings".
        if q.count >= 4, ["settings", "preferences"].contains(where: { $0.hasPrefix(q.lowercased()) }) { head.append(.command(CommandParser.notchSettings)) }
        head.append(.search(q))
        // "24/7" is a search first, but it could have been a sum: the answer's under it, and how to ask for it.
        if answer == nil, let sum = QuickAnswers.maybeSum(q) { head.append(.answer(sum)) }
        head += commands.filter(\.isMiss).map { .command($0) }
        head += shortcutHits.filter { !leading.contains($0) }.prefix(1).map { .command(shortcuts.command($0, context: AppActions.shared.context)) }
        head += aiRows.prefix(2).map { .command($0) }
        head += settingRows.prefix(2).map { .command($0) }
        head += menuRows.map { .command($0) }
        head += apps.dropFirst(strong ? 1 : 0).filter { explicit || $0.score >= 60 }.map { .app($0.app) }
        // Typed out in full, rather than something it might mean.
        let sure: Bool = if case .command(let c)? = head.first { commands.contains(c) } else { false }
        set(Array(head.prefix(6)), card: card, sure: sure)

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
            self.set(Self.withFiles(head, files.map { .file($0) } + shots.map { .file($0) }), card: card, sure: sure)
        }
    }

    /// Commands for what's typed, with the search always there too: what looks like a command may be
    /// the start of an ordinary question. Ones that found nothing come after it.
    private func offer(_ rows: [Command], for q: String) {
        set(rows.filter { !$0.isMiss }.map { .command($0) } + [.search(q)] + rows.filter(\.isMiss).map { .command($0) }, sure: rows.contains { !$0.isMiss })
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
        update(query, after: after)
        selected = min(keep, max(items.count - 1, 0))
    }

    /// Stops at the first and last row, as results do (and Spotlight): wrapping round made ↓ at
    /// the bottom jump back to the top, away from where you were looking.
    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        // In a chat the list is above the field: ↑ goes up into it, and ↓ past its end comes back.
        if place == .chat {
            selected = selected < 0 ? (delta < 0 ? items.count - 1 : -1) : selected + delta >= items.count ? -1 : max(0, selected + delta)
            return
        }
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

    /// `sure`: the first is what was typed, so Return does it in a chat too.
    private func set(_ new: [Suggestion], card: LiveCard? = nil, sure: Bool = false) {
        if place == .chat {
            // A sentence in a conversation is something to say, unless it's exactly a command.
            let words = query.split(separator: " ").count
            let sure = sure && (after == nil || words <= 4 || !AssistantStore.instantCommands(query).isEmpty)
            items = Self.forChat(new, sure: sure, long: words > 4, underway: after != nil)
            if self.card != card { self.card = card }
            // Otherwise Return sends the message.
            selected = sure && !items.isEmpty ? 0 : -1
            return
        }
        let keep = current
        items = new
        if self.card != card { self.card = card }
        // Keep the highlight on the same item when the list refines; otherwise the top one.
        selected = keep.flatMap { k in new.firstIndex(of: k) } ?? 0
        AssistantStore.shared.suggesting = !new.isEmpty
        publishRows()
    }

    /// What sending the message does by itself isn't offered above it; the rest is, as in Search.
    /// - Parameter underway: in a conversation, where most short messages ("thanks", "the second one") are
    ///   about it: only what fits well enough to come before a search shows.
    static func forChat(_ rows: [Suggestion], sure: Bool, long: Bool, underway: Bool = false) -> [Suggestion] {
        let search = rows.firstIndex { if case .search = $0 { true } else { false } } ?? rows.count
        return rows.enumerated().filter { i, row in
            if i == 0, sure { return true }
            switch row {
            case .answer, .doInApp: return true
            // A sentence is for the model, whatever app or file has one of its words in its name.
            case .command, .app, .file: return !long && (!underway || i < search)
            // Asking, when Return would do something else.
            case .search: return sure
            case .plan, .send, .followUp: return false
            }
        }.map(\.element)
    }

    /// Something's showing.
    var isUp: Bool { card != nil || !items.isEmpty }

    // MARK: - Doing them

    /// What a picked answer puts on the clipboard: a clock that's been up a while says the time it shows now.
    func copy(_ answer: QuickAnswers.Answer) {
        if items.first == .answer(answer), let card, card.isAnswer { return card.putOnClipboard() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer.copyValue, forType: .string)
    }

    func open(_ app: AppIndex.App) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
        AppIndex.shared.noteOpened(app.url, query: AppIndex.stripLaunchPrefix(query).name)
    }

    private func publishRows() {
        guard place == .bar else { return }
        let rows = min(rows + placeholderRows, visibleRows)
        let height = card.map(LiveCardView.height(of:)) ?? 0
        if AssistantStore.shared.suggestionCard != height { AssistantStore.shared.suggestionCard = height }
        if AssistantStore.shared.suggestionRows != rows { AssistantStore.shared.suggestionRows = rows }
    }
}

extension LiveCard {
    /// A QR code goes as its picture, and a secret marked so
    /// that clipboard histories, NotchApp's included, leave it alone.
    func putOnClipboard() {
        guard let copy else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        guard case .drawn(let card) = self else { pb.setString(copy, forType: .string); return }
        if case .qr(let text)? = card.face, let image = QRPicture.image(text, side: 600), let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            pb.setData(png, forType: .png)
            return
        }
        pb.setString(copy, forType: .string)
        if card.secret == true { pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) }
    }
}

extension Command.Action {
    var isAICommand: Bool {
        switch self {
        case .aiCommand, .aiCommandWith: true
        default: false
        }
    }

    /// Starts, pauses or stops a countdown.
    var isTimer: Bool {
        switch self {
        case .startTimer, .startPomodoro, .pauseTimer, .resumeTimer, .stopTimer: true
        default: false
        }
    }
}
