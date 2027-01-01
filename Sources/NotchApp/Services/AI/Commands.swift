import AppKit
import SwiftUI

/// Something the search bar can do directly: add tasks, jot a note, start a timer, flip a control.
struct Command: Identifiable, Equatable {
    enum Action: Equatable {
        /// Task titles, each possibly with a due phrase ("call mom tomorrow 3pm").
        case addTasks([String])
        case completeTask(UUID)
        case appendNote(String)
        case startTimer(minutes: Int, seconds: Int = 0)
        case startPomodoro
        case startStopwatch
        case pauseTimer, resumeTimer, stopTimer
        case keepAwake(minutes: Int?)
        case stopKeepAwake
        case toggleDarkMode, toggleWiFi, toggleMic, lockScreen, screenshot, pickColor
        case setVolume(Float), setBrightness(Float)
        /// A normal quit, so apps still ask to save unsaved work.
        case quitApp(pid_t)
        case show(NotchTab, pane: String? = nil)
        case settings
        /// Fills the bar with a command's prefix (from the "/" list).
        case template(String)
        case createEvent(EventDraft)
        /// `on`: when the event starts now, which tells one day of a repeating event from the others.
        case moveEvent(id: String, on: Date, title: String, start: Date, end: Date?)
        case deleteEvent(id: String, on: Date, title: String)
        case media(MediaAction)
        case openApp(URL)
        /// A System Settings pane or other URL.
        case openURL(URL)
        case speedTest
        case copyText
        case flushDNS
        case toggleHiddenFiles, toggleDesktopIcons, toggleNightShift
        case stopPort(port: Int, pid: pid_t, name: String)
        case uninstall(URL)
        case copyClip(UUID)
        case emptyTrash
        case downloadMedia(URL, VideoDownloader.Format, height: Int?)
        case transformClipboard(TextTransform)
        /// A Settings page, or one of its switches set on or off.
        case settingsPane(SettingsPane)
        case toggleSetting(SettingSwitch, Bool)
        /// Translate text (nil: the clipboard) into a language, with the AI model.
        case translate(String?, to: String)
        /// A language request the model answers whole: transliterating, "how do you say … in …".
        case askLanguage(String, title: String)
        case power(PaletteCommands.Power)
        /// Run a saved AI Command on the selection.
        case aiCommand(UUID)
        /// Click an item in the menus of the app in front.
        case menuItem(MenuSearch.Ref)
        /// Snap the window in front.
        case window(WindowManager.Action)
        /// An app action done in code (copy the page's link, put the document on the Shelf).
        case perform(Closure)
        /// A question about the window in front, answered from a look at it.
        case askScreen(String)
        /// Tasks or events planned from the window in front ("add the dates in this email…").
        case planFromScreen(String)
        /// Open Ramble, the box to talk everything out into.
        case ramble
        /// An AI Command with the user's own instructions added ("in Spanish", "keep it under 50 words").
        case aiCommandWith(UUID, extra: String)
        /// Live captions of what the Mac is playing, on or off.
        case toggleCaptions
        /// A question about the call going on, answered from its transcript.
        case askCall(String)
        /// A kept call's notes (written now if they haven't been).
        case meetingNotes(UUID)
        /// Look for something seen on screen before, in Recall.
        case recall(String)
    }

    /// Code to run for an action, compared by its id.
    final class Closure: Equatable {
        let id: String
        /// Does it, and says what happened, or nil when what it did speaks for itself.
        let run: @MainActor () -> String?
        init(id: String, run: @escaping @MainActor () -> String?) { self.id = id; self.run = run }
        static func == (a: Closure, b: Closure) -> Bool { a.id == b.id }
    }

    enum MediaAction: String, Equatable { case toggle, play, pause, next, previous }

    /// Safe, easily undone actions run straight away; changing or removing existing things
    /// (moving or deleting an event, quitting an app) is shown for a quick review first.
    var runsWithoutReview: Bool {
        switch action {
        case .moveEvent, .deleteEvent, .quitApp, .stopPort, .emptyTrash: false
        // Captures can't be brought back.
        case .perform(let c) where c.id.hasPrefix("recallForget"): false
        default: true
        }
    }

    let id = UUID()
    let action: Action
    let title: String
    var subtitle: String?
    let icon: String
    /// The verb beside ↩ on the highlighted row.
    var verb = "Run"
    /// What stays the same about it from one read of the app to the next (for an app action starred
    /// as a Glance); the title when nil.
    var key: String? = nil
    /// It found nothing to act on ("No running app matches …"): never the first thing offered, and
    /// never what a message is taken for. "quit smoking tips" is a search.
    var isMiss = false
    var missed: Command { var c = self; c.isMiss = true; return c }
    var stableKey: String { key ?? title.lowercased() }

    /// The AI does the work, so the user can add their own instructions to it.
    var takesInstructions: Bool {
        switch action {
        case .askScreen, .planFromScreen, .aiCommand, .aiCommandWith: true
        default: false
        }
    }

    /// The same action with the user's instructions added ("focus on deadlines").
    func withInstructions(_ extra: String) -> Command {
        let extra = extra.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !extra.isEmpty else { return self }
        var new: Action = action
        switch action {
        // The user's words lead: where they differ from the action's own, theirs win.
        case .askScreen(let q): new = .askScreen("\(extra)\n(The task: \(q) Follow the instruction above wherever it differs.)")
        case .planFromScreen(let q): new = .planFromScreen("\(q) The user adds, and this comes first: \(extra)")
        case .aiCommand(let id): new = .aiCommandWith(id, extra: extra)
        default: break
        }
        var command = Command(action: new, title: title, subtitle: "\(title) · “\(extra)”", icon: icon, verb: verb)
        command.key = key
        return command
    }

    static func == (a: Command, b: Command) -> Bool { a.action == b.action && a.title == b.title && a.subtitle == b.subtitle }
}

/// Recognises commands in what's typed. Deliberate prefixes only ("task …", "note …", "timer 10m"),
/// so ordinary searches never turn into actions by surprise.
@MainActor
enum CommandParser {
    static func parse(_ raw: String) -> [Command] {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = q.lowercased()
        guard !q.isEmpty else { return [] }
        if lower == "/" || lower == "?" || lower == "help" || lower == "commands" { return templates }
        if lower.hasPrefix("/") {
            let rest = String(lower.dropFirst())
            let parsed = parse(String(q.dropFirst()))
            if !parsed.isEmpty { return parsed }
            return templates.filter { $0.title.lowercased().contains(rest) || ($0.subtitle ?? "").lowercased().contains(rest) }
        }

        if ["dev tools", "developer tools", "devtools", "dev utils", "developer utilities", "toolbox"].contains(lower) { return toolbox }

        // "emoji": the picker, which is ":" and a name.
        if ["emoji", "emojis", "emoji picker", "emoticons", "symbols", "special characters"].contains(lower) { return [emojiTemplate] }

        if let c = tasks(q, lower) ?? note(q, lower) ?? complete(q, lower) ?? quit(lower) ?? event(q, lower) { return c }
        if let c = port(lower) ?? uninstall(q, lower) ?? clip(q, lower) ?? media(q, lower) { return c }
        if let c = vpn(lower) { return c }
        if let c = PaletteCommands.translate(q, lower) ?? PaletteCommands.define(lower) ?? PaletteCommands.web(q, lower)
            ?? PaletteCommands.power(lower) ?? PaletteCommands.window(lower) { return [c] }
        if let c = utility(lower) ?? transform(lower) { return [c] }
        if let c = captions(lower) ?? recording(lower) ?? callQuestion(q, lower) { return [c] }
        if let c = meetings(q, lower) { return c }
        if let c = recall(q, lower) { return c }
        if ["ramble", "brain dump", "braindump", "brain-dump", "dump"].contains(lower) {
            return [Command(action: .ramble, title: "Ramble", subtitle: "Talk or type it all out, get tasks back", icon: "waveform", verb: "Open")]
        }
        if let c = media(lower) { return [c] }
        if let c = timer(lower) ?? awake(lower) ?? control(lower) { return [c] }
        if let c = navigation(lower) { return [c] }
        return []
    }

    // MARK: - Tasks and notes

    private static let taskPrefixes = ["add task ", "new task ", "task ", "todo ", "to-do ", "to do ", "remind me to ", "remind me "]
    private static let listPrefixes = ["tasks:", "todos:", "todo:", "to-do:", "task:", "list:", "checklist:"]

