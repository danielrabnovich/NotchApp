import AppKit
import NotchKit
import SwiftUI

/// A Search answer carried on as a conversation, in its own small window (`ChatWindow`): ask a
/// follow-up, add what was missing, or have the last reply done again, without starting over.
/// Follow-ups see the whole conversation; the model searches the web again when it needs facts it
/// doesn't have, and a chat that started from the screen looks at that app's window again each time.
@MainActor
final class ChatStore: ObservableObject {
    static let shared = ChatStore()

    struct Message: Identifiable, Equatable {
        enum Role { case user, assistant }
        enum State: Equatable { case running(String), done, failed(String) }

        let id = UUID()
        let role: Role
        var text: String
        var sources: [WebSource] = []
        var state: State = .done
        /// A reply found the way Search finds things (files, weather, calendar, Recall, actions…),
        /// shown as Search shows it; `text` then says in words what it found.
        var job: AssistantStore.Job?
        /// The model that wrote a reply.
        var by: Answerer?
        /// How a message of yours was sent: typed, or picked from what came up over the field.
        var way: Way = .typed
        enum Way: Equatable {
            case typed
            /// "Search for …", though it could have been a command.
            case search
            /// "Do … in Safari".
            case inApp
            case command(Command)
        }
        /// Files sent with a message of yours (their names show under it; the contents go to the model).
        var attachments: [ChatAttachment] = []
        /// Files sent with it that are still to be read.
        var unread: [URL] = []
        /// Files that went with it, for a conversation brought back from the history.
        var kept: [SentFile] = []
        /// What of the files the model got, for later turns to remember.
        var attachedText: String?

        /// What went with it, to show and to keep.
        var sent: [SentFile] { attachments.isEmpty ? kept : attachments.map(SentFile.init) }
        var files: [String] { sent.map(\.name) }

        /// Why a reply ended when you stopped it before it said anything.
        static let stopped = "Stopped"

        var isRunning: Bool { if case .running = state { true } else { false } }
    }

    @Published private(set) var messages: [Message] = []
    /// The first question, for the window's title.
    @Published private(set) var title = ""
    /// Earlier conversations, newest first (kept in Application Support, on this Mac).
    @Published private(set) var history: [Saved] = []
    /// The window's away: nothing in it need tick.
    @Published var hidden = false
    /// The list of earlier chats is showing in the window, in place of the conversation.
    @Published var browsing = false
    /// The conversation showing, as it's kept in `history` (nil until it has something to keep).
    private var conversationID: UUID?

    struct Saved: Codable, Identifiable, Equatable {
        struct Line: Codable, Equatable {
            struct Source: Codable, Equatable { let title: String; let url: URL; let snippet: String }
            let user: Bool
            let text: String
            var sources: [Source] = []
            /// The model that wrote it (optional, so older files read as they are).
            var by: Answerer? = nil
            /// The names of files sent with it.
            var files: [String]? = nil
            /// The same files with what's needed to show them (chats kept before this have only the names).
            var attached: [SentFile]? = nil

            /// A reply's card, packed up: one this version can't read leaves its words, not a history that won't open.
            var card: Data? = nil

            var sent: [SentFile] { attached ?? (files ?? []).map { SentFile(name: $0) } }
            /// Its words, or for files sent with none, their names.
            var said: String { text.isEmpty ? sent.map(\.name).joined(separator: ", ") : text }
        }
        let id: UUID
        var title: String
        var updated: Date
        var lines: [Line]
        /// Where it was had: nil for the chat window, "guide" for Guide, "search" for an answer in Search
        /// not carried on yet. (Optional, so files
        /// written before it read as they are, and older builds skip it.)
        var kind: String? = nil

        var isGuide: Bool { kind == Self.guide }
        static let guide = "guide"
        static let search = "search"

        /// The title on one line: a pasted paragraph is a title too.
        var name: String {
            let name = ChatStore.titleLine(title)
            return name.isEmpty ? "Untitled" : name
        }

        /// How the first reply starts.
        var preview: String { ChatStore.oneLine(ChatStore.uncited(String((lines.first { !$0.user }?.text ?? "").prefix(600)))) }

        func matches(_ words: [Substring]) -> Bool {
            guard !words.isEmpty else { return true }
            let all = (title + "\n" + lines.map(\.text).joined(separator: "\n")).lowercased()
            return words.allSatisfy { all.contains($0) }
        }
    }

