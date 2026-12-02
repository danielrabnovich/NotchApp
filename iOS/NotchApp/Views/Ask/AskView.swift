import NotchSync
import SwiftUI

/// Tell your Mac what to do: ask NotchApp's Search (answers with sources, files on the Mac, the
/// weather, "timer 25 min"), or hand a job to a Guide agent that works on the Mac and reports back.
struct AskView: View {
    @Environment(AskStore.self) private var asks
    @Environment(MacStore.self) private var macs
    @Environment(LibraryStore.self) private var library
    @State private var open: UUID?
    @State private var showAllChats = false
    @State private var showAllMeetings = false
    @State private var openMeeting: MeetingRef?

    /// A kept call to open (its own type, so its navigation doesn't mix with conversations').
    struct MeetingRef: Hashable, Identifiable { let id: UUID }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NP.sectionGap) {
                PageTitle("Ask", subtitle: macs.mac.map { "\($0.name) answers, through your iCloud" } ?? "Your Mac answers once NotchApp there is set up")

                Composer(conversation: nil) { open = $0 }

                let past = asks.conversations.filter { $0.id != AskStore.commands && library.chat($0.id) == nil }
                if !past.isEmpty {
                    TitledSection(header: Header("From this iPhone", detail: "\(past.count)")) {
                        RowGroup(data: past, inset: 64) { conversation in
                            Button {
                                Haptics.tap()
                                open = conversation.id
                            } label: { ConversationRow(conversation: conversation) }
                                .buttonStyle(.plain)
                                .contextMenu { ConversationMenu(conversation: conversation) }
                        }
                    }
                }
                if !library.chats.isEmpty {
                    let chats = showAllChats ? library.chats : Array(library.chats.prefix(5))
                    TitledSection(header: Header("Chats on your Mac",
                                                 detail: library.chats.count > 5 ? (showAllChats ? "Less" : "All \(library.chats.count)") : nil) {
                        withAnimation(.snappy) { showAllChats.toggle() }
                    }) {
                        RowGroup(data: chats, inset: 64) { chat in
                            Button {
                                Haptics.tap()
                                open = chat.id
                            } label: { MacChatRow(chat: chat) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if let answer = chat.lines.last(where: { !$0.user })?.text {
                                        Button("Copy Last Answer", systemImage: "doc.on.doc") {
                                            UIPasteboard.general.string = answer
                                            Haptics.success()
                                        }
                                    }
                                    Button("Carry On Here", systemImage: "arrowshape.turn.up.right") { open = chat.id }
                                }
                        }
                    }
                }
                if !library.meetings.isEmpty {
                    let meetings = showAllMeetings ? library.meetings : Array(library.meetings.prefix(3))
                    TitledSection(header: Header("Meetings on your Mac",
                                                 detail: library.meetings.count > 3 ? (showAllMeetings ? "Less" : "All \(library.meetings.count)") : nil) {
                        withAnimation(.snappy) { showAllMeetings.toggle() }
                    }) {
                        RowGroup(data: meetings, inset: 64) { meeting in
                            Button {
                                Haptics.tap()
                                openMeeting = MeetingRef(id: meeting.id)
                            } label: { MeetingRow(meeting: meeting) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if let notes = meeting.notes {
                                        Button("Copy Notes", systemImage: "doc.on.doc") {
                                            UIPasteboard.general.string = notes
                                            Haptics.success()
                                        }
                                    }
                                }
                        }
                    }
                }
                if past.isEmpty && library.chats.isEmpty {
                    TitledSection(header: Header("Try")) {
                        RowGroup(data: Self.examples) { example in
                            Button {
                                Haptics.send()
                                open = asks.send(example.text, mode: example.mode)
                            } label: {
                                TileRow(symbol: example.mode == .agent ? "person.fill.checkmark" : "magnifyingglass",
                                        color: example.mode == .agent ? AgentLook.color("claude") : Color.accentColor,
                                        title: example.text, tool: example.mode == .agent ? "claude" : nil) {
                                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, NP.side)
            .padding(.bottom, 32)
            .animation(.snappy, value: asks.conversations)
        }
        .background(NP.background)
        .scrollDismissesKeyboard(.immediately)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $open) { ThreadView(conversation: $0) }
        .navigationDestination(item: $openMeeting) { ref in
            if let meeting = library.meeting(ref.id) { MeetingView(meeting: meeting) }
        }
        .onChange(of: Router.shared.conversation, initial: true) { _, id in
            guard let id else { return }
            open = id
            Router.shared.conversation = nil
        }
        .onAppear {
            #if DEBUG
            if Demo.open == "thread" { open = asks.conversations.last?.id }
            if Demo.open == "chat" { open = library.chats.last?.id }
            if Demo.open == "meeting" { openMeeting = library.meetings.first.map { MeetingRef(id: $0.id) } }
            if Demo.open?.hasPrefix("guide") == true {
                open = asks.conversations.first { $0.exchanges.first?.request.mode == .guide }?.id
            }
            #endif
        }
    }

    private struct Example: Identifiable {
        let text: String
        let mode: SyncRequest.Mode
        var id: String { text }
    }

    /// What NotchApp on the Mac answers well: its files, its calendar, the web, and agents' jobs.
    private static let examples: [Example] = [
        Example(text: "PDFs I downloaded this week", mode: .ask),
        Example(text: "What's on my calendar tomorrow?", mode: .ask),
        Example(text: "Compare the two cheapest flights to Lisbon in March and write it up", mode: .agent),
    ]
}

private struct MacChatRow: View {
    let chat: SyncChat

    var body: some View {
        TileRow(symbol: "bubble.left.and.text.bubble.right.fill", color: NP.chat,
                title: chat.title.isEmpty ? "Chat" : chat.title,
                subtitle: plain(chat.lines.last(where: { !$0.user })?.text ?? "")) {
            Text(chat.updated, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                .font(.caption).foregroundStyle(.tertiary)
        }
    }
}

private struct ConversationRow: View {
    let conversation: AskStore.Conversation

    var body: some View {
        let mode = conversation.exchanges.first?.request.mode
        let agent = mode == .agent
        TileRow(symbol: mode == .guide ? "cursorarrow.click.2" : agent ? "person.fill.checkmark" : "magnifyingglass",
                color: mode == .guide ? NP.guide : agent ? AgentLook.color("claude") : Color.accentColor,
                title: conversation.title, subtitle: subtitle, tool: agent ? "claude" : nil) {
            if conversation.exchanges.last?.reply?.guide?.awaiting == true {
                // A Guide step waiting for you.
                Circle().fill(NP.guide).frame(width: 10, height: 10)
                    .accessibilityLabel("Needs your OK")
            } else if conversation.isWorking {
                ProgressView().controlSize(.small)
            } else if conversation.exchanges.last?.reply?.state == .failed {
                Image(systemName: "exclamationmark.circle").foregroundStyle(NP.now)
            } else {
                Text(conversation.updated, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var subtitle: String {
        guard let last = conversation.exchanges.last else { return "" }
        if let reply = last.reply {
            if let step = reply.guide, step.awaiting {
                return (step.kind == .handoff ? "Your turn: " : step.kind == .ask ? "Asks: " : "Needs your OK: ") + step.say
            }
            if reply.state == .working { return reply.stage ?? "Working…" }
            return plain(reply.text)
        }
        return "Waiting for your Mac…"
    }
}

private struct ConversationMenu: View {
    @Environment(AskStore.self) private var asks
    let conversation: AskStore.Conversation

    var body: some View {
        if let answer = conversation.exchanges.last?.reply?.text, !answer.isEmpty {
            Button("Copy Answer", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = answer
                Haptics.success()
            }
            ShareLink(item: answer) { Label("Share Answer", systemImage: "square.and.arrow.up") }
        }
        if let first = conversation.exchanges.first?.request, first.mode != .command {
            Button("Ask Again", systemImage: "arrow.clockwise") {
                Haptics.send()
                asks.send(first.text, mode: first.mode)
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {
            Haptics.remove()
            asks.delete(conversation.id)
        }
    }
}

/// Where you type. A new conversation chooses Ask, Agent or Recall; a thread continues as it began.
struct Composer: View {
    enum Mode: CaseIterable {
        case ask, agent, guide, recall
        var title: String {
            switch self {
            case .ask: "Ask"
            case .agent: "Agent"
            case .guide: "Guide"
            case .recall: "Recall"
            }
        }
        var symbol: String {
            switch self {
            case .ask: "magnifyingglass"
            case .agent: "person.fill.checkmark"
            case .guide: "cursorarrow.click.2"
            case .recall: "clock.arrow.circlepath"
            }
        }
    }

    @Environment(AskStore.self) private var asks
    let conversation: UUID?
    /// In a thread: Guide threads go on with Guide ("now move it to the Desktop"), the rest with Ask.
    var guideThread = false
    let sent: (UUID) -> Void
    @State private var text = ""
    @State private var mode: Mode = .ask
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if conversation == nil {
                GlassSlider(selection: $mode, options: Mode.allCases) { Label($0.title, systemImage: $0.symbol) }
            }
            MessageField(placeholder: placeholder, text: $text, focus: $focused,
                         surface: conversation != nil ? .glass : .panel,
                         sendSymbol: (mode == .agent || mode == .guide) && conversation == nil ? "paperplane.fill" : "arrow.up",
                         idle: focused ? .init(symbol: "keyboard.chevron.compact.down", label: "Hide keyboard") { focused = false } : nil,
                         send: send)
                .transaction(value: mode) { $0.animation = nil }
            if conversation == nil, let note {
                Text(note).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(mode)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: mode)
        .animation(.snappy, value: focused)
        .animation(.snappy, value: canSend)
    }

    private var placeholder: String {
        if conversation != nil, guideThread { return "Ask Guide to do more…" }
        return switch mode {
        case .ask: conversation == nil ? "Ask your Mac anything" : "Ask a follow-up"
        case .agent: "A job: research, a summary, a file…"
        case .guide: "Something to do on your Mac…"
        case .recall: "What did you see? “the hotel I looked at”"
        }
    }

    private var note: String? {
        switch mode {
        case .ask: nil
        case .agent: "Runs on your Mac with Claude Code: it can search the web and write files in its own folder. Permission prompts stay on the Mac."
        case .guide: "Guide works on your Mac's screen a step at a time. Each step comes here with a picture and runs only when you OK it. Sign-ins and passwords stay yours. Needs Let iPhone use Guide on this Mac in its Settings."
        case .recall: "Your Mac searches what was on its screen and sends back what it found. The history itself stays on the Mac. Needs Let iPhone Search Recall in its Settings."
        }
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Haptics.send()
        let id: UUID
        switch conversation == nil ? mode : guideThread ? .guide : .ask {
        case .ask: id = asks.send(text, mode: .ask, in: conversation)
        case .agent: id = asks.send(text, mode: .agent, in: conversation)
        case .guide:
            GuideAlerts.ask()
            id = asks.send(text, mode: .guide, in: conversation)
        // Recall: Search on the Mac sends anything starting with "recall" there.
        case .recall: id = asks.send("recall " + text, mode: .ask, in: conversation)
        }
        self.text = ""
        sent(id)
    }
}

/// A segmented control as iOS 26 draws it (a solid knob that turns to Liquid Glass and swells
/// while it's dragged), with an icon beside each title, which the system's can't show. Tap a
/// segment or slide the knob along; it changes as the finger crosses into the next one.
struct GlassSlider<Value: Hashable, SegmentLabel: View>: View {
    @Binding var selection: Value
    let options: [Value]
    @ViewBuilder let label: (Value) -> SegmentLabel
    /// Where the knob's centre is while a finger holds it.
    @State private var drag: CGFloat?
    @Environment(\.colorScheme) private var scheme

    private let height: CGFloat = 44
    private let inset: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let segment = geo.size.width / CGFloat(max(options.count, 1))
            let index = CGFloat(options.firstIndex(of: selection) ?? 0)
            let centre = drag ?? (index + 0.5) * segment
            let dragging = drag != nil
            ZStack(alignment: .leading) {
                Capsule().fill(Color(uiColor: .tertiarySystemFill))
                knob(dragging: dragging)
                    .frame(width: segment - inset * 2, height: height - inset * 2)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(x: centre - segment / 2 + inset)
                HStack(spacing: 0) {
                    ForEach(options, id: \.self) { option in
                        label(option)
                            .font(.subheadline.weight(.semibold))
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                            .foregroundStyle(option == selection ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(.capsule)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        // A finger that starts away from the knob is a tap: it waits for the lift.
                        let start = value.startLocation.x
                        let onKnob = abs(start - (index + 0.5) * segment) < segment / 2
                        guard onKnob || drag != nil, abs(value.translation.width) > 2 || drag != nil else { return }
                        let x = min(max(value.location.x, segment / 2), geo.size.width - segment / 2)
                        if drag == nil {
                            withAnimation(.spring(duration: 0.25, bounce: 0.3)) { drag = x }
                        } else {
                            drag = x
                        }
                        choose(at: x, segment: segment, animated: false)
                    }
                    .onEnded { value in
                        let x = drag ?? value.location.x
                        choose(at: x, segment: segment, animated: true)
                        withAnimation(.spring(duration: 0.3, bounce: 0.25)) { drag = nil }
                    }
            )
        }
        .frame(height: height)
        .accessibilityRepresentation {
            Picker("Mode", selection: $selection) {
                ForEach(options, id: \.self) { label($0).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private func knob(dragging: Bool) -> some View {
        if dragging {
            Capsule().fill(.clear).glassEffect(.regular.interactive(), in: .capsule)
        } else {
            Capsule()
                .fill(scheme == .dark ? Color(white: 0.36) : .white)
                .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 6, y: 2)
        }
    }

    private func choose(at x: CGFloat, segment: CGFloat, animated: Bool) {
        let i = min(max(Int(x / segment), 0), options.count - 1)
        guard options[i] != selection else { return }
        Haptics.select()
        if animated {
            withAnimation(.spring(duration: 0.3, bounce: 0.2)) { selection = options[i] }
        } else {
            // Mid-drag the knob follows the finger: the page's own animations mustn't drag it back.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { selection = options[i] }
        }
    }
}

/// An answer as one plain line, for previews: no Markdown marks, no citation numbers.
func plain(_ markdown: String) -> String {
    markdown
        .replacingOccurrences(of: #"\[(\d+(,\s?\d+)*)\]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: #"(\*\*|__|`|^#+\s*|\n#+\s*)"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "\n", with: " ")
        .trimmingCharacters(in: .whitespaces)
}