    private static func tasks(_ q: String, _ lower: String) -> [Command]? {
        // "tasks: milk, eggs; call mom" → one task per item.
        if let prefix = listPrefixes.first(where: lower.hasPrefix) {
            let items = q.dropFirst(prefix.count)
                .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !items.isEmpty else { return [template(for: "tasks: ")] }
            return [addTasks(items)]
        }
        guard let prefix = taskPrefixes.first(where: lower.hasPrefix), !namesSomething(lower) else { return nil }
        // "remind me tomorrow in reminders to call mom": where it goes isn't part of the task.
        let title = q.dropFirst(prefix.count)
            .replacingOccurrences(of: #"\b(in|on|to) (the |my )?(reminders( app)?|to-?do list|tasks?( list)?)\b( to\b)?"#, with: " ",
                                  options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        // "task milk, eggs, bread" reads as a list too.
        let items = title.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return [addTasks(items.count > 1 ? items : [title])]
    }

    static func addTasks(_ items: [String]) -> Command {
        if items.count == 1 {
            let (title, due) = DueDateParser.extract(from: items[0])
            return Command(action: .addTasks(items), title: "Add task “\(title)”",
                           subtitle: due.map { "Due " + dueText($0) } ?? "To today's tasks", icon: "checklist", verb: "Add")
        }
        return Command(action: .addTasks(items), title: "Add \(items.count) tasks",
                       subtitle: items.map { DueDateParser.extract(from: $0).title }.joined(separator: " · "), icon: "checklist", verb: "Add")
    }

    static func dueText(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return "today \(time)" }
        if cal.isDateInTomorrow(date) { return "tomorrow \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " " + time
    }

    private static let notePrefixes = ["note to self:", "note to self ", "note ", "note:", "jot ", "jot:", "jot down ", "write down ", "remember "]

    private static func note(_ q: String, _ lower: String) -> [Command]? {
        guard let prefix = notePrefixes.sorted(by: { $0.count > $1.count }).first(where: lower.hasPrefix), !namesSomething(lower) else { return nil }
        let text = q.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return [Command(action: .appendNote(text), title: "Jot down “\(text)”", subtitle: "Adds a line to Notes", icon: "note.text", verb: "Jot")]
    }

    /// "note taking apps", "task force 141", "todo list apps", "remember the titans", or anything asked
    /// with a "?": the first word is part of what it's about, not an order to write something down.
    static func namesSomething(_ lower: String) -> Bool {
        if lower.hasSuffix("?") { return true }
        if lower.range(of: #"^(note[\s-]?(taking|takers?|pads?|books?|cards?|apps?|\d+)\b|task (force|managers?|bar|master|runners?|schedulers?|apps?)\b|to-?\s?do (lists?|apps?|in|near|around)\b)"#,
                       options: .regularExpression) != nil { return true }
        guard lower.hasPrefix("remember ") else { return false }
        // Something to remember: "remember to …", "remember that …", or a fact ("remember the gate code is 5521").
        return lower.range(of: #"^remember (to|that|this|:)\b|\b(is|are|was|=)\b|:"#, options: .regularExpression) == nil
            || lower.hasPrefix("remember when ")
    }

    /// "done call mom" ticks off matching open tasks.
    private static func complete(_ q: String, _ lower: String) -> [Command]? {
        guard let prefix = ["done ", "complete ", "finish ", "check off ", "tick off "].first(where: lower.hasPrefix) else { return nil }
        let needle = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return nil }
        let matches = TaskStore.shared.open.filter { $0.title.lowercased().contains(needle) }.prefix(3)
        guard !matches.isEmpty else {
            return [Command(action: .show(.tasks, pane: TasksPane.tasks.rawValue), title: "No open task matches “\(needle)”",
                            subtitle: "Show Tasks", icon: "checklist", verb: "Show").missed]
        }
        return matches.map { Command(action: .completeTask($0.id), title: "Complete “\($0.title)”",
                                     subtitle: $0.due.map { "Due " + dueText($0) }, icon: "checkmark.circle", verb: "Done") }
    }

    /// "quit spot" → Quit Spotify, matching running apps by name.
    private static func quit(_ lower: String) -> [Command]? {
        guard let prefix = ["quit ", "close app ", "kill "].first(where: lower.hasPrefix) else { return nil }
        let needle = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            // Menu bar apps (Tinycast, Rectangle…) too, but not the helpers living inside other apps.
            .filter { $0.activationPolicy != .prohibited && $0.processIdentifier != me && !$0.isTerminated
                && $0.bundleURL?.pathExtension == "app" && $0.bundleURL?.path.contains(".app/") == false }
            .compactMap { app in app.localizedName.map { (app, $0) } }
            .filter { $0.1.lowercased().contains(needle) }
            // Names that start with what was typed first, then shorter names.
            .sorted { ($0.1.lowercased().hasPrefix(needle) ? 0 : 1, $0.1.count) < ($1.1.lowercased().hasPrefix(needle) ? 0 : 1, $1.1.count) }
            .prefix(3)
        guard !apps.isEmpty else {
            return [Command(action: .template("quit "), title: "No running app matches “\(needle)”", icon: "xmark.app", verb: "Edit").missed]
        }
        return apps.map { app, name in
            Command(action: .quitApp(app.processIdentifier), title: "Quit \(name)",
                    subtitle: app.isActive ? "Frontmost app" : "Running", icon: "xmark.app", verb: "Quit")
        }
    }

    // MARK: - Utilities

    /// "port 3000", "what's on port 8080", "ports".
    private static func port(_ lower: String) -> [Command]? {
        if ["ports", "open ports", "listening ports", "port list", "show ports"].contains(lower) {
            return [Command(action: .show(.controls, pane: "ports"), title: "Show listening ports", icon: "point.3.connected.trianglepath.dotted", verb: "Show")]
        }
        guard let prefix = ["port ", "what's on port ", "whats on port ", "what is on port ", "kill port ", "free port ", "lsof "]
            .first(where: lower.hasPrefix) else { return nil }
        guard let port = Int(lower.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: " :"))),
              (1...65535).contains(port) else { return nil }
        // lsof takes a moment, so the matching listeners are filled in by PortLookup as you type.
        let found = PortLookup.shared.listeners(for: port)
        guard let found else {
            return [Command(action: .template(prefix + "\(port)"), title: "Checking port \(port)…", icon: "point.3.connected.trianglepath.dotted", verb: "Wait")]
        }
        guard !found.isEmpty else {
            return [Command(action: .template(prefix), title: "Nothing is listening on port \(port)", subtitle: "It's free to use",
                            icon: "checkmark.circle", verb: "Edit")]
        }
        return found.map { l in
            l.isSystem
                ? Command(action: .template(prefix + String(port)), title: "\(l.displayName) is using port \(port)",
                          subtitle: "Part of macOS · PID " + String(l.pid), icon: "apple.logo", verb: "OK")
                : Command(action: .stopPort(port: port, pid: l.pid, name: l.displayName), title: "Stop \(l.displayName) on port \(port)",
                    subtitle: "PID " + String(l.pid) + " · \(l.isLocalOnly ? "this Mac only" : "all interfaces")", icon: "network.slash", verb: "Stop")
        }
    }

    /// A pasted link (or "download …", "audio …") → save it with yt-dlp.
    private static func media(_ q: String, _ lower: String) -> [Command]? {
        guard VideoDownloader.isAvailable else { return nil }
        let prefixes: [(String, VideoDownloader.Format?)] = [("download ", nil), ("yt ", nil), ("ytdl ", nil), ("yt-dlp ", nil),
                                                            ("video ", .video), ("audio ", .audio), ("mp3 ", .audio), ("m4a ", .audio)]
        let match = prefixes.first { lower.hasPrefix($0.0) }
        let rest = match.map { String(q.dropFirst($0.0.count)) } ?? q
        guard let url = VideoDownloader.webURL(rest) else { return nil }
        let host = url.host()?.replacingOccurrences(of: "www.", with: "") ?? "the web"
        let downloader = VideoDownloader.shared
        let info = downloader.cachedInfo(for: url)
        if info == nil, !downloader.isProbing(url) {
            // Ask yt-dlp what's on offer; the list fills in with each resolution when it answers.
            Task { if await downloader.probe(url) != nil { SearchSuggestions.refreshAll() } }
        }
        let preferred = AppSettings.shared.videoQuality
        let audio = Command(action: .downloadMedia(url, .audio, height: nil), title: "Download audio only",
                            subtitle: "M4A from \(host)" + (info?.audioSize.map { " · ~" + formatBytes($0) } ?? ""),
                            icon: "music.note", verb: "Download")
        if match?.1 == .audio { return [audio] }
        var videos: [Command]
        if let qualities = info?.qualities, !qualities.isEmpty {
            // The default quality first (or the best below it), then the others, highest first.
            let first = qualities.first { preferred == 0 || $0.height <= preferred } ?? qualities[0]
            let ordered = [first] + qualities.filter { $0 != first }
            videos = ordered.prefix(4).map { q in
                Command(action: .downloadMedia(url, .video, height: q.height), title: "Download video · \(q.label)",
                        subtitle: q.detail + " · from \(host)", icon: "arrow.down.circle", verb: "Download")
            }
        } else {
            videos = [Command(action: .downloadMedia(url, .video, height: preferred > 0 ? preferred : nil), title: "Download video",
                              subtitle: (downloader.isProbing(url) || info == nil ? "Checking qualities… · " : "") + "from \(host)",
                              icon: "arrow.down.circle", verb: "Download")]
        }
        return match?.1 == .video ? videos : videos + [audio]
    }

    /// "uninstall slack".
    private static func uninstall(_ q: String, _ lower: String) -> [Command]? {
        guard let prefix = ["uninstall ", "remove app ", "delete app "].first(where: lower.hasPrefix) else { return nil }
        let needle = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty, AppSettings.shared.toolsEnabled else { return nil }
        let hits = AppIndex.shared.search(needle, limit: 3).filter { $0.score >= 60 && !$0.app.url.path.hasPrefix("/System/") }
        guard !hits.isEmpty else {
            return [Command(action: .template(prefix), title: "No app matches “\(needle)”", icon: "xmark.app", verb: "Edit").missed]
        }
        return hits.map { hit in
            Command(action: .uninstall(hit.app.url), title: "Uninstall \(hit.app.name)…", subtitle: "Shows what will go to the Trash first",
                    icon: "xmark.app", verb: "Review")
        }
    }

    /// "clip invoice", "paste address": matching clipboard history.
    private static func clip(_ q: String, _ lower: String) -> [Command]? {
        guard AppSettings.shared.clipboardHistory,
              let prefix = ["clip ", "clipboard ", "paste ", "copied "].first(where: lower.hasPrefix) ?? (["clip", "clipboard"].contains(lower) ? lower : nil)
        else { return nil }
        let needle = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        let hits = ClipboardHistory.shared.search(needle, limit: 6)
        guard !hits.isEmpty else {
            return [Command(action: .show(.shelf, pane: ShelfPane.clipboard.rawValue), title: "Nothing copied matches “\(needle)”",
                            subtitle: "Show clipboard history", icon: "doc.on.clipboard", verb: "Show").missed]
        }
        return hits.map { clip in
            Command(action: .copyClip(clip.id), title: String(clip.title.replacingOccurrences(of: "\n", with: " ").prefix(80)),
                    subtitle: "Copied " + clip.date.formatted(.relative(presentation: .named)), icon: clip.icon, verb: "Copy")
        }
    }

    /// "format json", "base64 decode", "uppercase": applied to the clipboard, with a preview.
    private static func transform(_ lower: String) -> Command? {
        guard let t = TextTransform.allCases.first(where: { $0.phrases.contains(lower) }) else { return nil }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            return Command(action: .transformClipboard(t), title: t.title, subtitle: "Copy some text first", icon: "wand.and.rays", verb: "Run")
        }
        // Short: the row drops a detail that doesn't fit whole.
        let preview = t.apply(text).map { out -> String in
            let flat = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "→ " + (flat.count > 34 ? String(flat.prefix(33)) + "…" : flat)
        }
            ?? "Clipboard isn't valid for that"
        return Command(action: .transformClipboard(t), title: "\(t.title) on clipboard", subtitle: preview, icon: "wand.and.rays", verb: "Apply")
    }

    // MARK: - Captions and calls

    private static func captions(_ lower: String) -> Command? {
        guard LiveCaptions.isSupported,
              ["captions", "live captions", "caption", "subtitles", "closed captions", "cc", "transcribe", "stop captions",
               "captions off", "captions on", "turn on captions", "turn off captions"].contains(lower) else { return nil }
        let on = LiveCaptions.shared.showing
        return Command(action: .toggleCaptions, title: on ? "Stop live captions" : "Live captions",
                       subtitle: on ? "Turn off the captions under the notch" : "What's playing, as text under the notch · on this Mac",
                       icon: "captions.bubble.fill", verb: on ? "Stop" : "Start")
    }

    /// "record meeting": the call that's on, both sides, or a meeting in the room on the microphone;
    /// "stop recording" while one is kept.
    private static func recording(_ lower: String) -> Command? {
        guard LiveCaptions.isSupported else { return nil }
        let start = ["record", "record meeting", "record this meeting", "record call", "record this call", "record the call",
                     "start recording", "transcribe meeting", "transcribe this meeting", "transcribe call", "transcribe this call",
                     "meeting recorder", "record in person", "voice memo meeting"]
        let stop = ["stop recording", "end recording", "stop recording meeting", "stop recording call", "stop meeting recording",
                    "stop transcribing", "end meeting"]
        if LiveCaptions.shared.recording {
            guard stop.contains(lower) || start.contains(lower) else { return nil }
            return Command(action: .perform(.init(id: "stopRecording") {
                MeetingAssistant.shared.stopRecording()
                return nil
            }), title: "Stop recording", subtitle: "Keep it and write the notes · on this Mac", icon: "stop.circle.fill", verb: "Stop")
        }
        guard start.contains(lower) else { return nil }
        let call = MeetingMonitor.shared.call
        return Command(action: .perform(.init(id: "record") {
            MeetingAssistant.shared.record()
            return nil
        }), title: call.map { "Record \($0.title)" } ?? "Record a meeting",
                       subtitle: call == nil ? "In the room, on the microphone · transcribed on this Mac" : "Both sides · transcribed and kept on this Mac",
                       icon: "record.circle", verb: "Record")
    }

    /// During a transcribed call: "catch me up", "what did they say about pricing", "what did sam say".
    private static func callQuestion(_ q: String, _ lower: String) -> Command? {
        guard MeetingAssistant.shared.inCall else { return nil }
        let asks = ["catch me up", "catch up", "what did i miss", "what did they say", "what did he say", "what did she say",
                    "what was said", "what are they talking about", "what's being discussed", "did they mention", "did anyone mention",
                    "what was the question", "what did they ask", "summarize the call", "summary so far"]
        guard asks.contains(where: lower.hasPrefix) || (lower.hasPrefix("what did ") && lower.contains(" say")) else { return nil }
        return Command(action: .askCall(q), title: lower.hasPrefix("catch") ? "Catch me up on the call" : q,
                       subtitle: "From the call's transcript so far · on this Mac", icon: "waveform", verb: "Ask")
    }

    /// "meetings", "meeting pricing": kept calls, newest first, to read their notes.
    private static func meetings(_ q: String, _ lower: String) -> [Command]? {
        guard let prefix = ["meetings", "meeting", "calls", "call notes", "transcripts", "transcript"]
            .first(where: { lower == $0 || lower.hasPrefix($0 + " ") }) else { return nil }
        let found = MeetingAssistant.shared.search(String(q.dropFirst(prefix.count)), limit: 6)
        guard !found.isEmpty else {
            return MeetingAssistant.shared.meetings.isEmpty
                ? [Command(action: .settingsPane(.home), title: "No recorded calls yet",
                           subtitle: "Turn on Record calls in Settings → Home, or type “record meeting”", icon: "waveform", verb: "Open")]
                    .map { lower == prefix ? $0 : $0.missed }
                : [Command(action: .template(prefix + " "), title: "No call matches", icon: "waveform", verb: "Edit").missed]
        }
        return found.map { m in
            Command(action: .meetingNotes(m.id), title: m.title, subtitle: "\(m.when) · \(m.minutes) min\(m.notes == nil ? "" : " · notes")",
                    icon: "waveform.and.magnifyingglass", verb: "Notes")
        }
    }

    // MARK: - Recall

    /// "recall …" searches it; "pause recall", "resume recall" and "forget the last hour" look after it.
    private static func recall(_ q: String, _ lower: String) -> [Command]? {
        let recall = Recall.shared
        guard AppSettings.shared.recall else {
            guard lower == "recall" || (lower.hasPrefix("recall ") && !lower.hasPrefix("recall of ")) else { return nil }
            return [Command(action: .settingsPane(.recall), title: "Turn on Recall", subtitle: "Settings → Recall · find things you've seen on screen",
                            icon: "clock.arrow.circlepath", verb: "Open")]
        }
        let pause = Command(action: .perform(.init(id: "recallPause") { Recall.shared.pause(); return "Recall paused" }),
                            title: "Pause Recall", subtitle: "Stops saving what's on screen until you resume it",
                            icon: "pause.circle", verb: "Pause")
        let resume = Command(action: .perform(.init(id: "recallResume") { Recall.shared.resume(); return "Recall is on again" }),
                             title: "Resume Recall", subtitle: "Saves what's on screen again", icon: "play.circle", verb: "Resume")
        let forget = Command(action: .perform(.init(id: "recallForgetHour") { Recall.shared.forget(last: 3600); return "Forgot the last hour" }),
                             title: "Forget the last hour", subtitle: "Deletes what Recall saved in the past 60 minutes",
                             icon: "clock.badge.xmark", verb: "Forget")
        let toggle = recall.paused ? resume : pause
        switch lower {
        case "pause recall", "recall pause", "stop recall", "recall stop", "recall off": return [pause]
        case "resume recall", "recall resume", "unpause recall", "start recall", "recall on": return [resume]
        case "forget the last hour", "forget last hour", "forget the past hour", "forget past hour", "forget the hour",
             "recall forget", "recall forget the last hour":
            return [forget]
        case "forget everything recall saw", "erase recall", "clear recall", "delete recall", "recall forget everything":
            return [Command(action: .perform(.init(id: "recallForgetAll") { Recall.shared.forgetAll(); return "Recall forgot everything" }),
                            title: "Forget everything Recall saved", subtitle: "Deletes every capture. Can't be undone",
                            icon: "trash", verb: "Erase")]
        case "recall": return [toggle, forget]
        default: break
        }
        guard lower.hasPrefix("recall "), !lower.hasPrefix("recall of ") else { return nil }
        let rest = String(q.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return [toggle, forget] }
        return [Command(action: .recall(q), title: "Recall “\(rest)”", subtitle: recall.paused ? "What you've seen · paused" : "What you've seen on screen",
                        icon: "clock.arrow.circlepath", verb: "Search")]
    }

    private static func utility(_ lower: String) -> Command? {
        let tweaks = SystemTweaks.shared
        switch lower {
        case "speedtest", "speed test", "speed", "internet speed", "test speed", "test internet", "network speed":
            return Command(action: .speedTest, title: "Run a speed test", subtitle: "Download, upload and responsiveness · about 20 seconds",
                           icon: "speedometer", verb: "Run")
        case "ocr", "copy text", "grab text", "text from screen", "copy text from screen", "scan text":
            return Command(action: .copyText, title: "Copy text from the screen", subtitle: "Drag over the text you want",
                           icon: "text.viewfinder", verb: "Start")
        case "qr", "qr code", "scan qr", "scan qr code", "read qr", "qrcode", "scan code", "barcode":
            return Command(action: .perform(.init(id: "scanQR") {
                // The notch closes first, so it isn't in the way of the code.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { QRScanner.scan() } }
                return nil
            }), title: "Scan QR code on screen", subtitle: "Every display, then open or copy what it says", icon: "qrcode.viewfinder", verb: "Scan")
        case "flush dns", "flushdns", "clear dns", "dns flush", "reset dns":
            return Command(action: .flushDNS, title: "Flush the DNS cache", subtitle: "Asks for your password", icon: "arrow.clockwise.circle", verb: "Flush")
        case "hidden files", "show hidden files", "hide hidden files", "dotfiles":
            return Command(action: .toggleHiddenFiles, title: tweaks.hiddenFilesShown ? "Hide hidden files" : "Show hidden files",
                           subtitle: "Restarts Finder", icon: "eye", verb: "Toggle")
        case "desktop icons", "hide desktop", "hide desktop icons", "show desktop icons", "clean desktop":
            return Command(action: .toggleDesktopIcons, title: tweaks.desktopIconsHidden ? "Show desktop icons" : "Hide desktop icons",
                           subtitle: "Restarts Finder", icon: "menubar.dock.rectangle", verb: "Toggle")
        case "night shift", "nightshift", "toggle night shift":
            return Command(action: .toggleNightShift, title: tweaks.nightShiftOn ? "Turn Night Shift off" : "Turn Night Shift on",
                           icon: "moon.circle.fill", verb: "Toggle")
        case "empty trash", "empty the trash":
            return Command(action: .emptyTrash, title: "Empty the Trash", subtitle: "Can't be undone", icon: "trash.fill", verb: "Empty")
        case "clean", "cleaner", "clean up", "cleanup", "free space", "free up space", "disk space", "storage":
            guard AppSettings.shared.toolsEnabled else { return nil }
            let free = Cleaner.shared.disk.map { "\(formatBytes($0.available)) free" } ?? "Caches, logs, old downloads…"
            return Command(action: .show(.tools, pane: ToolsPane.cleaner.rawValue), title: "Free up space", subtitle: free,
                           icon: "sparkles", verb: "Show")
        default: return nil
        }
    }

    // MARK: - VPN

    private static let vpnSettingsURL = URL(string: "x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension")!

    /// "vpn" → the VPN pane, its System Settings and the VPN apps; "vpn settings" → Settings and the apps.
    private static func vpn(_ lower: String) -> [Command]? {
        let word = lower.hasPrefix("show ") ? String(lower.dropFirst(5)) : lower.hasPrefix("go to ") ? String(lower.dropFirst(6)) : lower
        let config = ["vpn settings", "vpn config", "vpn configuration", "vpn configs", "vpn preferences", "vpn prefs",
                      "configure vpn", "vpn setup", "set up vpn", "vpn profiles", "my vpn config", "my vpn settings"]
        guard word == "vpn" || word == "vpns" || config.contains(word) else { return nil }
        let settings = Command(action: .openURL(vpnSettingsURL), title: "Open VPN settings",
                               subtitle: "System Settings · profiles, on demand, add a configuration", icon: "gearshape.fill", verb: "Open")
        var found: [Command] = []
        // Asking for the config means Settings, not the pane (it'd also keep the highlight off Settings).
        if AppSettings.shared.toolsEnabled, !config.contains(word) {
            let up = VPNMonitor.shared.connections.filter(\.isUp).map(\.name)
            found.append(Command(action: .show(.tools, pane: ToolsPane.vpn.rawValue), title: "Show VPN",
                                 subtitle: up.isEmpty ? "Not connected" : "Connected · " + up.joined(separator: ", "),
                                 icon: "lock.shield.fill", verb: "Show"))
        }
        found.append(settings)
        // The VPN apps themselves, for their own server and account settings.
        let apps = VPNMonitor.shared.connections.compactMap(\.appURL)
        var seen = Set<URL>()
        for app in apps where seen.insert(app).inserted {
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            found.append(Command(action: .openApp(app), title: "Open \(name)", subtitle: "Servers, account and app settings",
                                 icon: "arrow.up.forward.app", verb: "Open"))
        }
        return found
    }

    // MARK: - Calendar and media

    private static let eventPrefixes = ["add event ", "new event ", "create event ", "event ", "add to calendar ", "calendar add "]

    /// "event lunch with sam friday 1pm" → a calendar event, without needing the model.
    private static func event(_ q: String, _ lower: String) -> [Command]? {
        guard let prefix = eventPrefixes.first(where: lower.hasPrefix) else { return nil }
        let rest = String(q.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }
        guard let draft = DueDateParser.event(from: rest) else {
            return [Command(action: .template(prefix), title: "Add a day and time", subtitle: "“event lunch with Sam friday 1pm”",
                            icon: "calendar.badge.plus", verb: "Edit").missed]
        }
        return [createEvent(draft)]
    }

    static func createEvent(_ draft: EventDraft) -> Command {
        Command(action: .createEvent(draft), title: "Add “\(draft.title)” to your calendar",
                subtitle: eventText(draft.start, draft.end, allDay: draft.allDay) + (draft.calendarName.map { " · \($0)" } ?? ""),
                icon: "calendar.badge.plus", verb: "Add")
    }

    /// "Fri, Oct 9 · 1:00 – 2:00 PM", "Today · 3:00 – 3:30 PM", "Sat, Oct 10 · All day".
    static func eventText(_ start: Date, _ end: Date, allDay: Bool) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(start) ? "Today" : cal.isDateInTomorrow(start) ? "Tomorrow"
            : start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if allDay { return "\(day) · All day" }
        let t = Date.FormatStyle(date: .omitted, time: .shortened)
        return "\(day) · \(start.formatted(t)) – \(end.formatted(t))"
    }

    private static func media(_ lower: String) -> Command? {
        switch lower {
        case "play", "play music", "resume music": return Command(action: .media(.play), title: "Play", icon: "play.fill", verb: "Play")
        case "pause", "pause music", "stop music": return Command(action: .media(.pause), title: "Pause music", icon: "pause.fill", verb: "Pause")
        case "next", "next song", "skip", "skip song", "next track": return Command(action: .media(.next), title: "Next song", icon: "forward.fill", verb: "Skip")
        case "previous", "previous song", "last song", "previous track", "back": return Command(action: .media(.previous), title: "Previous song", icon: "backward.fill", verb: "Back")
        default: return nil
        }
    }

    // MARK: - Timer, keep awake, controls

    private static func timer(_ lower: String) -> Command? {
        switch lower {
        case "pomodoro", "focus", "start focus", "focus session", "start pomodoro":
            let m = TimerStore.shared.focusMinutes
            return Command(action: .startPomodoro, title: "Start a Pomodoro", subtitle: "\(m) min focus", icon: "brain.head.profile", verb: "Start")
        case "stopwatch", "start stopwatch":
            return Command(action: .startStopwatch, title: "Start the stopwatch", icon: "stopwatch", verb: "Start")
        case "pause", "pause timer":
            return Command(action: .pauseTimer, title: "Pause the timer", icon: "pause.fill", verb: "Pause")
        case "resume", "resume timer":
            return Command(action: .resumeTimer, title: "Resume the timer", icon: "play.fill", verb: "Resume")
        case "stop timer", "cancel timer", "reset timer":
            return Command(action: .stopTimer, title: "Stop the timer", icon: "stop.fill", verb: "Stop")
        default: break
        }
        for prefix in ["timer ", "set timer ", "set a timer for ", "timer for ", "focus for ", "start timer "] where lower.hasPrefix(prefix) {
            return startTimer(String(lower.dropFirst(prefix.count)))
        }
        // "10 minute timer", "set a 90 second timer".
        if lower.hasSuffix(" timer") {
            var length = String(lower.dropLast(6))
            for start in ["set a ", "set ", "start a ", "start ", "a "] where length.hasPrefix(start) { length.removeFirst(start.count); break }
            if length.first?.isNumber == true { return startTimer(length.replacingOccurrences(of: "-", with: " ")) }
        }
        return nil
    }

    private static func startTimer(_ length: String) -> Command? {
        guard let seconds = seconds(in: length), seconds > 0, seconds <= 600 * 60 else { return nil }
        let (m, s) = (seconds / 60, seconds % 60)
        return Command(action: .startTimer(minutes: m, seconds: s), title: "Start a \(durationText(m, seconds: s)) timer", icon: "timer", verb: "Start")
    }

    private static func awake(_ lower: String) -> Command? {
        if ["stop keep awake", "keep awake off", "let sleep", "allow sleep", "stop caffeinate"].contains(lower) {
            return Command(action: .stopKeepAwake, title: "Let your Mac sleep again", icon: "moon.zzz", verb: "Stop")
        }
        for prefix in ["keep awake", "caffeinate", "stay awake", "awake"] where lower.hasPrefix(prefix) {
            let rest = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            let m = rest.isEmpty ? nil : minutes(in: rest.replacingOccurrences(of: "for ", with: ""))
            if !rest.isEmpty && m == nil { return nil }
            return Command(action: .keepAwake(minutes: m), title: "Keep your Mac awake",
                           subtitle: m.map { "For \(durationText($0))" } ?? "Until you turn it off", icon: "cup.and.saucer.fill", verb: "Start")
        }
        return nil
    }

    private static func control(_ lower: String) -> Command? {
        let controls = ControlsService.shared
        switch lower {
        case "dark mode", "light mode", "toggle dark mode", "appearance":
            return Command(action: .toggleDarkMode, title: controls.darkMode ? "Switch to light mode" : "Switch to dark mode",
                           icon: "circle.lefthalf.filled", verb: "Switch")
        case "wifi", "wi-fi", "toggle wifi", "wifi on", "wifi off":
            return Command(action: .toggleWiFi, title: controls.wifiOn ? "Turn Wi-Fi off" : "Turn Wi-Fi on", icon: "wifi", verb: "Toggle")
        case "mute mic", "unmute mic", "mic", "microphone", "toggle mic":
            return Command(action: .toggleMic, title: controls.micMuted ? "Unmute the microphone" : "Mute the microphone",
                           icon: controls.micMuted ? "mic.fill" : "mic.slash.fill", verb: "Toggle")
        case "lock", "lock screen", "lock mac":
            return Command(action: .lockScreen, title: "Lock screen", icon: "lock.fill", verb: "Lock")
        case "screenshot", "take screenshot", "screen shot":
            return Command(action: .screenshot, title: "Take a screenshot", icon: "camera.viewfinder", verb: "Capture")
        case "color picker", "colour picker", "pick color", "pick colour", "eyedropper":
            return Command(action: .pickColor, title: "Pick a colour from the screen", icon: "eyedropper", verb: "Pick")
        case "mute", "mute volume":
            return Command(action: .setVolume(0), title: "Mute sound", icon: "speaker.slash.fill", verb: "Mute")
        default: break
        }
        for (prefix, isVolume) in [("volume ", true), ("vol ", true), ("brightness ", false)] where lower.hasPrefix(prefix) {
            let digits = lower.dropFirst(prefix.count).filter(\.isNumber)
            guard let n = Int(digits), (0...100).contains(n) else { return nil }
            return isVolume
                ? Command(action: .setVolume(Float(n) / 100), title: "Set volume to \(n)%", icon: "speaker.wave.2.fill", verb: "Set")
                : Command(action: .setBrightness(Float(n) / 100), title: "Set brightness to \(n)%", icon: "sun.max.fill", verb: "Set")
        }
        return nil
    }

    static let notchSettings = Command(action: .settings, title: "NotchApp Settings", subtitle: "The notch, Search, Glances, models…", icon: "gearshape.fill", verb: "Open")

    private static func navigation(_ lower: String) -> Command? {
        let word = lower.hasPrefix("show ") ? String(lower.dropFirst(5)) : lower.hasPrefix("go to ") ? String(lower.dropFirst(6)) : lower
        let destinations: [(names: [String], title: String, action: Command.Action, icon: String)] = [
            (["tasks", "todo", "todos"], "Tasks", .show(.tasks, pane: TasksPane.tasks.rawValue), "checklist"),
            (["notes", "scratchpad"], "Notes", .show(.tasks, pane: TasksPane.notes.rawValue), "note.text"),
            (["shelf"], "Shelf", .show(.shelf, pane: ShelfPane.shelf.rawValue), "tray.full.fill"),
            (["downloads"], "Downloads", .show(.shelf, pane: ShelfPane.downloads.rawValue), "arrow.down.circle"),
            (["timer"], "Timer", .show(.timer), "timer"),
            (["mixer", "audio"], "Mixer", .show(.mixer), "slider.vertical.3"),
            (["controls"], "Controls", .show(.controls), "switch.2"),
            (["stats", "system", "activity"], "Stats", .show(.stats), "gauge.with.dots.needle.50percent"),
            (["tools", "network", "wifi info", "ip", "my ip", "ip address"], "Network", .show(.tools, pane: ToolsPane.network.rawValue), "network"),
            (["agents", "claude", "claude code", "codex", "opencode", "zcode", "tokens", "usage"], "Agents", .show(.agents), "sparkles.rectangle.stack.fill"),
            (["devices", "bluetooth", "airpods", "batteries"], "Devices", .show(.tools, pane: ToolsPane.devices.rawValue), "airpods"),
            (["cable", "cables", "usb", "usb-c", "cable test", "charger"], "Cables", .show(.tools, pane: ToolsPane.cables.rawValue), "cable.connector"),
            (["clipboard", "clipboard history", "clips"], "Clipboard", .show(.shelf, pane: ShelfPane.clipboard.rawValue), "doc.on.clipboard"),
            (["home", "music", "calendar"], "Home", .show(.home), "house.fill"),
            (["settings", "preferences"], "Settings", .settings, "gearshape.fill"),
            (["notch settings", "notchapp settings", "notch preferences", "notchapp preferences"], "Settings", .settings, "gearshape.fill"),
        ]
        guard let d = destinations.first(where: { $0.names.contains(word) }) else { return nil }
        // On their own those are the Mac's (see `AppIndex.systemSettings`).
        if case .settings = d.action { return word == lower && !word.hasPrefix("notch") ? nil : notchSettings }
        return Command(action: d.action, title: "Show \(d.title)", icon: d.icon, verb: "Show")
    }

    // MARK: - "/" list

    private static let emojiTemplate = Command(action: .template(":"), title: ":fire", subtitle: "Emoji & symbols, typed where you were · ⇥ skin tone",
                                               icon: "face.smiling", verb: "Use")

    private static func template(for prefix: String) -> Command {
        templates.first { if case .template(prefix) = $0.action { true } else { false } }!
    }

    /// The cards for developers, which nobody would guess were there: picking one types it.
    static let toolbox: [Command] = [
        Command(action: .template("json"), title: "json", subtitle: "What’s copied, laid out and checked · also: jwt, diff, word count", icon: "curlybraces", verb: "Use"),
        Command(action: .template("sha256 "), title: "sha256 …", subtitle: "Also: md5, base64, url encode, html escape", icon: "number", verb: "Use"),
        Command(action: .template("uuid"), title: "uuid", subtitle: "Also: uuid v7, strong password, timestamp, lorem", icon: "barcode", verb: "Use"),
        Command(action: .template("regex "), title: "regex \\d+ in …", subtitle: "Shows what it finds, or tries it on what’s copied", icon: "text.magnifyingglass", verb: "Use"),
        Command(action: .template("cron every weekday at 9am"), title: "cron every weekday at 9am", subtitle: "Or a crontab line, in words and with when it’s next", icon: "calendar.badge.clock", verb: "Use"),
        Command(action: .template("chmod 755"), title: "chmod 755", subtitle: "Also: http 404, 10.0.0.0/22, 5 GB at 100 Mbps", icon: "lock.rectangle", verb: "Use"),
        Command(action: .template("#ff6a3d"), title: "#ff6a3d", subtitle: "Its shades · also: #777 on white, #f08 to #72c, 16:9 at 1200", icon: "paintpalette", verb: "Use"),
        Command(action: .template("snake case "), title: "snake case …", subtitle: "Also: camel, kebab, constant · ease-in-out, unicode é, qr <link>", icon: "textformat", verb: "Use"),
    ]

    static let templates: [Command] = listed + toolbox

    private static let listed: [Command] = [
        Command(action: .template("task "), title: "task …", subtitle: "“task call mom tomorrow 3pm” · or “tasks: milk, eggs” for several",
                icon: "checklist", verb: "Use"),
        Command(action: .template("note "), title: "note …", subtitle: "Jot a line into Notes", icon: "note.text", verb: "Use"),
        Command(action: .template("done "), title: "done …", subtitle: "Tick off a task by name", icon: "checkmark.circle", verb: "Use"),
        Command(action: .template("event "), title: "event …", subtitle: "“event lunch with Sam friday 1pm for 90 min”",
                icon: "calendar.badge.plus", verb: "Use"),
        Command(action: .template("timer "), title: "timer 10m", subtitle: "Countdown · or “pomodoro”, “stopwatch”", icon: "timer", verb: "Use"),
        Command(action: .template("quit "), title: "quit …", subtitle: "Quit a running app by name", icon: "xmark.app", verb: "Use"),
        Command(action: .template("port "), title: "port 3000", subtitle: "See what's listening on a port, and stop it · or “ports”",
                icon: "point.3.connected.trianglepath.dotted", verb: "Use"),
        Command(action: .template("speedtest"), title: "speedtest", subtitle: "Internet speed · also: vpn, ocr, flush dns, hidden files, night shift",
                icon: "speedometer", verb: "Use"),
        Command(action: .template("uninstall "), title: "uninstall …", subtitle: "Remove an app and the files it left behind",
                icon: "xmark.app", verb: "Use"),
        Command(action: .template("download "), title: "download <link>", subtitle: "Save a video with yt-dlp · or “audio <link>” · or just paste a link",
                icon: "arrow.down.circle", verb: "Use"),
        Command(action: .template("format json"), title: "format json", subtitle: "Also: base64, url decode, uppercase, plain text, sort lines… on the clipboard",
                icon: "wand.and.rays", verb: "Use"),
        Command(action: .template("workflow "), title: "workflow …", subtitle: "Run a saved workflow", icon: "arrow.triangle.branch", verb: "Use"),
        Command(action: .template("layout "), title: "layout …", subtitle: "Restore a window layout", icon: "rectangle.split.2x1", verb: "Use"),
        Command(action: .template("theme "), title: "theme …", subtitle: "Apply an appearance preset", icon: "paintpalette", verb: "Use"),
        Command(action: .template("float note"), title: "float note", subtitle: "Open the floating scratchpad", icon: "note.text", verb: "Use"),
        Command(action: .template("snip "), title: "snip …", subtitle: "Copy a saved snippet", icon: "text.quote", verb: "Use"),
        Command(action: .template("link "), title: "link …", subtitle: "Open a quicklink", icon: "link", verb: "Use"),
        Command(action: .template("clip "), title: "clip …", subtitle: "Find something you copied earlier", icon: "doc.on.clipboard", verb: "Use"),
        emojiTemplate,
        Command(action: .template("keep awake "), title: "keep awake 1h", subtitle: "Also: volume 40, brightness, dark mode, wifi, lock, screenshot",
                icon: "switch.2", verb: "Use"),
    ] + PaletteCommands.templates

    // MARK: - Helpers

    /// "10", "10m", "10 min", "1h", "1.5 hours", "1h30" → minutes.
    nonisolated static func minutes(in text: String) -> Int? {
        guard let m = length(in: text).map({ Int($0.rounded()) }), m > 0 else { return nil }
        return m
    }

    nonisolated static func seconds(in text: String) -> Int? { length(in: text).map { Int(($0 * 60).rounded()) } }

    /// In minutes.
    private nonisolated static func length(in text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty else { return nil }
        var total = 0.0
        var number = ""
        var i = t.startIndex
        while i < t.endIndex {
            let c = t[i]
            if c.isNumber || c == "." { number.append(c); i = t.index(after: i); continue }
            let rest = t[i...]
            let unit: Double
            let length: Int
            if let w = ["hours", "hour", "hrs", "hr", "h"].first(where: { rest.hasPrefix($0) }) { unit = 60; length = w.count }
            else if let w = ["minutes", "minute", "mins", "min", "m"].first(where: { rest.hasPrefix($0) }) { unit = 1; length = w.count }
            else if let w = ["seconds", "second", "secs", "sec", "s"].first(where: { rest.hasPrefix($0) }) { unit = 1.0 / 60; length = w.count }
            else { return nil }
            guard let n = Double(number) else { return nil }
            total += n * unit
            number = ""
            i = t.index(i, offsetBy: length)
        }
        if let n = Double(number) { total += n } // a bare number ("10") or the minutes in "1h30"
        // Over a year isn't a timer (and a long enough number is no Int at all).
        guard total.isFinite, total <= 525_600 else { return nil }
        return total
    }

    static func durationText(_ minutes: Int, seconds: Int) -> String {
        seconds == 0 ? durationText(minutes) : minutes == 0 ? "\(seconds) sec" : "\(durationText(minutes)) \(seconds) sec"
    }

    static func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }
}

