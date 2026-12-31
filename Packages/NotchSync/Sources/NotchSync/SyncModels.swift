import Foundation

/// The kinds of things that sync. Each is its own CloudKit record type, named by the raw value:
/// never rename one, or copies on other devices stop understanding each other.
public enum SyncKind: String, CaseIterable, Sendable, Codable {
    case task = "Task"
    case note = "Note"
    /// A coding agent session running on a Mac.
    case agent = "Agent"
    /// A Mac at a glance: battery, what's playing.
    case mac = "Mac"
    /// Something asked of a Mac from the phone (a question, an agent's job, a command).
    case request = "Request"
    /// The Mac's answer to a request, written as it goes.
    case reply = "Reply"
    /// Something in a Mac's clipboard history (text or a link).
    case clip = "Clip"
    /// A conversation from a Mac's chat window.
    case chat = "Chat"
    /// A call the Mac kept: its notes, action items and transcript.
    case meeting = "Meeting"
    /// A file sent to the other device's Shelf (Mac ↔ iPhone), and its bytes in pieces.
    case drop = "Drop"
    case dropPart = "DropPart"

    /// The CloudKit record type. Task and Note have their own; every kind added later shares
    /// "Item" (the payload is opaque anyway), so a new kind needs no schema change in Production.
    public var recordType: String {
        switch self {
        case .task, .note: rawValue
        default: "Item"
        }
    }
}

/// A value that syncs. It's written to iCloud whole, as one encrypted payload, so adding a field
/// later only needs a default (older copies ignore fields they don't know).
public protocol Syncable: Codable, Sendable, Equatable {
    static var kind: SyncKind { get }
    /// Stable and unique within its kind (a UUID string, or a fixed name like "scratchpad").
    var syncID: String { get }
    /// When it last changed on any device: the newer side wins a conflict.
    var modified: Date { get }
    /// Both sides changed since they last agreed. The default keeps whichever changed last.
    static func merge(local: Self, remote: Self) -> Self
}

public extension Syncable {
    static func merge(local: Self, remote: Self) -> Self {
        local.modified > remote.modified ? local : remote
    }
}

/// One of Today's tasks (Tasks in the notch, Tasks on iPhone).
public struct SyncTask: Syncable, Identifiable {
    public static let kind = SyncKind.task

    public var id: UUID
    public var title: String
    public var note: String?
    /// A web page, an email (message:) or a file. A file's path only means something on the Mac
    /// it came from, so other devices show it without opening it.
    public var link: URL?
    /// "file", "web" or "email".
    public var linkKind: String?
    public var createdAt: Date
    public var completedAt: Date?
    public var due: Date?
    public var modified: Date

    public var syncID: String { id.uuidString }
    public var isDone: Bool { completedAt != nil }

    public init(id: UUID = UUID(), title: String, note: String? = nil, link: URL? = nil, linkKind: String? = nil,
                createdAt: Date = Date(), completedAt: Date? = nil, due: Date? = nil, modified: Date = Date()) {
        self.id = id
        self.title = title
        self.note = note
        self.link = link
        self.linkKind = linkKind
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.due = due
        self.modified = modified
    }
}

/// A free-form note. The notch's Notes page is the one called "scratchpad".
public struct SyncNote: Syncable, Identifiable {
    public static let kind = SyncKind.note
    public static let scratchpad = "scratchpad"

    public var id: String
    public var text: String
    public var modified: Date

    public var syncID: String { id }

    public init(id: String = SyncNote.scratchpad, text: String, modified: Date = Date()) {
        self.id = id
        self.text = text
        self.modified = modified
    }

    /// Both sides typed into the note since they last agreed (`CloudSync.settle` checks that first): keep
    /// the newer text, and the other side's below it unless one already contains the other, so nothing
    /// typed is lost.
    public static func merge(local: SyncNote, remote: SyncNote) -> SyncNote {
        let (newer, older) = local.modified > remote.modified ? (local, remote) : (remote, local)
        if older.text.isEmpty || newer.text.contains(older.text) { return newer }
        if newer.text.isEmpty { return SyncNote(id: newer.id, text: older.text, modified: newer.modified) }
        if older.text.contains(newer.text) { return SyncNote(id: newer.id, text: older.text, modified: newer.modified) }
        return SyncNote(id: newer.id, text: newer.text + "\n\n" + older.text, modified: newer.modified)
    }
}

