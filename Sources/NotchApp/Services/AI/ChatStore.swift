import AppKit
import SwiftUI

/// A Search answer carried on as a conversation, in its own small window (`ChatWindow`): ask a
/// follow-up, add what was missing, or have the last reply done again, without starting over.
/// Follow-ups see the whole conversation; the model searches the web again when it needs facts it
/// doesn't have, and a chat that started from the screen keeps looking at that screen.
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
        /// Files sent with a message of yours (their names show under it; the contents go to the model).
        var attachments: [ChatAttachment] = []
        /// Names of files that went with it, for a conversation brought back from the history.
        var fileNames: [String] = []
        /// What of the files the model got, for later turns to remember.
        var attachedText: String?

        var files: [String] { attachments.isEmpty ? fileNames : attachments.map(\.name) }

        var isRunning: Bool { if case .running = state { true } else { false } }
    }

    @Published private(set) var messages: [Message] = []
    /// The first question, for the window's title.
    @Published private(set) var title = ""
    /// Earlier conversations, newest first (kept in Application Support, on this Mac).
    @Published private(set) var history: [Saved] = []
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
        }
        let id: UUID
        var title: String
        var updated: Date
        var lines: [Line]
        /// Where it was had: nil for the chat window, "guide" for Guide. (Optional, so files
        /// written before it read as they are, and older builds skip it.)
        var kind: String? = nil

        var isGuide: Bool { kind == Self.guide }
        static let guide = "guide"
    }

    /// Whether the saved history has been read (or found missing): until then it isn't written,
    /// so a conversation finished meanwhile can't replace the history.
    private var historyLoaded = false

    private init() {
        // Opening the history can wait on the data key (a Keychain prompt): off the main thread.
        DataVault.whenReady {
            let url = Self.historyURL
            DispatchQueue.global(qos: .userInitiated).async {
                let exists = FileManager.default.fileExists(atPath: url.path)
                let saved = DataVault.read(url).flatMap { try? JSONDecoder().decode([Saved].self, from: $0) }
                DispatchQueue.main.async {
                    let store = ChatStore.shared
                    if let saved {
                        let ids = Set(store.history.map(\.id))
                        store.history += saved.filter { !ids.contains($0.id) }
                    }
                    store.historyLoaded = !exists || saved != nil
                    if store.historyLoaded, !store.history.isEmpty { store.writeHistory() }
                }
            }
        }
    }

    /// The model this conversation uses from now on, when it's been switched from Search's.
    /// Only this chat's replies; Settings › Models isn't touched.
    @Published private(set) var pinned: ToolModel?
    /// Files waiting to go with the next message.
    @Published private(set) var attachments: [ChatAttachment] = []
    /// Something to tell you plainly: a file too big to add, pictures the model can't see.
    @Published var notice: String?

    /// The screen the conversation is about, when it started from one.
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
        task?.cancel()
        title = job.actionTitle ?? job.query
        screen = job.route == .screen ? AssistantStore.shared.lastScreen : nil
        conversationID = nil
        var reply = Message(role: .assistant, text: "")
        reply.show(job)
        // A written answer came from Search's model.
        if job.answer?.isEmpty == false { reply.by = Answerer(AppSettings.shared.route(for: .search)) }
        messages = [Message(role: .user, text: job.actionTitle ?? job.query), reply]
        resetChoices()
        keep()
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
        notice = nil
    }

    /// Switches this conversation's model (nil: back to Search's). The conversation carries on.
    func use(_ model: ToolModel?) {
        let s = AppSettings.shared
        let search = s.resolved(s.route(for: .search))
        pinned = model.map(s.resolved) == search ? nil : model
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

    // MARK: - Attachments

    /// Reads files to go with the next message; says plainly what can't be added and why.
    func attach(_ urls: [URL]) {
        let urls = urls.filter { url in !attachments.contains { $0.url == url } }
        guard !urls.isEmpty else { return }
        let room = ChatAttachments.maxFiles - attachments.count
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                urls.prefix(max(room, 0)).map { url in Result { try ChatAttachments.load(url) } }
            }.value
            var problems: [String] = []
            for result in results {
                switch result {
                case .success(let attachment):
                    attachments.append(attachment)
                    if attachment.trimmed {
                        problems.append("“\(attachment.name)” is long, so only its first \(ChatAttachments.textLimit.formatted()) characters go to the model.")
                    }
                case .failure(let error):
                    problems.append(error.localizedDescription)
                }
            }
            if urls.count > room { problems.append("A chat message takes up to \(ChatAttachments.maxFiles) files.") }
            notice = problems.isEmpty ? nil : problems.joined(separator: " ")
        }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
        notice = nil
    }

    /// Brings back an earlier conversation, to read or carry on. (The screen it may have been
    /// about isn't kept, so follow-ups go by what was said.)
    func open(_ saved: Saved) {
        stop()
        conversationID = saved.id
        title = saved.title
        screen = nil
        resetChoices()
        messages = saved.lines.map { line in
            var message = Message(role: line.user ? .user : .assistant, text: line.text,
                                  sources: line.sources.map { WebSource(title: $0.title, url: $0.url, snippet: $0.snippet) })
            message.by = line.by
            message.fileNames = line.files ?? []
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
    func record(_ id: UUID, title: String, lines: [Saved.Line], kind: String) {
        let lines = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lines.isEmpty else { return }
        history.removeAll { $0.id == id }
        history.insert(Saved(id: id, title: title, updated: Date(), lines: lines, kind: kind), at: 0)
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

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        if title.isEmpty { title = text }
        var message = Message(role: .user, text: text)
        message.attachments = attachments
        attachments = []
        notice = nil
        messages.append(message)
        reply()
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
        guard let last = messages.indices.last, messages[last].isRunning else { return }
        stopped.insert(messages[last].id)
        if messages[last].text.isEmpty { messages[last].state = .failed("Stopped") } else { messages[last].state = .done; keep() }
    }

    // MARK: - History

    nonisolated static let historyURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchApp/Chats.json")
    private static let historyLimit = 100

    /// Puts the conversation as it is now at the top of the history.
    private func keep() {
        let lines = messages.filter { !$0.isRunning && !$0.text.isEmpty }.map { m in
            Saved.Line(user: m.role == .user, text: m.text,
                       sources: m.sources.map { .init(title: $0.title, url: $0.url, snippet: $0.snippet) },
                       by: m.by, files: m.files.isEmpty ? nil : m.files)
        }
        guard lines.contains(where: { !$0.user }) else { return }
        let id = conversationID ?? UUID()
        conversationID = id
        // A Guide conversation carried on in the window stays marked as one.
        let kind = history.first { $0.id == id }?.kind
        history.removeAll { $0.id == id }
        history.insert(Saved(id: id, title: title, updated: Date(), lines: lines, kind: kind), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        writeHistory()
    }

    private static let writeQueue = DispatchQueue(label: "NotchApp.ChatStore.history", qos: .utility)

    private func writeHistory() {
        guard historyLoaded else { return }
        let snapshot = history, url = Self.historyURL
        // One at a time, in order: an older snapshot never lands after a newer one.
        Self.writeQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) { DataVault.write(data, to: url) }
        }
    }

    // MARK: - Replying

    private func reply() {
        guard let asked = messages.lastIndex(where: { $0.role == .user }) else { return }
        let question = messages[asked].text
        let files = messages[asked].attachments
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
                // "Actually, use Guide", "try Recall": the request before, sent there instead.
                if files.isEmpty, let target = SearchReroute.parse(question),
                   let original = earlier.last(where: { $0.role == .user && SearchReroute.parse($0.text) == nil })?.text {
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
                var asking = question
                var images: [Data] = []
                if !files.isEmpty {
                    guard available else { throw OllamaClient.OllamaError(message: AssistantStore.needsModel) }
                    let canSee = files.contains(where: \.isImage) ? await OllamaClient.supportsVision() : false
                    let packed = ChatAttachments.pack(files, canSee: canSee)
                    asking = ChatAttachments.message(question, packed)
                    images = packed.images
                    update(askedID) { $0.attachedText = packed.text.isEmpty ? nil : packed.text }
                    var left: [String] = []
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
                if let screen {
                    // About the screen it started from: that window, with what's been asked of it.
                    guard available else { throw OllamaClient.OllamaError(message: AssistantStore.needsModel) }
                    let (text, sources) = try await ScreenQuestion.answer(asking, context: screen, history: Self.exchanges(earlier),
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
                    case .search(let request):
                        DebugHooks.log("Chat: searching '\(request)' for: \(question)")
                        update(id) { $0.text = "" }
                        await search(request, conversation: conversation, into: id)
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
    private func search(_ request: String, conversation: String?, into id: UUID, route: AssistantStore.Route? = nil) async {
        let search = AssistantStore.shared.runForChat(request, conversation: conversation, route: route) { job in
            guard !ChatStore.shared.stopped.contains(id) else { return }
            ChatStore.shared.update(id) { $0.show(job) }
        }
        await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[i])
    }

    /// Questions and their answers, for the screen answerer's memory.
    private static func exchanges(_ messages: [Message]) -> [ScreenQuestion.Exchange] {
        stride(from: 0, to: messages.count - 1, by: 2).compactMap { i in
            guard messages[i].role == .user, messages[i + 1].role == .assistant else { return nil }
            return .init(question: messages[i].text, answer: messages[i + 1].text)
        }
    }

    /// The conversation as text for the model, with each answer's sources listed under it.
    private static func transcript(_ messages: [Message]) -> String {
        messages.map { m in
            guard m.role == .assistant else {
                // What was attached stays in the conversation, shortened, so later questions can refer to it.
                if let files = m.attachedText { return "User: \(m.text)\n(Files the user attached:\n\(files.prefix(6000)))" }
                return m.files.isEmpty ? "User: \(m.text)" : "User: \(m.text)\n(Attached: \(m.files.joined(separator: ", ")))"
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

    private enum FollowUp { case answer(String), search(String) }

    /// A follow-up: answered from the conversation, or, when it needs anything Search can reach
    /// (the web, files, calendar, notes, weather, Recall, doing something), handed back as a request
    /// that stands on its own, for Search to route.
    private static func followUp(_ question: String, conversation: String, images: [Data] = [], attached: Bool = false,
                                 partial: @escaping @Sendable (String, [WebSource]) async -> Void) async throws -> FollowUp {
        let system = """
        You're carrying on a conversation in NotchApp's search. Today is \(Date().formatted(date: .complete, time: .omitted)).
        Answer the user's latest message in the light of everything before it: they may add context, ask you to reword, \
        shorten, expand or explain, or ask something new. Do exactly what they ask.
        Search can also reach things you can't see: the web (recent events, prices, specifics you aren't sure of), \
        the user's files, calendar, notes and tasks, the weather, Recall (what was on their screen before), and actions \
        (timers, events, reminders, settings). If the message needs any of those, don't guess: reply with ONLY this line:
        SEARCH: <the request rewritten so it stands on its own, e.g. "weather in Paris tomorrow", "find the invoice PDF from March">
        \(attached ? "The user attached files to their latest message: they're in it (pictures, if any, are shown with it). Answer about them directly; never SEARCH for an attached file.\n" : "")\
        Otherwise answer in plain text: no headings, no bold. Code goes in a ``` block. Never cite [numbers], list sources \
        or repeat the background notes; just answer. Keep it short unless asked for more.
        """
        let user = (conversation.isEmpty ? "" : "Conversation so far:\n\(conversation)\n\n") + "Latest message: \(question)"
        // Held back until it's clear the reply isn't a search request.
        let text = try await OllamaClient.chatStream(system: system, user: user, images: images) { soFar in
            let head = soFar.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard head.count >= 7, !head.hasPrefix("SEARCH:") else { return }
            await partial(uncited(soFar), [])
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.uppercased().hasPrefix("SEARCH:") else { return .answer(uncited(trimmed)) }
        let request = trimmed.dropFirst("SEARCH:".count).split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return .search(request.isEmpty || ScreenQuestion.isPlaceholderQuery(request) ? question : request)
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
        default:
            return job.sources.isEmpty ? "" : "Results: " + job.sources.prefix(6).map(\.title).joined(separator: "; ")
        }
    }
}