/// Runs commands and remembers the last outcome, shown briefly under the search bar.
@MainActor
final class CommandCenter: ObservableObject {
    static let shared = CommandCenter()

    struct Confirmation: Equatable {
        let id = UUID()
        let text: String
        let icon: String
        /// Where "Show" goes.
        var destination: Command.Action?
        var undo: Undo?
        var failed = false
    }

    enum Undo: Equatable {
        case deleteEvent(id: String, on: Date)
        case restoreEvent(id: String, on: Date, start: Date, end: Date)
        case recreateEvent(EventDraft)
        /// Tasks and note lines just added, and tasks just ticked off.
        case unadd(tasks: [UUID], notes: [String], completed: [UUID])
    }

    @Published var confirmation: Confirmation?

    /// Runs commands in order and confirms what happened in one line.
    func run(_ commands: [Command]) {
        if UserDefaults.standard.bool(forKey: "debugDryRun") {
            DebugHooks.log("DRYRUN " + commands.map { "\($0.title) [\($0.subtitle ?? "")]" }.joined(separator: " + "))
            return
        }
        let before = Set(TaskStore.shared.tasks.map(\.id))
        var ticked: [UUID] = [], jotted: [String] = []
        var added = 0, completed = 0, notes = 0
        var other: Confirmation?
        for command in commands {
            switch command.action {
            case .addTasks(let items):
                items.forEach { TaskStore.shared.add(title: $0) }
                added += items.count
            case .completeTask(let id):
                TaskStore.shared.setDone(id, true)
                ticked.append(id)
                completed += 1
            case .appendNote(let text):
                let store = ScratchpadStore.shared
                store.text += (store.text.isEmpty || store.text.hasSuffix("\n") ? "" : "\n") + text
                jotted.append(text)
                notes += 1
            default:
                other = perform(command)
            }
        }
        var parts: [String] = []
        if added > 0 { parts.append(added == 1 ? "Added a task" : "Added \(added) tasks") }
        if completed > 0 { parts.append(completed == 1 ? "Completed a task" : "Completed \(completed) tasks") }
        if notes > 0 { parts.append(notes == 1 ? "Jotted a note" : "Jotted \(notes) notes") }
        if !parts.isEmpty {
            let destination: Command.Action = added + completed > 0 ? .show(.tasks, pane: TasksPane.tasks.rawValue)
                                                                    : .show(.tasks, pane: TasksPane.notes.rawValue)
            confirm(Confirmation(text: parts.joined(separator: " · "), icon: "checkmark.circle.fill", destination: destination,
                                 undo: .unadd(tasks: TaskStore.shared.tasks.map(\.id).filter { !before.contains($0) }, notes: jotted, completed: ticked)))
        } else if let other {
            confirm(other)
        }
    }