/// A coding agent session on a Mac (Claude Code, Codex, OpenCode, ZCode), as the notch shows it.
/// Written by the Mac only; phones read it.
public struct SyncAgent: Syncable, Identifiable {
    public static let kind = SyncKind.agent

    public enum State: String, Codable, Sendable { case working, waiting, idle }

    /// The Mac's own ID for the session ("claude:…").
    public var id: String
    /// "claude", "codex", "opencode", "zcode".
    public var tool: String
    public var toolName: String
    public var title: String
    /// The folder's name, not its path.
    public var project: String
    public var state: State
    /// Waiting on a tool's permission (answered on the Mac only, never from the phone).
    public var asksPermission: Bool
    /// While waiting: what it last said, or the tool it wants to use.
    public var lastWords: String?
    public var model: String?
    /// When the session last did something.
    public var updated: Date
    /// Which Mac it runs on (`SyncMac.id`).
    public var macID: String
    public var modified: Date

    public var syncID: String { id }

    public init(id: String, tool: String, toolName: String, title: String, project: String, state: State,
                asksPermission: Bool = false, lastWords: String? = nil, model: String? = nil, updated: Date,
                macID: String, modified: Date = Date()) {
        self.id = id
        self.tool = tool
        self.toolName = toolName
        self.title = title
        self.project = project
        self.state = state
        self.asksPermission = asksPermission
        self.lastWords = lastWords
        self.model = model
        self.updated = updated
        self.macID = macID
        self.modified = modified
    }

    /// The same session, whenever each copy was written.
    public func sameContent(as other: SyncAgent) -> Bool {
        var other = other
        other.modified = modified
        return self == other
    }
}

/// A Mac at a glance, written by that Mac when something worth showing changes.
public struct SyncMac: Syncable, Identifiable {
    public static let kind = SyncKind.mac

    public struct Playing: Codable, Sendable, Equatable {
        public var title: String
        public var artist: String
        public var app: String?
        public var isPlaying: Bool
        /// The cover, small (a JPEG about 120 px square, a few KB): the phone shows it as the
        /// notch does. Changes only with the track.
        public var artwork: Data?
        public init(title: String, artist: String, app: String?, isPlaying: Bool, artwork: Data? = nil) {
            self.title = title
            self.artist = artist
            self.app = app
            self.isPlaying = isPlaying
            self.artwork = artwork
        }
    }

    /// A random ID the Mac picks once (not a hardware ID).
    public var id: String
    /// "Phil's MacBook Pro".
    public var name: String
    /// Nil on Macs without a battery.
    public var battery: Int?
    public var charging: Bool
    public var pluggedIn: Bool
    public var playing: Playing?
    /// Agents are turned on in NotchApp on that Mac (otherwise none are shared).
    public var agentsOn: Bool
    /// What each coding tool used today. Nil from Macs before 2.0.1.
    public var usage: [Usage]?
    /// The Mac's Duo (battery, network, volume), as its Glance shows it. Nil from Macs before 2.0.1.
    public var duo: DuoState?
    /// Today's API value hour by hour (midnight to now), for the bars. Nil from Macs before 2.0.1.
    public var usageHours: [Double]?
    /// What the phone's control cards show as on or off. Nil from Macs before 2.0.1.
    public var controls: Controls?
    /// The agents this Mac is showing now: the phone drops any others of this Mac it still has
    /// (a deletion it missed). Nil from Macs before 2.0.1.
    public var agentIDs: [String]?
    /// How the phone can wake this Mac from sleep, and whether it's asleep now. Nil from Macs
    /// before 2.1.
    public var wake: Wake?
    public var modified: Date