    /// Text run together on one line, for a row in a list.
    nonisolated static func oneLine(_ text: String) -> String {
        text.prefix(1000).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A title as a list shows it: a file's whole path is just its name.
    nonisolated static func titleLine(_ title: String) -> String {
        oneLine(title).replacingOccurrences(of: #"(^|\s)/(?:[^/]+/)+(?=[^/\s])"#, with: "$1", options: .regularExpression)
    }

    /// Chats under the day they were last used, newest first.
    static func days(_ chats: [Saved], now: Date = Date()) -> [(title: String, chats: [Saved])] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var out: [(title: String, chats: [Saved])] = []
        for chat in chats.sorted(by: { $0.updated > $1.updated }) {
            let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: chat.updated), to: today).day ?? 0
            let title = ago <= 0 ? "Today" : ago == 1 ? "Yesterday" : ago < 7 ? "Previous 7 Days" : ago < 30 ? "Previous 30 Days" : "Older"
            if out.last?.title == title { out[out.count - 1].chats.append(chat) } else { out.append((title, [chat])) }
        }
        return out
    }

    /// Whether the saved history has been read (or found missing): until then it isn't written,
    /// so a conversation finished meanwhile can't replace the history.
    private var historyLoaded = false

    private init() {
        // Opening the history can wait on the data key (a Keychain prompt): off the main thread.
        DataVault.whenReady {
            let url = Self.historyURL
            DispatchQueue.global(qos: .userInitiated).async {
                let saved = SavedData.list(Saved.self, at: url, sealed: true, name: "Chats")
                DispatchQueue.main.async {
                    let store = ChatStore.shared
                    let ids = Set(store.history.map(\.id))
                    store.history += saved.items.filter { !ids.contains($0.id) }
                    store.historyLoaded = saved.canSave
                    if store.historyLoaded, !store.history.isEmpty { store.writeHistory() }
                }
            }
        }
    }

    /// The model this conversation uses from now on, when it's been switched from Search's.
    /// Only this chat's replies; Settings › Models isn't touched.
    @Published private(set) var pinned: ToolModel?
    /// Files waiting to go with the next message.
    @Published private(set) var attachments: [ChatAttachment] = [] { didSet { checkSight() } }
    /// Pictures are waiting to go, and the model they'd go to can't see: said before they're sent.
    @Published private(set) var blind = false
    private var sightCheck: Task<Void, Never>?
    /// The message of yours being written again: sending replaces it and what came after.
    @Published private(set) var editing: UUID?
    /// Something to tell you plainly: a file too big to add, pictures the model can't see.
    @Published var notice: String?

    /// Files being read for the next message.
    @Published private(set) var reading: [URL] = []

    /// The screen the conversation is about, as it was when it started from one.
    private var screen: ScreenContext?
    private var task: Task<Void, Never>?
    /// Replies stopped mid-search: a search's late updates mustn't set them running again.
    private var stopped: Set<UUID> = []

    var isRunning: Bool { messages.last?.isRunning ?? false }

    /// A finished Search result that a conversation can carry on from (anything but a meeting's notes).
    static func canContinue(_ job: AssistantStore.Job) -> Bool {
        job.state == .done && job.meeting == nil && !ChatStore.Message.words(for: job).isEmpty
    }

    /// Starts a conversation from a Search answer (its question, answer and sources).
    func start(from job: AssistantStore.Job) {
        // Carried on before: it goes on from there, rather than starting over and losing the rest.
        if conversationID == job.id, !messages.isEmpty { browsing = false; return }
        let seen = job.route == .screen ? AssistantStore.shared.lastScreen : nil
        if let saved = history.first(where: { $0.id == job.id }), saved.lines.count > 2 {
            open(saved)
            screen = seen
            return
        }
        task?.cancel()
        title = job.actionTitle ?? job.query
        screen = seen
        // The one its answer was kept under.
        conversationID = job.id
        messages = Self.exchange(job)
        resetChoices()
        keep()
    }

    /// A Search question and its answer, as a conversation has them.
    private static func exchange(_ job: AssistantStore.Job) -> [Message] {
        var reply = Message(role: .assistant, text: "")
        reply.show(job)
        // A written answer came from Search's model.
        if job.answer?.isEmpty == false { reply.by = Answerer(AppSettings.shared.route(for: .search)) }
        return [Message(role: .user, text: job.actionTitle ?? job.query), reply]
    }

    /// Whether an answer in Search goes in the chat list by itself: a typed question answered in words.
    /// Files, timers and the like are results, not conversations; Guide keeps its own.
    static func keeps(_ job: AssistantStore.Job) -> Bool {
        canContinue(job) && job.typed != nil && job.answer?.isEmpty == false && job.ranTitle == nil && job.route != nil
            && !job.fromPhone
    }

    /// Puts an answer from Search in the chat list, to come back to. Asked again before it was
    /// carried on, the new answer takes the old one's place.
    func keepAnswer(_ job: AssistantStore.Job) {
        guard Self.keeps(job), !history.contains(where: { $0.id == job.id }) else { return }
        let title = job.actionTitle ?? job.query
        history.removeAll { $0.kind == Saved.search && $0.title.lowercased() == title.lowercased() }
        record(job.id, title: title, lines: Self.lines(Self.exchange(job)), kind: Saved.search)
    }

    /// Starts a conversation from a question already answered elsewhere (Ask about this).
    func start(question: String, title: String, answer: String) {
        task?.cancel()
        self.title = title
        screen = nil
        conversationID = nil
        var reply = Message(role: .assistant, text: answer)
        reply.by = Answerer(AppSettings.shared.route(for: .text))
        messages = [Message(role: .user, text: question), reply]
        resetChoices()
        keep()
    }

    /// An empty conversation, to ask anything.
    func newChat() {
        stop()
        messages = []
        title = ""
        screen = nil
        conversationID = nil
        resetChoices()
    }

    /// A new conversation starts on Search's model, with nothing attached.
    private func resetChoices() {
        pinned = nil
        attachments = []
        reading = []
        editing = nil
        notice = nil
        browsing = false
    }

    /// Switches this conversation's model (nil: back to Search's). The conversation carries on.
    func use(_ model: ToolModel?) {
        let s = AppSettings.shared
        let search = s.resolved(s.route(for: .search))
        pinned = model.map(s.resolved) == search ? nil : model
        checkSight()
        guard let model else { return }
        // Unsloth's server only runs while something uses it: start it for this chat.
        if model.provider == .custom, s.cloudBaseURL(for: .custom) == UnslothServer.baseURL {
            let server = UnslothServer.shared
            switch server.state {
            case .running, .starting: break
            default: server.start()
            }
        }
    }

    /// The model the next reply uses.
    var nextModel: ToolModel { pinned ?? AppSettings.shared.route(for: .search) }

    /// Whether the next reply's model can see the pictures waiting to go.
    private func checkSight() {
        sightCheck?.cancel()
        guard attachments.contains(where: \.isImage) else { return blind = false }
        let pinned = pinned
        let cloud = screen == nil || AppSettings.shared.cloudScreenQuestions
        sightCheck = Task {
            let sees = await AITool.$pinned.withValue(pinned) {
                await AITool.$current.withValue(.search) {
                    // With no model at all, sending says so; "can't see" would mislead.
                    let ready = pinned == nil ? AssistantStore.shared.aiAvailable(for: .search) : await OllamaClient.status() == .ready
                    return ready ? await OllamaClient.supportsVision(allowCloud: cloud) : true
                }
            }
            if !Task.isCancelled { blind = !sees }
        }
    }

    // MARK: - Attachments

    /// Reads files to go with the next message; says plainly what can't be added and why.
    func attach(_ urls: [URL]) {
        let urls = urls.filter { url in !reading.contains(url) && !attachments.contains { $0.url == url } }
        guard !urls.isEmpty else { return }
        let room = max(ChatAttachments.maxFiles - attachments.count - reading.count, 0)
        let taken = Array(urls.prefix(room))
        reading += taken
        Task {
            var (loaded, problems) = await Self.read(taken)
            // Sent (or a new chat begun) before they were read: that message reads them itself.
            loaded.removeAll { !reading.contains($0.url) }
            guard taken.isEmpty || taken.contains(where: reading.contains) else { return }
            reading.removeAll(where: taken.contains)
            attachments += loaded
            if urls.count > room { problems.append("A chat message takes up to \(ChatAttachments.maxFiles) files.") }
            notice = problems.isEmpty ? nil : problems.joined(separator: " ")
        }
    }

    /// Reads files off the main thread, with what to say about any that can't go, or not whole.
    private static func read(_ urls: [URL]) async -> (loaded: [ChatAttachment], problems: [String]) {
        let results = await Task.detached(priority: .userInitiated) {
            urls.map { url in Result { try ChatAttachments.load(url) } }
        }.value
        var loaded: [ChatAttachment] = [], problems: [String] = []
        for result in results {
            switch result {
            case .success(let attachment):
                loaded.append(attachment)
                if attachment.trimmed {
                    problems.append("“\(attachment.name)” is long, so only its first \(ChatAttachments.textLimit.formatted()) characters go to the model.")
                }
            case .failure(let error):
                problems.append(error.localizedDescription)
            }
        }
        return (loaded, problems)
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
        notice = nil
    }

    /// Starts writing a message of yours again, its files back in the field (its words are the view's).
    func edit(_ message: Message) {
        guard !isRunning, message.role == .user, messages.contains(where: { $0.id == message.id }) else { return }
        editing = message.id
        notice = nil
        reading = message.unread
        attachments = message.attachments
        let kept = message.attachments.isEmpty ? message.kept : []
        guard !kept.isEmpty else { return }
        Task {
            let files = await Self.restored(kept)
            if editing == message.id { attachments = files + attachments }
        }
    }

    func cancelEdit() {
        guard editing != nil else { return }
        editing = nil
        attachments = []
        reading = []
    }

    /// Kept files read again, those that still can be.
    private static func restored(_ files: [SentFile]) async -> [ChatAttachment] {
        await Task.detached(priority: .userInitiated) { files.compactMap(ChatPictures.attachment) }.value
    }

    /// Brings back an earlier conversation, to read or carry on. (The screen it may have been
    /// about isn't kept, so follow-ups go by what was said.)
    func open(_ saved: Saved) {
        // Already the one in the window: back to it as it is.
        if saved.id == conversationID, !messages.isEmpty { browsing = false; return }
        stop()
        conversationID = saved.id
        title = saved.title
        screen = nil
        resetChoices()
        messages = saved.lines.map { line in
            var message = Message(role: line.user ? .user : .assistant, text: line.text,
                                  sources: line.sources.map { WebSource(title: $0.title, url: $0.url, snippet: $0.snippet) })
            message.by = line.by
            message.kept = line.sent
            if let card = line.card.flatMap({ try? JSONDecoder().decode(DrawnCard.self, from: $0) }) {
                message.job = AssistantStore.Job(card, for: line.text)
            }
            return message
        }
    }

    /// Actions offered in a reply were run (their titles) or cancelled (nil): it says so instead
    /// of offering them again.
    func markRan(_ id: UUID, _ titles: String?) {
        update(id) { message in
            if let titles {
                message.job?.ranTitle = titles
                if let job = message.job { message.text = Message.words(for: job) }
            } else {
                message.job = nil
                message.text = "Cancelled."
            }
        }
        keep()
    }

    /// Keeps a conversation had somewhere else (Guide) in the history, at the top, as it is now:
    /// called again with the same id as it goes on. The chat window's own conversation is untouched.
    func record(_ id: UUID, title: String, lines: [Saved.Line], kind: String, updated: Date = Date()) {
        let lines = lines.filter { !$0.said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lines.isEmpty else { return }
        history.removeAll { $0.id == id }
        history.insert(Saved(id: id, title: title, updated: updated, lines: lines, kind: kind), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        writeHistory()
    }

    func delete(_ saved: Saved) {
        history.removeAll { $0.id == saved.id }
        if conversationID == saved.id { conversationID = nil }
        writeHistory()
    }

    func clearHistory() {
        history = []
        conversationID = nil
        writeHistory()
    }

    func send(_ text: String, _ way: Message.Way = .typed) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty || !reading.isEmpty, !isRunning else { return }
        let (words, typed) = Self.lift(text) ?? (text, [])
        // Written again: what it replaces goes, and everything after it.
        if let editing, let i = messages.firstIndex(where: { $0.id == editing }) {
            messages.removeSubrange(i...)
            if i == 0 { title = "" }
        }
        editing = nil
        if title.isEmpty { title = words.isEmpty ? (attachments.map(\.name) + (reading + typed).map(\.lastPathComponent)).joined(separator: ", ") : words }
        var message = Message(role: .user, text: words)
        message.way = way
        message.attachments = attachments
        let new = typed.filter { url in !reading.contains(url) && !attachments.contains { $0.url == url } }
        message.unread = Array((reading + new).prefix(max(ChatAttachments.maxFiles - attachments.count, 0)))
        attachments = []
        reading = []
        notice = nil
        messages.append(message)
        reply()
    }

    /// Files whose path is in what's typed, and the words without them; nil when there are none, or
    /// for a command, which keeps its path ("open /Users/…").
    static func lift(_ text: String) -> (words: String, files: [URL])? {
        guard text.contains("/"), !isCommand(text) else { return nil }
        let found = ChatAttachments.paths(in: text)
        guard !found.files.isEmpty else { return nil }
        return (found.text == text ? "" : found.text, found.files)
    }

    /// The last reply again, written afresh.
    func retry() {
        guard !isRunning, messages.last?.role == .assistant, messages.count >= 2 else { return }
        messages.removeLast()
        reply()
    }

    func stop() {
        task?.cancel()
        task = nil
        guard let last = messages.indices.last, messages[last].isRunning else {
            if unkept { keep() }
            return
        }
        unkept = false
        stopped.insert(messages[last].id)
        if messages[last].text.isEmpty { messages[last].state = .failed(Message.stopped) } else { messages[last].state = .done; keep() }
    }

    // MARK: - History

    nonisolated static let historyURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchApp/Chats.json")
    private static let historyLimit = 300

    private static func lines(_ messages: [Message]) -> [Saved.Line] {
        messages.filter { !$0.isRunning && (!$0.text.isEmpty || !$0.sent.isEmpty) }.map { m in
            Saved.Line(user: m.role == .user, text: m.text,
                       sources: m.sources.map { .init(title: $0.title, url: $0.url, snippet: $0.snippet) },
                       by: m.by, files: m.files.isEmpty ? nil : m.files, attached: m.sent.isEmpty ? nil : m.sent,
                       card: m.job?.card.flatMap { $0.secret == true ? nil : $0 }.flatMap { try? JSONEncoder().encode($0) })
        }
    }

    /// Puts the conversation as it is now at the top of the history.
    private func keep() {
        unkept = false
        let lines = Self.lines(messages)
        guard lines.contains(where: { !$0.user }) else { return }
        // Before the history that names them, on the same queue, so a clean-up never finds them unnamed.
        let pictures = messages.flatMap(\.attachments).compactMap { a in if case .image(let data) = a.content { (a.id, data) } else { nil } }
        if !pictures.isEmpty { Self.writeQueue.async { pictures.forEach { ChatPictures.save($0.1, as: $0.0) } } }
        let id = conversationID ?? UUID()
        conversationID = id
        // A Guide conversation carried on in the window stays marked as one.
        let kind = history.first { $0.id == id }?.isGuide == true ? Saved.guide : nil
        history.removeAll { $0.id == id }
        history.insert(Saved(id: id, title: title, updated: Date(), lines: lines, kind: kind), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        writeHistory()
    }

    /// A reply that's finished a moment before it's kept: a new chat started in between keeps it first.
    private(set) var unkept = false

    private static let writeQueue = DispatchQueue(label: "NotchApp.ChatStore.history", qos: .utility)

    private func writeHistory() {
        guard historyLoaded else { return }
        let snapshot = history, url = Self.historyURL
        // One at a time, in order: an older snapshot never lands after a newer one.
        Self.writeQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot), DataVault.write(data, to: url) else { return }
            // Chats set aside still name theirs.
            guard !SavedData.hasSetAside(url) else { return }
            ChatPictures.prune(keeping: Set(snapshot.flatMap(\.lines).flatMap(\.sent).compactMap(\.picture)))
        }
    }

    // MARK: - Replying

    private func reply() {
        guard let asked = messages.lastIndex(where: { $0.role == .user }) else { return }
        let question = messages[asked].text, way = messages[asked].way
        let sent = messages[asked].attachments, unread = messages[asked].unread
        // Asked again in a chat brought back: its files as they were kept.
        let kept = sent.isEmpty ? messages[asked].kept : []
        // Everything before the latest question, oldest first.
        let earlier = Array(messages.dropLast())
        messages.append(Message(role: .assistant, text: "", state: .running("Thinking")))
        let id = messages[messages.count - 1].id
        let askedID = messages[asked].id
        let screen = screen
        let pinned = pinned
        let usage = ModelUsage()
        task = Task {
            await AITool.$pinned.withValue(pinned) {
            await AITool.$usage.withValue(usage) {
            await AITool.$current.withValue(.search) {
            let progress: @Sendable (String) async -> Void = { stage in
                await MainActor.run { ChatStore.shared.update(id) { if $0.isRunning { $0.state = .running(stage) } } }
            }
            let partial: @Sendable (String, [WebSource]) async -> Void = { text, sources in
                await MainActor.run { ChatStore.shared.update(id) { $0.text = text; if !sources.isEmpty { $0.sources = sources } } }
            }
            do {
                var files = kept.isEmpty ? sent : await Self.restored(kept)
                var left: [String] = []
                if !unread.isEmpty {
                    let (loaded, problems) = await Self.read(unread)
                    try Task.checkCancellation()
                    files += loaded
                    left = problems
                    let all = files
                    update(askedID) { $0.attachments = all; $0.unread = [] }
                    if !left.isEmpty { notice = left.joined(separator: " ") }
                }
                if question.isEmpty, files.isEmpty {
                    throw OllamaClient.OllamaError(message: left.isEmpty ? "There was nothing to read in that." : left.joined(separator: " "))
                }
                // Picked from what came up while it was typed, or something Search does on the spot wherever
                // the conversation is: a sum, a timer, an app to open.
                let after = earlier.last?.text
                if files.isEmpty, way != .typed || Self.isDoneAtOnce(question, after: after) {
                    unkept = true
                    await search(question, conversation: earlier.isEmpty ? nil : Self.transcript(earlier), after: after, into: id, way: way)
                    guard !Task.isCancelled else { return }
                    keep()
                    return
                }
                // "Actually, use Guide", "try Recall": the request before, sent there instead.
                if files.isEmpty, let target = SearchReroute.parse(question),
                   let original = earlier.last(where: { $0.role == .user && !$0.text.isEmpty && SearchReroute.parse($0.text) == nil })?.text {
                    DebugHooks.log("Chat: reroute “\(original.prefix(100))” → \(target.title)")
                    switch target {
                    case .guide:
                        GuideStore.shared.ask(typed: original)
                        update(id) { $0.text = "Guide is on it, under the notch: “\(original)”"; $0.state = .done }
                    case .route(let route):
                        if RoutingMemory.learnable.contains(route) {
                            RoutingMemory.shared.record(original, from: messages.last(where: { $0.role == .assistant && $0.job != nil })?.job?.route, to: route)
                        }
                        await search(original, conversation: nil, into: id, route: route)
                    }
                    keep()
                    return
                }
                // A model picked for this chat is checked now; Search's own is known already.
                let available = pinned == nil ? AssistantStore.shared.aiAvailable(for: .search) : await OllamaClient.status() == .ready
                // The files go along with the question, the pictures only to a model that can see.
                var asking = question.isEmpty ? "(Sent with no words. Say briefly what this is, and answer whatever it plainly asks.)" : question
                var images: [Data] = []
                // A screen's chat goes to a cloud model only if Settings allows it, its pictures too.
                let cloud = screen == nil || AppSettings.shared.cloudScreenQuestions
                if !files.isEmpty {
                    guard available else { throw OllamaClient.OllamaError(message: AssistantStore.needsModel) }
                    let canSee = files.contains(where: \.isImage) ? await OllamaClient.supportsVision(allowCloud: cloud) : false
                    let packed = ChatAttachments.pack(files, canSee: canSee)
                    asking = ChatAttachments.message(question, packed)
                    images = packed.images
                    update(askedID) { $0.attachedText = packed.text.isEmpty ? nil : packed.text }
                    if !packed.skippedImages.isEmpty {
                        let names = packed.skippedImages.map { "“\($0)”" }.joined(separator: ", ")
                        left.append(canSee ? "Only \(ChatAttachments.maxImages) pictures go with a message: \(names) stayed behind."
                                           : "This model can't see pictures, so \(names) wasn't sent. Pick one that can (Claude, or a vision model) to ask about it.")
                    }
                    if !packed.droppedText.isEmpty {
                        left.append("No room left for " + packed.droppedText.map { "“\($0)”" }.joined(separator: ", ") + " with the other files.")
                    }
                    if !left.isEmpty { notice = left.joined(separator: " ") }
                }
                // "And the box below it?": the pictures sent last are still what it's about.
                if images.isEmpty, !files.contains(where: \.isImage), available {
                    let last = await Self.picturesBefore(earlier)
                    if !last.isEmpty, await OllamaClient.supportsVision(allowCloud: cloud) {
                        images = ChatAttachments.pack(last, canSee: true).images
                        asking += "\n\n(Shown again with this message, from earlier in the conversation: \(last.prefix(images.count).map(\.name).joined(separator: ", ")).)"
                    }
                }
                if let screen {
                    // About the screen it started from: that app's window as it is now, with what's been
                    // asked of it, and what it showed at first if that has changed.
                    guard available else { throw OllamaClient.OllamaError(message: AssistantStore.needsModel) }
                    let now = await screen.now()
                    try Task.checkCancellation()
                    DebugHooks.log("Chat: screen \(now == nil ? "as it was" : "looked at again"), \(images.count) attached pictures")
                    let (text, sources) = try await ScreenQuestion.answer(asking, context: now ?? screen, before: now == nil ? nil : screen,
                                                                          live: now != nil, attached: images, history: Self.exchanges(earlier),
                                                                          progress: progress, partial: partial)
                    try Task.checkCancellation()
                    update(id) { $0.text = text; $0.sources = sources; $0.state = .done }
                } else if files.isEmpty, earlier.isEmpty || !available || Self.isCommand(question) {
                    // The first question is a search, as in the Search tab; so is a command ("timer 25 min"),
                    // which a model answering in words would only claim to have done.
                    await search(question, conversation: nil, into: id)
                } else {
                    let conversation = Self.transcript(earlier)
                    switch try await Self.followUp(asking, conversation: conversation, images: images, attached: !files.isEmpty, partial: partial) {
                    case .answer(let text):
                        try Task.checkCancellation()
                        update(id) { $0.text = text; $0.state = .done }
                    case .search(let request, let place):
                        DebugHooks.log("Chat: searching \(place?.rawValue ?? "anywhere") '\(request)' for: \(question)")
                        update(id) { $0.text = "" }
                        await search(request, conversation: conversation, into: id, route: place)
                    }
                }
                guard !Task.isCancelled else { return }
                if let model = usage.answered {
                    let by = Answerer(model)
                    update(id) { if !$0.text.isEmpty { $0.by = by } }
                }
                keep()
            } catch is CancellationError {
            } catch {
                // A stopped stream ends in URLError.cancelled, not CancellationError: Stop already said what happened.
                guard !Task.isCancelled else { return }
                update(id) { $0.state = .failed(error.localizedDescription) }
            }
            }
            }
            }
        }
    }

    /// Runs a request the way the Search tab would, its progress and result going into one reply.
    private func search(_ request: String, conversation: String?, after: String? = nil, into id: UUID, route: AssistantStore.Route? = nil,
                        way: Message.Way = .typed) async {
        let sink: (AssistantStore.Job) -> Void = { job in
            guard !ChatStore.shared.stopped.contains(id) else { return }
            ChatStore.shared.update(id) { $0.show(job) }
        }
        let assistant = AssistantStore.shared
        let search = switch way {
        case .typed: assistant.runForChat(request, conversation: conversation, after: after, route: route, sink: sink)
        case .search: assistant.runForChat(request, conversation: conversation, after: after, asSearch: true, sink: sink)
        case .inApp: assistant.runForChat(request, conversation: conversation, after: after, route: .app, sink: sink)
        case .command(let command): assistant.runForChat(command, typed: request, sink: sink)
        }
        await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[i])
    }

    /// The pictures of the latest message that had any.
    static func lastPictures(_ messages: [Message]) -> [ChatAttachment] {
        messages.last { $0.attachments.contains(where: \.isImage) }?.attachments.filter(\.isImage) ?? []
    }

    /// Those, read from what was kept when the chat was brought back from the history.
    private static func picturesBefore(_ messages: [Message]) async -> [ChatAttachment] {
        guard let latest = messages.last(where: { $0.sent.contains { $0.picture != nil } }) else { return [] }
        return latest.attachments.isEmpty ? await restored(latest.kept.filter { $0.picture != nil }) : lastPictures([latest])
    }

    /// Questions and their answers, for the screen answerer's memory.
    private static func exchanges(_ messages: [Message]) -> [ScreenQuestion.Exchange] {
        stride(from: 0, to: messages.count - 1, by: 2).compactMap { i in
            guard messages[i].role == .user, messages[i + 1].role == .assistant else { return nil }
            let files = messages[i].attachedText.map { "\n(Files the user attached:\n\($0.prefix(3000)))" }
                ?? (messages[i].files.isEmpty ? "" : " (Attached: \(messages[i].files.joined(separator: ", ")))")
            return .init(question: messages[i].text + files, answer: messages[i + 1].text)
        }
    }

    /// A token pasted earlier, without the signature that makes it work: what it says is enough to talk about.
    static func unsigned(_ text: String) -> String {
        text.replacingOccurrences(of: #"(eyJ[\w-]+\.[\w-]+)\.[\w-]+"#, with: "$1.(signature left out)", options: .regularExpression)
    }

    /// The conversation as text for the model, with each answer's sources listed under it.
    private static func transcript(_ messages: [Message]) -> String {
        messages.map { m in
            guard m.role == .assistant else {
                let said = unsigned(m.text)
                // What was attached stays in the conversation, shortened, so later questions can refer to it.
                if let files = m.attachedText { return "User: \(said)\n(Files the user attached:\n\(files.prefix(6000)))" }
                return m.files.isEmpty ? "User: \(said)" : "User: \(said)\n(Attached: \(m.files.joined(separator: ", ")))"
            }
            var out = "Assistant: \(Self.uncited(String(m.text.prefix(2000))))"
            if !m.sources.isEmpty {
                // Background for follow-ups, set apart so it isn't copied into the next reply as a list.
                let notes = m.sources.prefix(6).map { "\($0.host): \($0.snippet.prefix(300))" }.joined(separator: " | ")
                out += "\n(Background the assistant read for that answer, not shown to the user: \(notes))"
            }
            return out
        }.joined(separator: "\n\n")
    }

    /// Whether Search would do this without looking anything up, or asking a model, at this point in a conversation.
    static func isDoneAtOnce(_ text: String, after: String?) -> Bool {
        switch AssistantStore.shared.door(text, from: .chat(after: after)) {
        case .open, .parts, .card, .answer: true
        case .command: after == nil || isCommand(text)
        // "Search the web for that": what "that" is, the conversation knows.
        case .elsewhere(let place, _): after == nil || place == .guide
        case .search: false
        }
    }

    /// A follow-up that's a command Search runs as it stands. Translating and reworking text are
    /// left to the conversation: in a chat they mean what was just said, not the clipboard.
    private static func isCommand(_ text: String) -> Bool {
        AssistantStore.instantCommands(text).contains { command in
            switch command.action {
            case .translate, .askLanguage, .transformClipboard: false
            default: true
            }
        }
    }

    /// Without sources of its own, a reply's [1] markers would point at nothing.
    nonisolated static func uncited(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s?(\[\d+\])+"#, with: "", options: .regularExpression)
    }

    enum FollowUp { case answer(String), search(String, AssistantStore.Route?) }

    /// A reply that hands the question to Search: "SEARCH web: standard deduction 2026". The model has
    /// read the conversation, so the place it names is where it goes; the request alone, sorted again by
    /// its words, once sent a question about a card's "due date" to the calendar.
    struct SearchLine: Equatable {
        var place: AssistantStore.Route?
        var request: String

        static let places: [AssistantStore.Route] = [.web, .files, .calendar, .notes, .weather, .recall, .actions]

        private static let pattern = try! NSRegularExpression(
            pattern: #"^[\s*`]*SEARCH(?:\s*[\[(<]?\s*("# + places.map(\.rawValue).joined(separator: "|") + #")\s*[\])>]?)?\s*:[*`]*[ \t]*([^\n]*)"#,
            options: .caseInsensitive)

        init?(_ text: String) {
            guard let match = Self.pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let words = Range(match.range(at: 2), in: text) else { return nil }
            request = text[words].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "`*")))
            place = Range(match.range(at: 1), in: text).flatMap { AssistantStore.Route(rawValue: text[$0].lowercased()) }
            // What to do is planned from the words, and answered if it turns out there's nothing to do.
            if place == .actions { place = nil }
        }

        init(place: AssistantStore.Route?, request: String) { self.place = place; self.request = request }

        /// Whether what's arrived so far may still turn out to be one, so it isn't shown yet.
        static func mayBe(_ soFar: String) -> Bool {
            let head = soFar.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "*`"))).uppercased()
            if "SEARCH".hasPrefix(head) || SearchLine(soFar) != nil { return true }
            guard head.hasPrefix("SEARCH"), head.count < 20, !head.contains(":") else { return false }
            // "Search" and the start of a place; "Search for it in…" is an answer.
            let rest = head.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " [](<>)"))
            return places.contains { $0.rawValue.uppercased().hasPrefix(rest) }
        }
    }

    /// A follow-up: answered from the conversation, or, when it needs anything Search can reach
    /// (the web, files, calendar, notes, weather, Recall, doing something), handed back as a request
    /// that stands on its own, for Search to route.
    static func followUp(_ question: String, conversation: String, images: [Data] = [], attached: Bool = false,
                                 partial: @escaping @Sendable (String, [WebSource]) async -> Void) async throws -> FollowUp {
        let system = """
        You're carrying on a conversation in NotchApp's search. Today is \(Date().formatted(date: .complete, time: .omitted)).
        Answer the user's latest message in the light of everything before it: they may add context, ask you to reword, \
        shorten, expand or explain, or ask something new. Do exactly what they ask.
        Search can also reach things you can't see: the web (recent events, prices, specifics you aren't sure of), \
        the user's files, calendar, notes and tasks, the weather, Recall (what was on their screen before), and actions \
        (timers, events, reminders, settings). If the message needs any of those, don't guess: reply with ONLY this line:
        SEARCH <place>: <the request rewritten so it stands on its own>
        <place> is one of: web, files, calendar, notes, weather, recall, actions. For example "SEARCH weather: Paris tomorrow" or \
        "SEARCH files: the invoice PDF from March". calendar and notes hold only the user's own events and what they wrote down: \
        a question about rules, forms, money, dates or deadlines in general is web.
        If an earlier reply looked in the wrong place, or the user says it made no sense, go back to what they asked and answer that.
        \(attached ? "The user attached files to their latest message: they're in it (pictures, if any, are shown with it). Answer about them directly; never SEARCH for an attached file.\n" : "")\
        Otherwise answer in plain text: no headings, no bold. Code goes in a ``` block. Never cite [numbers], list sources \
        or repeat the background notes; just answer. Keep it short unless asked for more.
        """
        let user = (conversation.isEmpty ? "" : "Conversation so far:\n\(conversation)\n\n") + "Latest message: \(question)"
        // Held back until it's clear the reply isn't a search request.
        let text = try await OllamaClient.chatStream(system: system, user: user, images: images) { soFar in
            guard !SearchLine.mayBe(soFar) else { return }
            await partial(uncited(soFar), [])
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line = SearchLine(trimmed) else { return .answer(uncited(trimmed)) }
        return .search(line.request.isEmpty || ScreenQuestion.isPlaceholderQuery(line.request) ? question : line.request, line.place)
    }
}