    private func confirm(_ c: Confirmation) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { confirmation = c }
        let linger: Double = c.undo != nil || c.failed ? 7 : 4
        DispatchQueue.main.asyncAfter(deadline: .now() + linger) { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) { if self?.confirmation?.id == c.id { self?.confirmation = nil } }
        }
    }

    /// The notes without the last line that is `note` (left alone if it's been edited since).
    nonisolated static func removing(_ note: String, from text: String) -> String {
        guard let r = text.range(of: note, options: .backwards),
              r.lowerBound == text.startIndex || text[text.index(before: r.lowerBound)] == "\n",
              r.upperBound == text.endIndex || text[r.upperBound] == "\n" else { return text }
        var out = text
        let from = r.lowerBound == text.startIndex ? r.lowerBound : text.index(before: r.lowerBound)
        out.removeSubrange(from..<r.upperBound)
        return out
    }

    func undo(_ undo: Undo) {
        let calendar = CalendarManager.shared
        do {
            switch undo {
            case .deleteEvent(let id, let day): _ = try calendar.delete(id: id, on: day)
            case .restoreEvent(let id, let day, let start, let end): _ = try calendar.move(id: id, on: day, to: start, end: end)
            case .recreateEvent(let draft): _ = try calendar.create(draft)
            case let .unadd(tasks, notes, completed):
                tasks.forEach(TaskStore.shared.delete)
                completed.forEach { TaskStore.shared.setDone($0, false) }
                for note in notes.reversed() { ScratchpadStore.shared.text = Self.removing(note, from: ScratchpadStore.shared.text) }
            }
            confirm(Confirmation(text: "Undone", icon: "arrow.uturn.backward"))
        } catch {
            confirm(Confirmation(text: error.localizedDescription, icon: "exclamationmark.triangle.fill", failed: true))
        }
    }

    /// Single actions; returns a confirmation for the ones that don't explain themselves.
    private func perform(_ command: Command) -> Confirmation? {
        let calendar = CalendarManager.shared
        do {
            switch command.action {
            case .createEvent(let draft):
                let id = try calendar.create(draft)
                return Confirmation(text: "Added “\(draft.title)” · \(CommandParser.eventText(draft.start, draft.end, allDay: draft.allDay))",
                                    icon: "calendar.badge.checkmark", destination: .show(.home), undo: .deleteEvent(id: id, on: draft.start))
            case .moveEvent(let id, let day, let title, let start, let end):
                let old = try calendar.move(id: id, on: day, to: start, end: end)
                let newEnd = end ?? start.addingTimeInterval(old.end.timeIntervalSince(old.start))
                return Confirmation(text: "Moved “\(title)” to \(CommandParser.eventText(start, newEnd, allDay: false))",
                                    icon: "calendar", destination: .show(.home), undo: .restoreEvent(id: old.id, on: start, start: old.start, end: old.end))
            case .deleteEvent(let id, let day, let title):
                let draft = try calendar.delete(id: id, on: day)
                return Confirmation(text: "Deleted “\(title)”", icon: "trash", undo: .recreateEvent(draft))
            default: break
            }
        } catch {
            return Confirmation(text: error.localizedDescription, icon: "exclamationmark.triangle.fill", failed: true)
        }
        if case .media(let m) = command.action {
            let media = MediaController.shared
            switch m {
            case .toggle: media.togglePlayPause()
            case .play: if !media.isPlaying { media.togglePlayPause() }
            case .pause: if media.isPlaying { media.togglePlayPause() }
            case .next: media.nextTrack()
            case .previous: media.previousTrack()
            }
            return nil
        }
        let timer = TimerStore.shared
        let controls = ControlsService.shared
        switch command.action {
        case let .startTimer(minutes, seconds):
            timer.start(seconds: minutes * 60 + seconds)
            return Confirmation(text: "\(CommandParser.durationText(minutes, seconds: seconds)) timer started", icon: "timer", destination: .show(.timer))
        case .startPomodoro:
            timer.reset(); timer.mode = .pomodoro; timer.start()
            return Confirmation(text: "Pomodoro started", icon: "brain.head.profile", destination: .show(.timer))
        case .startStopwatch:
            timer.reset(); timer.mode = .stopwatch; timer.start()
            return Confirmation(text: "Stopwatch running", icon: "stopwatch", destination: .show(.timer))
        case .pauseTimer: timer.pause(); return Confirmation(text: "Timer paused", icon: "pause.fill", destination: .show(.timer))
        case .resumeTimer: timer.resume(); return Confirmation(text: "Timer resumed", icon: "play.fill", destination: .show(.timer))
        case .stopTimer: timer.reset(); return Confirmation(text: "Timer stopped", icon: "stop.fill")
        case .keepAwake(let minutes):
            KeepAwake.shared.start(minutes.map { .minutes($0) } ?? .indefinitely); return nil
        case .stopKeepAwake: KeepAwake.shared.stop(); return nil
        case .toggleDarkMode: controls.toggleDarkMode(); return nil
        case .toggleWiFi: controls.toggleWiFi(); return nil
        case .toggleMic: controls.toggleMic(); return nil
        case .lockScreen: controls.lockScreen(); return nil
        case .screenshot: NotchPresenter.shared.primary?.close(); controls.screenshot(); return nil
        case .pickColor: NotchPresenter.shared.primary?.close(); controls.pickColor(); return nil
        case .setVolume(let v): controls.setVolume(v); return nil
        case .setBrightness(let v): controls.setBrightness(v); return nil
        case .quitApp(let pid):
            guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
            let name = app.localizedName ?? "App"
            app.terminate()
            return Confirmation(text: "Quit \(name)", icon: "xmark.app")
        case .show(let tab, let pane): show(tab, pane: pane); return nil
        case .settings: SettingsWindowController.shared.show(); return nil
        case .openApp(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
            NotchPresenter.shared.primary?.close()
            return nil
        case .openURL(let url):
            NSWorkspace.shared.open(url)
            NotchPresenter.shared.primary?.close()
            return nil
        case .speedTest:
            SpeedTest.shared.start()
            return Confirmation(text: "Speed test running…", icon: "speedometer",
                                destination: AppSettings.shared.toolsEnabled ? .show(.tools, pane: ToolsPane.network.rawValue) : nil)
        case .copyText:
            NotchPresenter.shared.primary?.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { SystemTweaks.shared.copyTextFromScreen() }
            return nil
        case .flushDNS: SystemTweaks.shared.flushDNS(); return nil
        case .toggleHiddenFiles: SystemTweaks.shared.toggleHiddenFiles(); return nil
        case .toggleDesktopIcons: SystemTweaks.shared.toggleDesktopIcons(); return nil
        case .toggleNightShift: SystemTweaks.shared.toggleNightShift(); return nil
        case .emptyTrash:
            Cleaner.emptyTrash { ok in
                if !ok { ActivityCenter.shared.show(.notice(title: "Couldn't empty the Trash", detail: "Allow NotchApp to control Finder", icon: "trash.slash", tone: .warning), for: 4) }
            }
            return Confirmation(text: "Emptied the Trash", icon: "trash.fill")
        case .stopPort(let port, _, let name) where DockerMonitor.isDockerProcess(name):
            // Docker listens for its containers: stop the one on that port, never Docker itself.
            DockerMonitor.shared.stopContainer(publishing: port)
            PortLookup.shared.invalidate()
            return Confirmation(text: "Stopping the container on port \(port)", icon: "shippingbox")
        case .stopPort(let port, let pid, let name):
            PortScanner.shared.stop(PortScanner.Listener(port: port, pid: pid, command: name, address: "*"))
            PortLookup.shared.invalidate()
            return Confirmation(text: "Stopped \(name) on port \(port)", icon: "network.slash")
        case .uninstall(let url):
            AppUninstaller.shared.inspect(url)
            show(.tools, pane: ToolsPane.cleaner.rawValue)
            return nil
        case .copyClip(let id):
            guard let clip = ClipboardHistory.shared.clips.first(where: { $0.id == id }) else { return nil }
            ClipboardHistory.shared.copy(clip)
            NotchPresenter.shared.primary?.close()
            return nil
        case .transformClipboard(let t):
            TextTransform.applyToClipboard(t)
            return nil
        case .downloadMedia(let url, let format, let height):
            VideoDownloader.shared.download(url, format: format, height: height)
            return Confirmation(text: "Downloading \(format == .audio ? "audio" : "video")…", icon: "arrow.down.circle",
                                destination: AppSettings.shared.shelfEnabled ? .show(.shelf, pane: ShelfPane.downloads.rawValue) : nil)
        case .settingsPane(let pane):
            NotchPresenter.shared.primary?.close()
            SettingsWindowController.shared.show(pane: pane)
            return nil
        case .toggleSetting(let s, let on):
            AppSettings.shared[keyPath: s.key] = on
            Haptics.tap()
            return Confirmation(text: "\(s.title) \(on ? "on" : "off")", icon: on ? "checkmark.circle.fill" : "poweroff",
                                destination: .settingsPane(s.pane))
        case .translate(let text, let target):
            let source = text ?? NSPasteboard.general.string(forType: .string) ?? ""
            AssistantStore.shared.write(.translate(source, to: target))
            return nil
        case .askLanguage(let request, let title):
            AssistantStore.shared.write(.language(request, title: title))
            return nil
        case .power(let p):
            NotchPresenter.shared.primary?.close()
            PaletteCommands.run(p)
            return nil
        case .aiCommand(let id):
            if let command = AICommandStore.shared.command(id) { AICommandRunner.run(command) }
            return nil
        case .menuItem(let ref):
            MenuSearch.press(ref)
            return nil
        case .window(let action):
            NotchPresenter.shared.primary?.close()
            // Once the notch is out of the way, so the window in front is the one that moves.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { WindowManager.apply(action) }
            return nil
        case .perform(let closure):
            let before = confirmation?.id
            let message = closure.run()
            // It confirmed on its own (adding an event, with undo): leave that one up.
            guard confirmation?.id == before else { return nil }
            guard let message else { NotchPresenter.shared.primary?.close(); return nil }
            return Confirmation(text: message, icon: "checkmark.circle.fill")
        case .askScreen(let question):
            AssistantStore.shared.run(question, route: .screen, action: (command.title, command.icon))
            return nil
        case .ramble:
            RambleStore.shared.open()
            return nil
        case .toggleCaptions:
            LiveCaptions.shared.toggleCaptions()
            NotchPresenter.shared.primary?.close()
            return nil
        case .askCall(let question):
            MeetingAssistant.shared.catchUp(question)
            return nil
        case .meetingNotes(let id):
            MeetingAssistant.shared.showNotes(id)
            return nil
        case .aiCommandWith(let id, let extra):
            if var command = AICommandStore.shared.command(id) {
                command.prompt += "\nThe user adds, and this comes first where it differs: \(extra)"
                AICommandRunner.run(command)
            }
            return nil
        case .planFromScreen(let request):
            // Through a captured window: the plan is made from what's in it, and shown for review.
            AssistantStore.shared.captureContext()
            AssistantStore.shared.run(request, action: (command.title, command.icon))
            return nil
        case .recall(let query):
            AssistantStore.shared.run(query, route: .recall)
            return nil
        case .addTasks, .completeTask, .appendNote, .template, .createEvent, .moveEvent, .deleteEvent, .media: return nil
        }
    }

    func show(_ tab: NotchTab, pane: String?) {
        if let pane {
            switch tab {
            case .tasks: UserDefaults.standard.set(pane, forKey: "tasks.pane")
            case .shelf: UserDefaults.standard.set(pane, forKey: "shelf.pane")
            case .tools: UserDefaults.standard.set(pane, forKey: "tools.pane")
            case .controls where pane == "ports":
                PortScanner.shared.refresh()
                PortScanner.shared.listOpen = true
            default: break
            }
        }
        guard let vm = NotchPresenter.shared.primary, vm.tabs.contains(tab) else { return }
        if vm.isOpen { vm.select(tab) } else { vm.open(tab: tab, reason: .system) }
    }
}