    /// What waking this Mac from the phone takes. A sleeping Mac can't answer anything itself; on a
    /// network with a Bonjour Sleep Proxy (an Apple TV or HomePod) the proxy answers for it and
    /// wakes it when something connects to one of its services. A magic packet is sent too.
    public struct Wake: Codable, Sendable, Equatable {
        /// Its address on its home network ("10.0.0.23").
        public var address: String
        /// The network's prefix length (24 for a 255.255.255.0 mask): whether the phone is on it.
        public var prefix: Int
        /// The hardware address it uses on that network, often a private Wi‑Fi address rather than
        /// the card's own: what a magic packet has to name. Empty when macOS doesn't show it (a
        /// Wi‑Fi address without Location Services); the phone then skips the magic packet.
        public var hardware: String
        /// "Wi‑Fi" or "Ethernet".
        public var interface: String
        /// Ports of its services that the sleep proxy keeps for it (NotchApp's own, SSH, Screen
        /// Sharing): a connection to any of them wakes it.
        public var ports: [Int]
        /// Wake for network access is on: on power, and on battery (MacBooks don't offer it on battery).
        public var onPower: Bool
        public var onBattery: Bool
        /// The sleep proxies on its network, by name ("Living Room").
        public var proxies: [String]
        /// Set as it goes to sleep, cleared when it wakes.
        public var asleepSince: Date?

        public init(address: String, prefix: Int, hardware: String, interface: String, ports: [Int],
                    onPower: Bool, onBattery: Bool, proxies: [String], asleepSince: Date? = nil) {
            self.address = address
            self.prefix = prefix
            self.hardware = hardware
            self.interface = interface
            self.ports = ports
            self.onPower = onPower
            self.onBattery = onBattery
            self.proxies = proxies
            self.asleepSince = asleepSince
        }
    }

    public struct Usage: Codable, Sendable, Equatable, Identifiable {
        public var tool: String
        public var toolName: String
        /// Rounded (to 10k): enough to read, without a write for every request.
        public var tokens: Int
        /// In dollars, at list prices; rounded to 10 cents.
        public var cost: Double
        /// Of `tokens`: written by the model, and read back from the cache (rounded alike).
        public var output: Int?
        public var cached: Int?
        /// The plan it's on ("Max 5×"), its monthly price, and whether it pays per token instead.
        public var plan: String?
        public var planMonthly: Double?
        public var planIsAPI: Bool?
        public var id: String { tool }
        public init(tool: String, toolName: String, tokens: Int, cost: Double, output: Int? = nil, cached: Int? = nil,
                    plan: String? = nil, planMonthly: Double? = nil, planIsAPI: Bool? = nil) {
            self.tool = tool
            self.toolName = toolName
            self.tokens = tokens
            self.cost = cost
            self.output = output
            self.cached = cached
            self.plan = plan
            self.planMonthly = planMonthly
            self.planIsAPI = planIsAPI
        }
    }

    /// The Mac's switches, as its notch's Controls show them.
    public struct Controls: Codable, Sendable, Equatable {
        public var darkMode: Bool
        public var micMuted: Bool
        public var nightShift: Bool
        public var desktopIconsHidden: Bool
        /// Keep Awake is on: until `awakeUntil`, or with no end when that's nil.
        public var awake: Bool
        public var awakeUntil: Date?
        /// When the notch's timer ends; nil when none is counting down.
        public var timerEnds: Date?
        public init(darkMode: Bool, micMuted: Bool, nightShift: Bool, desktopIconsHidden: Bool, awake: Bool,
                    awakeUntil: Date?, timerEnds: Date?) {
            self.darkMode = darkMode
            self.micMuted = micMuted
            self.nightShift = nightShift
            self.desktopIconsHidden = desktopIconsHidden
            self.awake = awake
            self.awakeUntil = awakeUntil
            self.timerEnds = timerEnds
        }
    }

    public var syncID: String { id }

    public init(id: String, name: String, battery: Int?, charging: Bool, pluggedIn: Bool, playing: Playing?,
                agentsOn: Bool, usage: [Usage]? = nil, duo: DuoState? = nil, usageHours: [Double]? = nil,
                controls: Controls? = nil, agentIDs: [String]? = nil, wake: Wake? = nil, modified: Date = Date()) {
        self.id = id
        self.name = name
        self.battery = battery
        self.charging = charging
        self.pluggedIn = pluggedIn
        self.playing = playing
        self.agentsOn = agentsOn
        self.usage = usage
        self.duo = duo
        self.usageHours = usageHours
        self.controls = controls
        self.agentIDs = agentIDs
        self.wake = wake
        self.modified = modified
    }