extension ChatStore.Message {
    /// Takes a Search job's progress and result.
    mutating func show(_ job: AssistantStore.Job) {
        self.job = job
        sources = job.sources
        text = Self.words(for: job)
        switch job.state {
        case .running(let stage): state = .running(stage)
        case .done: state = .done
        case .failed(let error): state = .failed(error)
        }
    }

    /// What a job found, in words: the answer when it wrote one, else a line saying what's shown
    /// (for the history, and for the model to know what was found when asked a follow-up).
    static func words(for job: AssistantStore.Job) -> String {
        if let ran = job.ranTitle { return "Done: \(ran)" }
        if let card = job.card, card.secret == true {
            if case .secret? = card.face { return "Made a password. It isn’t kept with the chat." }
            return "\(card.title) · \(card.detail)\(card.copy.map { "\n\($0)" } ?? "")"
        }
        if let card = job.card, case .code? = card.face, let all = card.copy { return "\(card.title) · \(card.detail)\n\(all.prefix(6000))" }
        if let card = job.card, case .entry? = card.face, let meaning = card.copy { return meaning }
        if let card = job.card { return card.detail.isEmpty ? card.title : "\(card.title) · \(card.detail)" }
        if let answer = job.answer, !answer.isEmpty { return answer }
        guard job.state == .done else { return "" }
        switch job.route {
        case .files?:
            return job.files.isEmpty ? "No files matched." : "Found these files: " + job.files.prefix(8).map(\.url.lastPathComponent).joined(separator: ", ")
        case .weather?:
            guard let w = job.weather else { return "" }
            let day = w.days.indices.contains(w.focusDay) ? w.days[w.focusDay] : nil
            return "Weather in \(w.place): now \(Int(w.currentTemp.rounded()))°\(w.unit), feels like \(Int(w.feelsLike.rounded()))°"
                + (day.map { ". \($0.date.formatted(.dateTime.weekday(.wide).month().day())): high \(Int($0.high.rounded()))°, low \(Int($0.low.rounded()))°, \($0.rainChance)% chance of rain" } ?? "")
        case .calendar?:
            guard let c = job.calendar else { return "" }
            return ([c.headline, c.detail].compactMap { $0 } + c.events.prefix(8).map { "• \($0.start.formatted(date: .abbreviated, time: .omitted)) \($0.timeText): \($0.title)" }).joined(separator: "\n")
        case .notes?:
            guard let n = job.notes else { return "" }
            return ([n.headline, n.detail].compactMap { $0 } + n.lines.prefix(8).map { "• \($0.text)" }).joined(separator: "\n")
        case .recall?:
            guard let r = job.recall else { return "" }
            if let sentence = r.sentence, !sentence.isEmpty { return sentence }
            return r.hits.isEmpty ? "Nothing in Recall matched." : "Found in Recall: " + r.hits.prefix(5).map { [$0.appName, $0.title].compactMap { $0 }.joined(separator: " – ") }.joined(separator: "; ")
        case .actions?:
            return "Proposed: " + (job.plan?.commands.map(\.title).joined(separator: ", ") ?? "")
        case .app?:
            return "In \(job.appName ?? "the app"): " + job.appPicks.map(\.title).joined(separator: ", ")
        case .parts?:
            return "Shopping for your parts list, in a browser window."
        case .web?, .screen?, .help?, .write?, .github?, .deploys?, .linear?, nil:
            return job.sources.isEmpty ? "" : "Results: " + job.sources.prefix(6).map(\.title).joined(separator: "; ")
        }
    }
}

extension AssistantStore.Job {
    /// A card's reply, brought back from the history.
    init(_ card: DrawnCard, for query: String) {
        self.init(query: query)
        self.card = card
        state = .done
    }
}