/// With a model, turns a plain request into a set of commands the user reviews before running:
/// "plan my move", "remind me to call mom tomorrow and buy eggs", "jot down the wifi password is …".
@MainActor
enum CommandPlanner {
    struct Plan: Equatable {
        var summary: String
        var commands: [Command]
        /// With no commands: it asked for something to be done (outside what these can do), rather than
        /// for an answer.
        var wantsDoing = false
    }

    /// `context`: text from the window "Ask about this" captured, for "add this to my calendar".
    static func plan(_ request: String, context: String? = nil) async throws -> Plan {
        let system = """
        You turn a request typed into a Mac's command bar into actions for a notch app with a to-do list, \
        a notes pad, a timer, keep-awake, music controls and the user's calendar.
        \(DateContext.prompt)
        Action types:
        {"type":"event","title":"short event name","start":"YYYY-MM-DDTHH:MM, or YYYY-MM-DD for an all-day event","end":"YYYY-MM-DDTHH:MM or null (1 hour)","location":"or null","calendar":"calendar name if the user named one, else null"}
        {"type":"move_event","event":"words identifying the existing event","on":"YYYY-MM-DD it's currently on, or null","new_start":"YYYY-MM-DDTHH:MM","new_end":"or null to keep its length"}
        {"type":"delete_event","event":"words identifying the existing event","on":"YYYY-MM-DD or null"}
        {"type":"media","command":"play|pause|next|previous"}
        {"type":"complete_task","task":"words from the task's title"}
        {"type":"stopwatch"}
        {"type":"timer_control","command":"pause|resume|stop"}
        {"type":"volume","percent":0-100}
        {"type":"brightness","percent":0-100}
        {"type":"toggle","setting":"dark_mode|wifi|mic","state":"on|off|toggle"}
        {"type":"lock_screen"}
        {"type":"screenshot"}
        {"type":"color_picker"}
        {"type":"open_app","name":"app name"}
        {"type":"quit_app","name":"app name"}
        {"type":"show","tab":"tasks|notes|shelf|downloads|clipboard|timer|mixer|controls|stats|tools|agents|network|devices|home|settings"}
        {"type":"task","title":"short imperative task","due":"when, in plain words like 'tomorrow 3pm' or 'friday', or null"}
        {"type":"note","text":"the text to jot down"}
        {"type":"timer","minutes":number}
        {"type":"pomodoro"}
        {"type":"keep_awake","minutes":number or null}
        Rules:
        - Lists, plans, checklists and "break down" requests: 3 to 8 concrete tasks, each under 8 words, in a sensible order.
        - If the user names items themselves, use their wording and add nothing.
        - "due" only when the user gave a time for that particular item ("call mom tomorrow"). An event date for a \
        whole plan ("party on saturday") is context, not a due date for every step: leave those null.
        - Things to remember or write down are notes, not tasks.
        - Meetings, appointments, classes, lunches, calls at a set time → "event" (a calendar entry), not a task. \
        "Remind me to …" without a fixed appointment is a task.
        - "Move/push/reschedule X to …" → move_event. "Cancel/delete/remove X" → delete_event.
        - With content from a window ("this"): take the specifics from it (names, dates, times, places, links) \
        and put them in the actions; one action per distinct thing, at most 8.
        - Only what was asked for. A question, or a topic to look up ("mute swans facts", "timer for boiled \
        eggs"), is not an action: reply {"actions":[],"wants":"answer"}. Something to be done that none of these \
        types can do (sending a message, ordering, anything inside another app): {"actions":[],"wants":"doing"}. \
        Never stand in a note, a task or an opened app for it.
        Reply with JSON only: {"summary":"one short line saying what you'll do","actions":[...],"wants":"answer" or "doing"}
        """
        let user = context.map { "\(request)\n\nContent from the window in front:\n\($0)" } ?? request
        let obj = try await OllamaClient.chatJSON(system: system, user: user)
        var commands: [Command] = []
        for case let a as [String: Any] in obj["actions"] as? [Any] ?? [] {
            switch (a["type"] as? String ?? "").lowercased() {
            case "task":
                guard let title = (a["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
                let due = (a["due"] as? String).flatMap { $0.isEmpty || $0.lowercased() == "null" ? nil : $0 }
                commands.append(CommandParser.addTasks([due.map { "\(title) \($0)" } ?? title]))
            case "note":
                guard let text = (a["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
                commands.append(Command(action: .appendNote(text), title: "Jot down “\(text)”", subtitle: "Notes", icon: "note.text", verb: "Jot"))
            case "timer":
                guard let m = (a["minutes"] as? NSNumber)?.intValue, m > 0, m <= 600 else { continue }
                commands.append(Command(action: .startTimer(minutes: m), title: "Start a \(CommandParser.durationText(m)) timer", icon: "timer", verb: "Start"))
            case "event":
                guard let title = (a["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                      let start = DateContext.parse(a["start"]) else { continue }
                let end = DateContext.parse(a["end"])?.date
                let draft: EventDraft
                if start.dateOnly {
                    let day = Calendar.current.startOfDay(for: start.date)
                    draft = EventDraft(title: title, start: day, end: Calendar.current.date(byAdding: .day, value: 1, to: day)!, allDay: true,
                                       location: a["location"] as? String, calendarName: a["calendar"] as? String)
                } else {
                    draft = EventDraft(title: title, start: start.date,
                                       end: end.flatMap { $0 > start.date ? $0 : nil } ?? start.date.addingTimeInterval(3600),
                                       location: (a["location"] as? String).flatMap { $0.isEmpty || $0 == "null" ? nil : $0 },
                                       calendarName: (a["calendar"] as? String).flatMap { $0.isEmpty || $0 == "null" ? nil : $0 })
                }
                commands.append(CommandParser.createEvent(draft))
            case "move_event":
                guard let what = a["event"] as? String, let newStart = DateContext.parse(a["new_start"]) else { continue }
                guard let event = CalendarManager.shared.findEvent(what, near: DateContext.parse(a["on"])?.date) else {
                    throw CalendarManager.ToolError.notFound(what)
                }
                let newEnd = DateContext.parse(a["new_end"])?.date
                let length = event.endDate.timeIntervalSince(event.startDate)
                let title = event.title ?? what
                commands.append(Command(action: .moveEvent(id: event.eventIdentifier, on: event.startDate, title: title, start: newStart.date, end: newEnd),
                                        title: "Move “\(title)”",
                                        subtitle: "\(CommandParser.eventText(event.startDate, event.endDate, allDay: event.isAllDay)) → \(CommandParser.eventText(newStart.date, newEnd ?? newStart.date.addingTimeInterval(length), allDay: false))",
                                        icon: "calendar", verb: "Move"))
            case "delete_event":
                guard let what = a["event"] as? String else { continue }
                guard let event = CalendarManager.shared.findEvent(what, near: DateContext.parse(a["on"])?.date) else {
                    throw CalendarManager.ToolError.notFound(what)
                }
                let title = event.title ?? what
                commands.append(Command(action: .deleteEvent(id: event.eventIdentifier, on: event.startDate, title: title), title: "Delete “\(title)”",
                                        subtitle: CommandParser.eventText(event.startDate, event.endDate, allDay: event.isAllDay),
                                        icon: "trash", verb: "Delete"))
            case "media":
                let map: [String: Command.MediaAction] = ["play": .play, "pause": .pause, "next": .next, "skip": .next, "previous": .previous]
                guard let m = map[(a["command"] as? String ?? "").lowercased()] else { continue }
                commands.append(Command(action: .media(m), title: m == .next ? "Next song" : m == .previous ? "Previous song" : m == .pause ? "Pause music" : "Play music",
                                        icon: m == .pause ? "pause.fill" : m == .next ? "forward.fill" : m == .previous ? "backward.fill" : "play.fill", verb: "Run"))
            case "complete_task":
                let needle = (a["task"] as? String ?? "").lowercased()
                guard !needle.isEmpty else { continue }
                let words = needle.split(separator: " ").map(String.init).filter { $0.count > 2 }
                if let task = TaskStore.shared.open.max(by: { x, y in
                    words.filter { x.title.lowercased().contains($0) }.count < words.filter { y.title.lowercased().contains($0) }.count
                }), words.contains(where: { task.title.lowercased().contains($0) }) {
                    commands.append(Command(action: .completeTask(task.id), title: "Complete “\(task.title)”", icon: "checkmark.circle", verb: "Done"))
                }
            case "stopwatch":
                commands.append(Command(action: .startStopwatch, title: "Start the stopwatch", icon: "stopwatch", verb: "Start"))
            case "timer_control":
                switch (a["command"] as? String ?? "").lowercased() {
                case "pause": commands.append(Command(action: .pauseTimer, title: "Pause the timer", icon: "pause.fill", verb: "Pause"))
                case "resume": commands.append(Command(action: .resumeTimer, title: "Resume the timer", icon: "play.fill", verb: "Resume"))
                case "stop": commands.append(Command(action: .stopTimer, title: "Stop the timer", icon: "stop.fill", verb: "Stop"))
                default: continue
                }
            case "volume", "brightness":
                guard let n = (a["percent"] as? NSNumber)?.intValue, (0...100).contains(n) else { continue }
                let isVolume = (a["type"] as? String) == "volume"
                commands.append(isVolume
                    ? Command(action: .setVolume(Float(n) / 100), title: "Set volume to \(n)%", icon: "speaker.wave.2.fill", verb: "Set")
                    : Command(action: .setBrightness(Float(n) / 100), title: "Set brightness to \(n)%", icon: "sun.max.fill", verb: "Set"))
            case "toggle":
                // "Turn on dark mode" when it's already on does nothing, rather than flipping it off.
                let state = (a["state"] as? String ?? "toggle").lowercased()
                let controls = ControlsService.shared
                func wanted(_ isOn: Bool) -> Bool { state == "on" ? !isOn : state == "off" ? isOn : true }
                switch (a["setting"] as? String ?? "").lowercased() {
                case "dark_mode" where wanted(controls.darkMode):
                    commands.append(Command(action: .toggleDarkMode, title: controls.darkMode ? "Switch to light mode" : "Switch to dark mode",
                                            icon: "circle.lefthalf.filled", verb: "Switch"))
                case "wifi" where wanted(controls.wifiOn):
                    commands.append(Command(action: .toggleWiFi, title: controls.wifiOn ? "Turn Wi-Fi off" : "Turn Wi-Fi on", icon: "wifi", verb: "Toggle"))
                case "mic" where wanted(!controls.micMuted):
                    commands.append(Command(action: .toggleMic, title: controls.micMuted ? "Unmute the microphone" : "Mute the microphone",
                                            icon: "mic.fill", verb: "Toggle"))
                default: continue
                }
            case "lock_screen":
                commands.append(Command(action: .lockScreen, title: "Lock screen", icon: "lock.fill", verb: "Lock"))
            case "screenshot":
                commands.append(Command(action: .screenshot, title: "Take a screenshot", icon: "camera.viewfinder", verb: "Capture"))
            case "color_picker":
                commands.append(Command(action: .pickColor, title: "Pick a colour from the screen", icon: "eyedropper", verb: "Pick"))
            case "open_app":
                // A close match only: letters in order alone would open some other app.
                guard let name = a["name"] as? String, let hit = AppIndex.shared.search(name, limit: 1).first, hit.score >= 60 else { continue }
                commands.append(Command(action: .openApp(hit.app.url), title: "Open \(hit.app.name)", icon: "app", verb: "Open"))
            case "quit_app":
                guard let name = a["name"] as? String else { continue }
                commands += CommandParser.parse("quit " + name).filter { if case .quitApp = $0.action { true } else { false } }.prefix(1)
            case "show":
                let tab = (a["tab"] as? String ?? "").lowercased()
                commands += CommandParser.parse("show " + tab).prefix(1)
            case "pomodoro":
                commands.append(Command(action: .startPomodoro, title: "Start a Pomodoro", icon: "brain.head.profile", verb: "Start"))
            case "keep_awake":
                let m = (a["minutes"] as? NSNumber)?.intValue
                commands.append(Command(action: .keepAwake(minutes: m), title: "Keep your Mac awake",
                                        subtitle: m.map { "For \(CommandParser.durationText($0))" }, icon: "cup.and.saucer.fill", verb: "Start"))
            default: continue
            }
        }
        let summary = (obj["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Here's the plan"
        DebugHooks.log("Planner: \(request) → \(commands.map(\.title))")
        return Plan(summary: summary, commands: commands, wantsDoing: (obj["wants"] as? String)?.lowercased() == "doing")
    }

    /// Requests that sound like "do something" rather than "find something", for offering the AI row.
    static func looksLikeRequest(_ q: String) -> Bool {
        let lower = q.lowercased()
        guard lower.split(separator: " ").count >= 3 else { return false }
        let starts = ["plan ", "make ", "create ", "list ", "break down ", "help me ", "remind me ", "prepare ", "organize ",
                      "move ", "reschedule ", "push ", "cancel ", "delete ", "book ", "put ", "block ",
                      "organise ", "schedule ", "add ", "jot ", "write down ", "set up ", "i need to ", "i have to ", "todo ",
                      "to do ", "checklist ", "remember "]
        return starts.contains { lower.hasPrefix($0) } || lower.contains("to-do") || lower.contains("checklist")
            || lower.contains("task list") || lower.contains(" tasks for ")
    }
}