    public func sameContent(as other: SyncMac) -> Bool {
        var other = other
        other.modified = modified
        return self == other
    }
}

/// Something asked of a Mac from the phone. The phone writes it once; the Mac answers with a
/// `SyncReply` of the same ID.
public struct SyncRequest: Syncable, Identifiable {
    public static let kind = SyncKind.request

    public enum Mode: String, Codable, Sendable {
        /// What NotchApp's Search answers: a question, a web search, files, "timer 25 min".
        case ask
        /// A Guide agent's job: research, a summary, a file. Runs with its fixed set of tools.
        case agent
        /// One of `Command`'s actions.
        case command
        /// Guide doing something on the Mac's screen, a step at a time, each step OK'd on the phone
        /// (`SyncReply.guide`). The text is the goal.
        case guide
    }

    /// The fixed commands a phone may send. Nothing outside this list runs.
    public enum Command: String, Codable, Sendable, CaseIterable {
        /// `keepAwake` and `timer25` take a length in minutes as the request's text (Keep Awake: "0"
        /// for no end); without one they're an hour and 25 minutes, as before.
        case playPause, nextTrack, previousTrack, keepAwake, stopKeepAwake, timer25, stopTimer, stopAgents
        /// Puts the request's text on the Mac's clipboard.
        case setClipboard
        /// The switches take "on" or "off" as the text (else they flip).
        case darkMode, muteMic, nightShift, desktopIcons
        case lockScreen, sleep, emptyTrash
        /// Plays a sound on the Mac, to find it.
        case ring
        /// The answer to a Guide step: the text is a `GuideAnswer` as JSON. Sent in the run's own
        /// conversation and never shown as an exchange of its own.
        case guideAnswer
        /// Sent with every Wake Mac. It reaches a sleeping Mac by iCloud's push, which wakes it in
        /// the background, from anywhere; the Mac then turns its display on. Not shown as an exchange.
        case wake
    }

    /// Requests that do their work out of sight: not listed among the phone's conversations.
    public var isBackstage: Bool { command == .guideAnswer || command == .wake }

    public var id: UUID
    /// Requests in one conversation share it (follow-up questions see what came before).
    public var conversation: UUID
    public var mode: Mode
    public var text: String
    public var command: Command?
    /// Which Mac should answer (`SyncMac.id`); nil for whichever sees it first.
    public var macID: String?
    public var created: Date
    public var modified: Date

    public var syncID: String { id.uuidString }

    public init(id: UUID = UUID(), conversation: UUID, mode: Mode, text: String, command: Command? = nil,
                macID: String? = nil, created: Date = Date(), modified: Date = Date()) {
        self.id = id
        self.conversation = conversation
        self.mode = mode
        self.text = text
        self.command = command
        self.macID = macID
        self.created = created
        self.modified = modified
    }
}

/// A Mac's answer to a request: written as it works (stage, partial text), then once more when done.
public struct SyncReply: Syncable, Identifiable {
    public static let kind = SyncKind.reply

    public enum State: String, Codable, Sendable { case working, done, failed }

    public struct Source: Codable, Sendable, Equatable, Hashable {
        public var title: String
        public var url: URL
        public init(title: String, url: URL) {
            self.title = title
            self.url = url
        }
    }

    /// The request's ID.
    public var id: UUID
    public var conversation: UUID
    public var state: State
    /// What it's doing now ("Searching the web"), while working.
    public var stage: String?
    /// The answer so far, Markdown.
    public var text: String
    public var sources: [Source]
    /// Files it found or made on the Mac, by name.
    public var files: [String]
    /// A Guide run's latest step (mode `.guide`).
    public var guide: GuideStep?
    public var macID: String
    public var modified: Date

    public var syncID: String { id.uuidString }

    public init(id: UUID, conversation: UUID, state: State, stage: String? = nil, text: String = "",
                sources: [Source] = [], files: [String] = [], guide: GuideStep? = nil, macID: String, modified: Date = Date()) {
        self.id = id
        self.conversation = conversation
        self.state = state
        self.stage = stage
        self.text = text
        self.sources = sources
        self.files = files
        self.guide = guide
        self.macID = macID
        self.modified = modified
    }
}

/// Where a Guide run on the Mac is: the step it wants to take (or took), with a picture of the
/// screen that outlines what it's about to press.
public struct GuideStep: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case click, type, key, scroll, open, wait
        /// A question only you can answer; `say` is the question.
        case ask
        /// Your turn: sign in, a code, a payment, a permission prompt. `say` is what to do.
        case handoff
        case done, stopped, failed
        /// Making a folder, moving, copying, renaming or trashing files (`files` lists them).
        case files

        /// A kind from a newer Mac reads as a plain step instead of losing the whole reply.
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .wait
        }
    }

    /// 1 for the first step.
    public var number: Int
    public var kind: Kind
    /// For you, in a sentence: "Click Integrations at the top."
    public var say: String
    /// The control it's about to use.
    public var target: String?
    /// What it's about to type.
    public var typing: String?
    /// The files a file step acts on, by name.
    public var files: [String]?
    /// Deletes, buys, sends, signs out, can't be undone…: always asked, in red, after Face ID.
    public var risky: Bool
    /// Waiting for your answer. False while it works, or for a step it took on its own.
    public var awaiting: Bool
    /// Taken without asking, under "Do the Safe Steps".
    public var automatic: Bool
    /// The screen as a JPEG, the target outlined.
    public var image: Data?
    /// The app in front.
    public var app: String?
    /// The steps so far, one line each ("Clicked Users and Access").
    public var log: [String]

    public init(number: Int, kind: Kind, say: String, target: String? = nil, typing: String? = nil, files: [String]? = nil,
                risky: Bool = false, awaiting: Bool = false, automatic: Bool = false, image: Data? = nil, app: String? = nil,
                log: [String] = []) {
        self.number = number
        self.kind = kind
        self.say = say
        self.target = target
        self.typing = typing
        self.files = files
        self.risky = risky
        self.awaiting = awaiting
        self.automatic = automatic
        self.image = image
        self.app = app
        self.log = log
    }

    /// Ends the run: nothing more will come.
    public var isFinal: Bool { kind == .done || kind == .stopped || kind == .failed }
}

/// The phone's answer to a Guide step (`Command.guideAnswer`).
public struct GuideAnswer: Codable, Sendable, Equatable {
    public enum Decision: String, Codable, Sendable {
        /// Do this step.
        case approve
        /// Do this step, and the safe ones after it without asking.
        case approveSafe
        /// Don't do this one; work out another way.
        case skip
        /// You did it yourself (or finished a hand-off): look again and carry on.
        case didIt
        /// An answer to its question, or a correction ("no, the other account"): in `text`.
        case reply
        /// Do it, but at the spot they picked on the picture (in `point`).
        case here
        case stop
    }

    /// The run's request ID.
    public var run: UUID
    /// The step being answered, so a late answer can't approve a different step.
    public var step: Int
    public var decision: Decision
    public var text: String?
    /// For `here`: the spot on the step's picture, as fractions of its width and height (0–1).
    public var point: [Double]?

    public init(run: UUID, step: Int, decision: Decision, text: String? = nil, point: [Double]? = nil) {
        self.run = run
        self.step = step
        self.decision = decision
        self.text = text
        self.point = point
    }

    public var json: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    public static func from(_ json: String) -> GuideAnswer? { try? JSONDecoder().decode(GuideAnswer.self, from: Data(json.utf8)) }
}

/// A text or link from a Mac's clipboard history. Images and files stay on the Mac; anything a
/// password manager marks private never gets into the history at all.
public struct SyncClip: Syncable, Identifiable {
    public static let kind = SyncKind.clip

    public var id: UUID
    public var isLink: Bool
    /// Up to 20,000 characters (`truncated` says when there was more).
    public var text: String
    public var truncated: Bool
    public var date: Date
    public var pinned: Bool
    /// Where it was copied from ("Safari").
    public var app: String?
    public var macID: String
    public var modified: Date

    public var syncID: String { id.uuidString }

    public init(id: UUID, isLink: Bool, text: String, truncated: Bool = false, date: Date, pinned: Bool, app: String?,
                macID: String, modified: Date = Date()) {
        self.id = id
        self.isLink = isLink
        self.text = text
        self.truncated = truncated
        self.date = date
        self.pinned = pinned
        self.app = app
        self.macID = macID
        self.modified = modified
    }

    public func sameContent(as other: SyncClip) -> Bool {
        var other = other
        other.modified = modified
        return self == other
    }
}

/// A conversation from a Mac's chat window, to read on the phone (and carry on from there).
public struct SyncChat: Syncable, Identifiable {
    public static let kind = SyncKind.chat

    public struct Line: Codable, Sendable, Equatable, Hashable {
        public var user: Bool
        public var text: String
        public var sources: [SyncReply.Source]
        public init(user: Bool, text: String, sources: [SyncReply.Source] = []) {
            self.user = user
            self.text = text
            self.sources = sources
        }
    }

    public var id: UUID
    public var title: String
    public var updated: Date
    /// The conversation, each line up to 8,000 characters.
    public var lines: [Line]
    public var macID: String
    public var modified: Date

    public var syncID: String { id.uuidString }

    public init(id: UUID, title: String, updated: Date, lines: [Line], macID: String, modified: Date = Date()) {
        self.id = id
        self.title = title
        self.updated = updated
        self.lines = lines
        self.macID = macID
        self.modified = modified
    }

    public func sameContent(as other: SyncChat) -> Bool {
        var other = other
        other.modified = modified
        return self == other
    }
}

/// A call a Mac kept (Meeting Assistant), to read on the phone: the notes, the action items and
/// the transcript ("You:", "Them:" or the voice's name before each line). Read-only.
public struct SyncMeeting: Syncable, Identifiable {
    public static let kind = SyncKind.meeting

    public var id: UUID
    public var title: String
    /// The app the call was in (Zoom, FaceTime…), or "" for one in a room.
    public var app: String
    public var started: Date
    public var ended: Date
    /// Markdown, once written.
    public var notes: String?
    public var actions: [String]?
    public var attendees: [String]?
    /// Up to 150,000 characters (`truncated` when there was more).
    public var transcript: String
    public var truncated: Bool
    public var macID: String
    public var modified: Date

    public var syncID: String { id.uuidString }

    public init(id: UUID, title: String, app: String, started: Date, ended: Date, notes: String?, actions: [String]?,
                attendees: [String]?, transcript: String, truncated: Bool, macID: String, modified: Date = Date()) {
        self.id = id
        self.title = title
        self.app = app
        self.started = started
        self.ended = ended
        self.notes = notes
        self.actions = actions
        self.attendees = attendees
        self.transcript = transcript
        self.truncated = truncated
        self.macID = macID
        self.modified = modified
    }

    public func sameContent(as other: SyncMeeting) -> Bool {
        var other = other
        other.modified = modified
        return self == other
    }
}

/// A file on its way to the other device's Shelf: a Mac's Send to iPhone, the phone's Send to Mac.
/// Its bytes travel in `parts` SyncDropParts, each in the record's encrypted payload (so the file
/// is end-to-end encrypted like everything else, and no new record type is needed). The receiver
/// deletes it all once the file is put together; the sender, if nobody has after a day.
public struct SyncDrop: Syncable, Identifiable {
    public static let kind = SyncKind.drop
    /// Raw bytes per part: under CloudKit's 1 MB record once base64'd into the JSON payload.
    public static let partSize = 560_000
    /// Bigger files go by AirDrop or LocalSend.
    public static let maxSize = 40_000_000

    public var id: UUID
    public var name: String
    public var size: Int
    public var parts: Int
    /// To a Mac's Shelf (from the phone), or to the phone (from a Mac).
    public var toMac: Bool
    /// The Mac it came from, or is for (nil: any of them).
    public var macID: String?
    public var created: Date
    public var modified: Date

    public var syncID: String { id.uuidString }

    public init(id: UUID = UUID(), name: String, size: Int, toMac: Bool, macID: String?, created: Date = Date(), modified: Date = Date()) {
        self.id = id
        self.name = name
        self.size = size
        self.parts = max(1, (size + Self.partSize - 1) / Self.partSize)
        self.toMac = toMac
        self.macID = macID
        self.created = created
        self.modified = modified
    }

    public func partID(_ index: Int) -> String { "\(id.uuidString)-\(index)" }
    public var partIDs: [SyncItemID] { (0..<parts).map { SyncItemID(.dropPart, partID($0)) } }
}

/// One piece of a SyncDrop's file.
public struct SyncDropPart: Syncable {
    public static let kind = SyncKind.dropPart

    public var drop: UUID
    public var index: Int
    public var data: Data
    public var modified: Date

    public var syncID: String { "\(drop.uuidString)-\(index)" }

    public init(drop: UUID, index: Int, data: Data, modified: Date = Date()) {
        self.drop = drop
        self.index = index
        self.data = data
        self.modified = modified
    }

    /// Part `index` of the file at `url`, read from disk when it's sent.
    public static func read(_ url: URL, drop: UUID, index: Int) -> SyncDropPart? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: UInt64(index * SyncDrop.partSize))
        guard let data = try? handle.read(upToCount: SyncDrop.partSize) else { return nil }
        return SyncDropPart(drop: drop, index: index, data: data)
    }
}

/// Puts a drop's file together as its parts arrive, in a folder of its own per drop.
public struct DropAssembler: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    private func dir(_ drop: UUID) -> URL { folder.appendingPathComponent(drop.uuidString, isDirectory: true) }

    /// Keeps a part on disk until the rest are here.
    public func store(_ part: SyncDropPart) {
        let dir = dir(part.drop)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? part.data.write(to: dir.appendingPathComponent("part-\(part.index)"), options: .atomic)
    }

    /// The finished file, in `destination` under the drop's name (numbered if the name's taken),
    /// once every part is here; nil until then.
    public func finish(_ drop: SyncDrop, into destination: URL) -> URL? {
        let dir = dir(drop.id)
        let parts = (0..<drop.parts).map { dir.appendingPathComponent("part-\($0)") }
        guard parts.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let safe = drop.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var target = destination.appendingPathComponent(safe.isEmpty ? "File" : safe)
        let base = target.deletingPathExtension().lastPathComponent, ext = target.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = destination.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        guard FileManager.default.createFile(atPath: target.path, contents: nil),
              let out = try? FileHandle(forWritingTo: target) else { return nil }
        defer { try? out.close() }
        for part in parts {
            guard let data = try? Data(contentsOf: part) else { return nil }
            out.write(data)
        }
        try? FileManager.default.removeItem(at: dir)
        return target
    }

    public func discard(_ drop: UUID) { try? FileManager.default.removeItem(at: dir(drop)) }
}

/// What came in from another device, for the app to apply to its own store.
public enum SyncChange: Sendable {
    case task(SyncTask)
    case note(SyncNote)
    case agent(SyncAgent)
    case mac(SyncMac)
    case request(SyncRequest)
    case reply(SyncReply)
    case clip(SyncClip)
    case chat(SyncChat)
    case meeting(SyncMeeting)
    case drop(SyncDrop)
    case dropPart(SyncDropPart)
    case deleted(SyncKind, id: String)

    init(_ value: any Syncable) {
        switch value {
        case let task as SyncTask: self = .task(task)
        case let note as SyncNote: self = .note(note)
        case let agent as SyncAgent: self = .agent(agent)
        case let mac as SyncMac: self = .mac(mac)
        case let request as SyncRequest: self = .request(request)
        case let reply as SyncReply: self = .reply(reply)
        case let clip as SyncClip: self = .clip(clip)
        case let chat as SyncChat: self = .chat(chat)
        case let meeting as SyncMeeting: self = .meeting(meeting)
        case let drop as SyncDrop: self = .drop(drop)
        case let part as SyncDropPart: self = .dropPart(part)
        default: preconditionFailure("SyncChange doesn't know \(type(of: value))")
        }
    }
}

extension SyncKind {
    /// The Swift type each kind decodes to.
    var type: any Syncable.Type {
        switch self {
        case .task: SyncTask.self
        case .note: SyncNote.self
        case .agent: SyncAgent.self
        case .mac: SyncMac.self
        case .request: SyncRequest.self
        case .reply: SyncReply.self
        case .clip: SyncClip.self
        case .chat: SyncChat.self
        case .meeting: SyncMeeting.self
        case .drop: SyncDrop.self
        case .dropPart: SyncDropPart.self
        }
    }
}
