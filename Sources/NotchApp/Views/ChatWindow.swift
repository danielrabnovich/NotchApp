import AppKit
import Combine
import NotchKit
import SwiftUI
import UniformTypeIdentifiers

/// A Search answer opened as a chat (see `ChatStore`): a small glass window under the notch that
/// stays up while you work, to keep asking about the answer. Esc or ⌘W closes it.
@MainActor
final class ChatWindow {
    static let shared = ChatWindow()

    private var panel: ChatPanel?

    var isOpen: Bool { panel?.isShowing ?? false }

    /// Carries a Search answer on as a chat and shows it; the notch closes so the window has the keys.
    func open(from job: AssistantStore.Job) {
        ChatStore.shared.start(from: job)
        NotchPresenter.shared.primary?.close()
        show()
    }

    /// A new chat with files ready to ask about.
    func open(with files: [URL]) {
        ChatStore.shared.newChat()
        ChatStore.shared.attach(files)
        NotchPresenter.shared.primary?.close()
        show()
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible { place(panel) }
        ChatStore.shared.hidden = false
        panel.showOverApps()
    }

    /// The chat shortcut: a fresh conversation to type into, or, with the window in front, away.
    func toggleNewChat() {
        if let panel, panel.isShowing, panel.isKeyWindow { return close() }
        ChatStore.shared.newChat()
        NotchPresenter.shared.primary?.close()
        show()
    }

    func close() {
        ChatStore.shared.stop()
        ChatStore.shared.browsing = false
        ChatStore.shared.hidden = true
        SearchSuggestions.chat.clear()
        panel?.closeOverApps()
    }

    private func makePanel() -> ChatPanel {
        let panel = ChatPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 540))
        let host = NSHostingView(rootView: ChatView()
            .environmentObject(ChatStore.shared)
            .notchEnvironment())
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    /// Centred under the notch, on the screen that has it, starting below the furthest the open
    /// notch reaches (Search with results), so opening it again never covers the chat. Shorter if
    /// the screen needs it.
    private func place(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let notch = NotchPresenter.shared.primary?.maxOpenSize.height ?? 300
        let top = min(area.maxY, screen.frame.maxY - notch - 12)
        var frame = panel.frame
        frame.size.height = max(panel.contentMinSize.height, min(540, top - area.minY - 12))
        frame.origin = NSPoint(x: area.midX - frame.width / 2, y: top - frame.height)
        panel.setFrame(frame, display: false)
    }
}

/// Borderless, so the glass is the whole window; still takes the keyboard, moves by its background
/// and resizes from its edges.
private final class ChatPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = NSSize(width: 360, height: 320)
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        // Esc in the list of chats goes back to the conversation first, and out of an edit.
        if ChatStore.shared.browsing { return ChatStore.shared.browsing = false }
        if ChatStore.shared.editing != nil { return ChatStore.shared.cancelEdit() }
        // And what's come up over the field goes before the window does.
        if SearchSuggestions.chat.isUp { return SearchSuggestions.chat.clear() }
        ChatWindow.shared.close()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers == "w" {
            ChatWindow.shared.close()
            return true
        }
        if mods == .command, event.charactersIgnoringModifiers == "n" {
            ChatStore.shared.newChat()
            return true
        }
        // A copied file or picture goes with the message; words are the field's to paste.
        if mods == .command, event.charactersIgnoringModifiers == "v", !ChatStore.shared.browsing {
            let files = ChatPaste.files()
            if !files.isEmpty {
                ChatStore.shared.attach(files)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Drags the window from wherever nothing else takes the click. `isMovableByWindowBackground`
/// alone is unreliable under SwiftUI, which claims many clicks for itself, so the header moves
/// the window explicitly. Works on the first click, even while another app is in front.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

/// iMessage's blue, for what you sent and the send button.
let messageBlue = Color(red: 0.04, green: 0.52, blue: 1.0)
/// The same blue, a touch lighter at the top, as Messages' bubbles catch the light.
let messageGradient = LinearGradient(colors: [Color(red: 0.2, green: 0.62, blue: 1.0), messageBlue],
                                             startPoint: .top, endPoint: .bottom)

/// What it's doing, with a soft highlight sweeping across the words, as Apple Intelligence's do.
private struct SweepText: View {
    let text: String

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            // Across and back off the far edge every 1.8 s, the band a third of the width.
            let x = (t.truncatingRemainder(dividingBy: 1.8) / 1.8) * 1.8 - 0.4
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .overlay {
                    Text(text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.95))
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                                           startPoint: UnitPoint(x: x - 0.2, y: 0.5), endPoint: UnitPoint(x: x + 0.2, y: 0.5))
                        }
                }
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: text)
        }
    }
}

/// A thin arc chasing round the stop button while a reply comes in.
private struct StopRing: View {
    @State private var turn = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .padding(1)
            .rotationEffect(.degrees(turn ? 360 : 0))
            .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turn = true } }
    }
}

/// A source's capsule, brighter under the pointer.
private struct ChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Chip(configuration: configuration) }

    private struct Chip: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.75))
                .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.18 : hovering ? 0.13 : 0.07)))
                .overlay(Capsule().strokeBorder(.white.opacity(hovering ? 0.14 : 0.06), lineWidth: 0.5))
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct ChatView: View {
    @EnvironmentObject private var chat: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @State private var draft = ""
    @FocusState private var focused: Bool
    /// Files being dragged over the window.
    @State private var dropping = false
    /// What was in the field before a message was edited there.
    @State private var stashed = ""
    /// Keeping up with the end of the conversation: until you scroll up to read, and again once you're back.
    @State private var following = true
    @State private var measured = ChatScroll()
    /// The answer just copied from the card over the field.
    @State private var copied: String?

    init(draft: String = "") { _draft = State(initialValue: draft) }

    // One geometry, so the corners nest: the send button sits `inset` inside the field, and the
    // field `gutter` inside the window, each corner's radius the inner one's plus the gap.
    private let button: CGFloat = 26
    private let inset: CGFloat = 4
    private let gutter: CGFloat = 10
    private var fieldRadius: CGFloat { button / 2 + inset }
    private var radius: CGFloat { fieldRadius + gutter }

    var body: some View {
        VStack(spacing: 0) {
            header
            if chat.browsing {
                ChatHistoryList(gutter: gutter, fieldRadius: fieldRadius)
            } else {
                if chat.messages.isEmpty { empty } else { messages }
                input
                    // Over the conversation rather than in it, so nothing moves as it comes and goes.
                    .overlay(alignment: .top) { offers.alignmentGuide(.top) { $0[.bottom] } }
            }
        }
        .background(TrayGlass(look: DynamicGlass.Look(amount: settings.glassAmount), glass: settings.usesGlass, radius: radius, minShade: 0.93))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
        // Files dropped anywhere on the chat go with the next message.
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: radius, style: .circular)
                    .strokeBorder(messageBlue.opacity(0.8), lineWidth: 2)
                    .background(RoundedRectangle(cornerRadius: radius, style: .circular).fill(messageBlue.opacity(0.08)))
                    .overlay {
                        Label("Add to the chat", systemImage: "paperclip")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                            .background(Capsule().fill(.black.opacity(0.55)))
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropping)
        .onDrop(of: [.fileURL, .image], isTargeted: $dropping) { providers in
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in chat.attach([url]) }
                    }
                } else {
                    // A picture dragged out of a page or an app, with no file of its own.
                    _ = provider.loadDataRepresentation(for: .image) { data, _ in
                        guard let url = data.flatMap(ChatPaste.file) else { return }
                        Task { @MainActor in chat.attach([url]) }
                    }
                }
            }
            return true
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true; offer() }
        // A new or reopened conversation: the keys go straight to the field.
        .onChange(of: chat.title) { _, _ in focused = true }
        // A file dropped on the field itself, or its path pasted, types the path: it's the file that's meant.
        .onChange(of: draft) { old, new in
            if new.count - old.count > 3, let found = ChatStore.lift(new) {
                draft = found.words
                chat.attach(found.files)
                return
            }
            // What's in the app behind, for what could be done there.
            if old.isEmpty, !new.isEmpty { AppActions.shared.prepare() }
            offer()
        }
        .onChange(of: takesOffers) { _, _ in offer() }
        // Done or given up: what was being typed before comes back.
        .onChange(of: chat.editing) { _, editing in if editing == nil { draft = stashed; stashed = "" } }
        .onChange(of: chat.browsing) { _, browsing in if !browsing { Task { focused = true } } }
    }

    /// The buttons line up with the field's edges below; the title is centred on the window,
    /// whatever the buttons on either side add up to.
    private var header: some View {
        HStack(spacing: 2) {
            historyButton
            Spacer(minLength: 0)
            Button { chat.newChat(); focused = true } label: { Image(systemName: "square.and.pencil").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(NotchIconButtonStyle(size: button))
                .named("New chat (⌘N)")
                .disabled(chat.messages.isEmpty && !chat.browsing)
            Button { ChatWindow.shared.close() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(NotchIconButtonStyle(size: button))
                .named("Close (Esc)")
        }
        .overlay {
            Text(chat.browsing ? "Chats" : chat.title.isEmpty ? "New Chat" : ChatStore.titleLine(chat.title))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(chat.title.isEmpty && !chat.browsing ? 0.5 : 0.85))
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.2), value: chat.title)
                .padding(.horizontal, button * 2 + 8)
                .allowsHitTesting(false)
        }
        .foregroundStyle(.white.opacity(0.7))
        .padding(.horizontal, gutter)
        .padding(.top, gutter)
        .padding(.bottom, 6)
        // The whole strip moves the window, between and around the buttons, title included.
        .background(WindowDragArea())
    }

    /// Earlier conversations, in place of this one until one is picked.
    private var historyButton: some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { chat.browsing.toggle() } } label: {
            Image(systemName: chat.browsing ? "chevron.left" : "clock.arrow.circlepath")
                .font(.system(size: 11, weight: chat.browsing ? .bold : .medium))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(NotchIconButtonStyle(size: button))
        .named(chat.browsing ? "Back (Esc)" : "Earlier chats")
    }

    private var empty: some View {
        ChatWelcome { example in
            draft = example
            focused = true
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // Not lazy: a lazy stack only guesses at the height of rows off screen, and keeping to
                // the end (or to your place) goes by the real one.
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(chat.messages) { message in
                        MessageRow(message: message, isLast: message.id == chat.messages.last?.id, edit: { edit(message) })
                            .opacity(fades(message) ? 0.35 : 1)
                            .id(message.id)
                            .transition(.asymmetric(insertion: .offset(y: 10).combined(with: .opacity), removal: .opacity))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                // Your messages end where the send button does.
                .padding(.horizontal, gutter + inset)
                .padding(.top, 14)
                .padding(.bottom, 16)
                .animation(.spring(response: 0.38, dampingFraction: 0.86), value: chat.messages.count)
                .background(GeometryReader { content in
                    Color.clear.onChange(of: content.frame(in: .named(ChatScroll.space)), initial: true) { _, frame in
                        scrolled(frame, proxy)
                    }
                })
            }
            .coordinateSpace(name: ChatScroll.space)
            .background(GeometryReader { view in
                // The field got taller, or the window was resized.
                Color.clear.onChange(of: view.size.height, initial: true) { _, height in
                    measured.view = height
                    if following { keepToEnd(proxy) }
                }
            })
            // Messages melt away under the header and the field rather than being cut off.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                }
            }
            // Something sent, or a reply starting: to the end, wherever you were.
            .onChange(of: chat.messages.last?.id) { _, _ in
                following = true
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: chat.messages.last?.text) { _, _ in if following { proxy.scrollTo("end", anchor: .bottom) } }
            .overlay(alignment: .bottom) {
                if !following {
                    Button {
                        following = true
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("end", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color(white: 0.2)))
                            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .named("To the latest")
                    .padding(.bottom, 8)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.15), value: following)
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    /// Follows the scrolling: moving back up is always your doing (a reply grows downwards), so that
    /// alone stops it keeping up, and reaching the end again starts it.
    private func scrolled(_ now: CGRect, _ proxy: ScrollViewProxy) {
        let before = measured.content
        measured.content = now
        guard let before, measured.view > 0 else { return }
        if now.maxY - measured.view < 40 {
            if !following { DispatchQueue.main.async { following = true } }
        } else if now.minY > before.minY + 0.5 {
            if following { DispatchQueue.main.async { following = false } }
        } else if following, now.height > before.height + 0.5 {
            keepToEnd(proxy)
        }
    }

    private func keepToEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { if following { proxy.scrollTo("end", anchor: .bottom) } }
    }

    /// While a message is written again, it and what it replaces step back.
    private func fades(_ message: ChatStore.Message) -> Bool {
        guard let editing = chat.editing, let from = chat.messages.firstIndex(where: { $0.id == editing }),
              let i = chat.messages.firstIndex(where: { $0.id == message.id }) else { return false }
        return i >= from
    }

    private func edit(_ message: ChatStore.Message) {
        guard !chat.isRunning else { return }
        if chat.editing == nil { stashed = draft }
        chat.edit(message)
        draft = message.text
        focused = true
    }

    /// Something to send: words, or files on their own.
    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.attachments.isEmpty || !chat.reading.isEmpty
    }

    // MARK: - What comes up as you type

    /// Words on their own, for a new message: what Search would offer for them comes up over the field.
    private var takesOffers: Bool { chat.editing == nil && chat.attachments.isEmpty && chat.reading.isEmpty && !chat.browsing }

    /// The last thing said before what's being typed.
    private var after: String? { chat.messages.last { !$0.text.isEmpty }?.text }

    private func offer() {
        if let name = emojiName { EmojiPicker.shared.update(name) }
        guard takesOffers, emojiName == nil, draft.count <= 120, !draft.contains(where: \.isNewline) else { return SearchSuggestions.chat.clear() }
        SearchSuggestions.chat.update(draft, after: after)
    }

    /// The start of an emoji's name at the end of the message: ":" and two letters, so "at 5:30" and ":)" aren't.
    private var emojiName: String? { Self.emojiName(draft) }

    static func emojiName(_ draft: String) -> String? {
        guard let colon = draft.lastIndex(of: ":"), colon == draft.startIndex || draft[draft.index(before: colon)].isWhitespace else { return nil }
        let name = draft[draft.index(after: colon)...]
        return name.count >= 2 && name.count <= 24 && name.allSatisfy { $0.isLetter || $0 == "_" } ? String(name) : nil
    }

    private func put(_ emoji: Emoji) {
        guard let colon = draft.lastIndex(of: ":") else { return }
        draft = draft[..<colon] + EmojiPicker.shared.take(emoji) + " "
        focused = true
    }

    @ViewBuilder private var offers: some View {
        if let name = emojiName, !chat.browsing {
            ChatEmoji(name: name, pick: put).padding(.horizontal, gutter)
        } else {
            ChatOffers(copied: copied, perform: pick).padding(.horizontal, gutter)
        }
    }

    /// Does a row, as Search would; what it did is the reply. Every kind is answered for here, so a new
    /// one in Search doesn't build until it does something in a chat too.
    private func pick(_ row: Suggestion) {
        let offers = SearchSuggestions.chat
        func say(_ way: ChatStore.Message.Way) {
            guard !chat.isRunning else { return }
            let text = offers.currentQuery
            draft = ""
            chat.send(text, way)
        }
        switch row {
        case .answer where offers.items.first == row && offers.card?.again == true: offers.throwAgain()
        case .answer(let answer):
            offers.copy(answer)
            copied = answer.title
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copied == answer.title { copied = nil } }
        case .app(let app):
            offers.open(app)
            draft = ""
        case .file(let url):
            NSWorkspace.shared.open(url)
            draft = ""
        case .command(let command):
            if case .template(let prefix) = command.action { draft = prefix } else { say(.command(command)) }
        case .search: say(.search)
        case .doInApp: say(.inApp)
        // Sending is how these are done here.
        case .plan, .send, .followUp: say(.typed)
        }
    }

    /// The arrows go up into the rows from a message on one line, and back down out of them.
    private func move(_ delta: Int) -> Bool {
        if emojiName != nil {
            EmojiPicker.shared.move(delta * EmojiPicker.shared.columns)
            return true
        }
        let offers = SearchSuggestions.chat
        guard !offers.items.isEmpty, draft.count <= 60, delta < 0 || offers.selected >= 0 else { return false }
        offers.move(delta)
        return true
    }

    /// Messages' field: a rounded box with the round blue send button inside it, at the bottom
    /// right. One line tall, the button sits centred, the same gap above, below and beside it.
    private var input: some View {
        let shape = RoundedRectangle(cornerRadius: fieldRadius, style: .circular)
        return VStack(alignment: .leading, spacing: 6) {
            if let notice = chat.notice { noticeLine(notice) { chat.notice = nil } }
            // Before it's sent, while there's still a choice.
            if chat.blind {
                noticeLine("\(AppSettings.describe(chat.nextModel, settings: settings)) can't see pictures. Pick a model below that can, such as Claude, or it only gets your words.")
            }
            if chat.editing != nil { editingLine }
            // The model the next reply uses.
            ChatModelMenu().padding(.horizontal, inset)
            field(shape)
        }
        .animation(.easeOut(duration: 0.18), value: chat.notice)
        .animation(.easeOut(duration: 0.18), value: chat.blind)
        .animation(.easeOut(duration: 0.18), value: chat.editing)
        .padding([.horizontal, .bottom], gutter)
        .padding(.top, 6)
    }

    /// Said plainly, above the field, until the next file or message.
    private func noticeLine(_ text: String, dismiss: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(.orange)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(NotchIconButtonStyle(size: 16))
                    .foregroundStyle(.white.opacity(0.5))
                    .named("Dismiss")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.18), lineWidth: 0.5))
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var editingLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(messageBlue)
            Text("Editing your message. Sending replaces it and what came after.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Cancel") { chat.cancelEdit() }
                .buttonStyle(NotchPillButtonStyle(height: 20))
                .help("Keep it as it was (Esc)")
        }
        .padding(.leading, inset + 2)
        .transition(.opacity)
    }

    private func field(_ shape: RoundedRectangle) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !chat.attachments.isEmpty || !chat.reading.isEmpty {
                AttachmentTray(attachments: chat.attachments, reading: chat.reading, radius: fieldRadius - 6) { chat.removeAttachment($0) }
                    // Its scrolled-off tiles are cut to the same corner.
                    .clipShape(RoundedRectangle(cornerRadius: fieldRadius - 6, style: .continuous))
                    .padding([.top, .horizontal], 6 - inset)
                    .transition(.opacity)
            }
            line
        }
        .padding(inset)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: chat.attachments.map(\.id))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: chat.reading)
        .background(shape.fill(LinearGradient(colors: [.white.opacity(0.09), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)))
        // Lit along the top edge like glass, and a faint blue ring while you're typing.
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(focused ? 0.24 : 0.16), .white.opacity(focused ? 0.1 : 0.05)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
        .background(shape.stroke(messageBlue.opacity(focused ? 0.35 : 0), lineWidth: 3).blur(radius: 3))
        .animation(.easeOut(duration: 0.18), value: focused)
    }

    private var placeholder: String {
        if !chat.attachments.isEmpty || !chat.reading.isEmpty { return "Ask about \(chat.attachments.count + chat.reading.count == 1 ? "it" : "them"), or just send" }
        return chat.messages.isEmpty ? "Ask, calculate, or type a command" : "Ask a follow-up, or add context"
    }

    private var line: some View {
        HStack(alignment: .bottom, spacing: 4) {
            Button(action: pickFiles) {
                Image(systemName: "paperclip").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(NotchIconButtonStyle(size: button))
            .foregroundStyle(.white.opacity(0.6))
            .accessibilityLabel("Add files")
            .help("Add files: text, code, PDFs or pictures (or drop them on the chat, or paste with ⌘V)")
            TextField(placeholder, text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit {
                    if emojiName != nil, let emoji = EmojiPicker.shared.current { return put(emoji) }
                    // A row that was gone up to, or a command typed out.
                    let offers = SearchSuggestions.chat
                    if let row = offers.current, offers.currentQuery == draft.trimmingCharacters(in: .whitespacesAndNewlines) { return pick(row) }
                    send()
                }
                // ↑ in an empty field: your last message again, as in Messages and Terminal.
                .onKeyPress(.upArrow) {
                    if move(-1) { return .handled }
                    guard draft.isEmpty, chat.editing == nil, !chat.isRunning,
                          let last = chat.messages.last(where: { $0.role == .user }) else { return .ignored }
                    edit(last)
                    return .handled
                }
                .onKeyPress(.downArrow) { move(1) ? .handled : .ignored }
                .onKeyPress(.leftArrow) { guard emojiName != nil else { return .ignored }; EmojiPicker.shared.move(-1); return .handled }
                .onKeyPress(.rightArrow) { guard emojiName != nil else { return .ignored }; EmojiPicker.shared.move(1); return .handled }
                .onKeyPress(.tab) { guard emojiName != nil else { return .ignored }; EmojiPicker.shared.cycleTone(); return .handled }
                // At least the button's height, its one line centred in it.
                .frame(minHeight: button, alignment: .leading)
            Group {
                if chat.isRunning {
                    Button { chat.stop() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: button, height: button)
                            .background(Circle().fill(.white.opacity(0.16)))
                            .overlay(StopRing())
                    }
                    .named("Stop")
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(canSend ? 1 : 0.45))
                            .frame(width: button, height: button)
                            .background {
                                Circle()
                                    .fill(canSend ? AnyShapeStyle(messageGradient) : AnyShapeStyle(.white.opacity(0.1)))
                                    .shadow(color: messageBlue.opacity(canSend ? 0.45 : 0), radius: 6, y: 1)
                            }
                            .overlay(Circle().strokeBorder(.white.opacity(canSend ? 0.22 : 0), lineWidth: 0.5))
                    }
                    .accessibilityLabel("Send")
                    .disabled(!canSend)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                    .animation(.easeOut(duration: 0.12), value: canSend)
                    .help("Send (↩) · ⌥↩ for a new line")
                }
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: chat.isRunning)
        }
    }

    /// The open panel, above the chat (which floats over other windows).
    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = "Add files to the chat: text, code, PDFs or pictures."
        panel.prompt = "Add"
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK else { return }
            chat.attach(panel.urls)
            focused = true
        }
    }

    private func send() {
        guard !chat.isRunning, canSend else { return }
        let text = draft
        draft = ""
        chat.send(text)
    }
}

/// What Search would show for what's being typed, over a chat's field. (On its own, so that it changing
/// draws nothing else again.)
private struct ChatOffers: View {
    @ObservedObject private var offers = SearchSuggestions.chat
    let copied: String?
    let perform: (Suggestion) -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            if offers.isUp {
                SuggestionList(items: offers.items, card: offers.card, selected: $offers.selected, copied: copied, inChat: true, perform: perform)
                    // As tall as its rows, whatever the field under it is.
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(SuggestionList.inset)
                    .overField(radius: SuggestionList.radius)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: offers.isUp)
    }
}

/// Emoji for a name being typed (":tad").
private struct ChatEmoji: View {
    let name: String
    let pick: (Emoji) -> Void
    @ObservedObject private var picker = EmojiPicker.shared

    var body: some View {
        // Nothing by that name: it's only words with a colon.
        if picker.query == name, !picker.flat.isEmpty {
            EmojiPickerView(picker: picker, pick: pick)
                .frame(height: 176)
                .overField(radius: EmojiPickerView.radius)
        }
    }
}

private extension View {
    /// Solid, as the conversation is behind it.
    func overField(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return notchSurface(shape)
            .background(shape.fill(Color(white: 0.09)).shadow(color: .black.opacity(0.45), radius: 14, y: 4))
    }
}

/// Where the conversation is scrolled to and the room it shows in, kept out of the view's state so
/// that scrolling redraws nothing.
private final class ChatScroll {
    static let space = "chat"
    var content: CGRect?
    var view: CGFloat = 0
}

struct MessageRow: View {
    let message: ChatStore.Message
    let isLast: Bool
    var edit: () -> Void = {}
    @State var hovering = false
    @EnvironmentObject private var chat: ChatStore
    @State private var copied = false

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                if !message.files.isEmpty || !message.unread.isEmpty {
                    SentFiles(files: message.sent, attachments: message.attachments, unread: message.unread)
                }
                if !message.text.isEmpty {
                    HStack(spacing: 4) {
                        Spacer(minLength: 8)
                        // In the room always left beside the bubble.
                        HStack(spacing: 0) {
                            copyButton
                            Button(action: edit) { Image(systemName: "pencil").font(.system(size: 10.5, weight: .medium)) }
                                .named("Edit and send again")
                                .disabled(chat.isRunning)
                        }
                        .buttonStyle(NotchIconButtonStyle(size: 22))
                        .foregroundStyle(.white.opacity(0.55))
                        .opacity(hovering ? 1 : 0)
                        bubble
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if let route = message.job?.route, message.job?.ranTitle == nil { origin(route) }
                switch message.state {
                case .running(let stage) where message.text.isEmpty:
                    HStack(spacing: 8) {
                        ThinkingRing(size: 16, speed: 0.9, disc: false)
                        SweepText(text: stage)
                    }
                    .padding(.vertical, 2)
                case .failed(ChatStore.Message.stopped) where message.text.isEmpty:
                    // Your doing, not a problem.
                    Text("Stopped").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.5))
                case .failed(let error) where message.text.isEmpty: failure(error)
                default:
                    if let job = message.job, ChatResult.shows(job) {
                        ChatResult(job: job, messageID: message.id)
                    } else {
                        AnswerText(text: message.text, accent: messageBlue, uniform: true, sources: message.sources.map(\.url))
                    }
                    // It broke off partway: what came is kept, and why it ends there is said.
                    if case .failed(let error) = message.state { failure(error) }
                }
                if !message.sources.isEmpty { sources }
                if !message.isRunning {
                    HStack(spacing: 6) {
                        // Under the newest reply; under the others when pointed at, their room kept.
                        if isLast || !message.text.isEmpty { actions.opacity(isLast || hovering ? 1 : 0) }
                        if let by = message.by { AnswererLabel(by: by) }
                    }
                }
            }
            // Words keep clear of the right edge, as Messages' do; a result's card uses the width.
            .padding(.trailing, message.job.map(ChatResult.shows) == true ? 0 : 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }

    private var bubble: some View {
        Text(message.text)
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(messageGradient)
                    .shadow(color: messageBlue.opacity(0.3), radius: 8, y: 2)
            }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .center), lineWidth: 0.5)
                .allowsHitTesting(false))
    }

    private func failure(_ error: String) -> some View {
        Label(error, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.7))
            .symbolRenderingMode(.multicolor)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.2), lineWidth: 0.5).allowsHitTesting(false))
    }

    /// Where a reply came from, in that route's colour.
    private func origin(_ route: AssistantStore.Route) -> some View {
        let (icon, text): (String, String) = switch route {
        case .web: ("globe", "Searched the web")
        case .files: ("doc.text.magnifyingglass", "Searched your Mac")
        case .weather: ("cloud.sun", "Forecast")
        case .calendar: ("calendar", "Your calendar")
        case .notes: ("note.text", "Your notes and tasks")
        case .screen: ("macwindow", "Looked at your screen")
        case .recall: ("clock.arrow.circlepath", "Recall")
        case .help: ("questionmark.circle", "NotchApp help")
        case .actions: ("sparkles", "Actions")
        case .write: ("character.bubble", "Written for you")
        case .app: ("wand.and.stars", "In the app in front")
        case .github: ("arrow.triangle.pull", "GitHub")
        case .deploys: ("triangle.fill", "Vercel")
        case .linear: ("circle.lefthalf.filled", "Linear")
        case .parts: ("cart", "Parts")
        }
        // A quiet chip: the route's colour on the icon, the words softer, so it labels the reply
        // without shouting over it.
        return HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(route.tint)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
        }
        .padding(.leading, 7)
        .padding(.trailing, 9)
        .frame(height: 20)
        .background(Capsule().fill(route.tint.opacity(0.12)))
        .overlay(Capsule().strokeBorder(route.tint.opacity(0.18), lineWidth: 0.5))
    }

    private var sources: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(message.sources.prefix(6).enumerated()), id: \.element.id) { i, source in
                    Button { NSWorkspace.shared.open(source.url) } label: {
                        HStack(spacing: 5) {
                            Favicon(host: source.host, size: 12) {
                                Text("\(i + 1)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                            }
                            Text(source.host).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                    }
                    .buttonStyle(ChipButtonStyle())
                    .help(source.title + "\n" + source.url.absoluteString)
                }
            }
        }
    }

    /// Under the newest reply: small icons, as Messages keeps its own out of the way.
    private var actions: some View {
        HStack(spacing: 2) {
            if !message.text.isEmpty { copyButton }
            if isLast {
                if case .failed = message.state {
                    // Nothing else to do here: said in words.
                    Button("Try Again") { chat.retry() }.buttonStyle(NotchPillButtonStyle(height: 22))
                } else {
                    Button { chat.retry() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                        .named("Try again")
                }
            }
        }
        .buttonStyle(NotchIconButtonStyle(size: 22))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.leading, message.text.isEmpty ? 0 : -5)
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.job?.card.map { $0.copy ?? $0.title } ?? message.text, forType: .string)
            Haptics.tap()
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10, weight: copied ? .bold : .regular))
                .foregroundStyle(copied ? AnyShapeStyle(Color.green) : AnyShapeStyle(.white.opacity(0.55)))
                .contentTransition(.symbolEffect(.replace))
        }
        .named("Copy")
    }
}

/// An empty chat: what it can do, one thing at a time. The symbol morphs from one to the next
/// and the line under it rolls over; clicking the example puts it in the field to send or edit.
private struct ChatWelcome: View {
    let tryExample: (String) -> Void

    private struct Ability {
        let icon: String
        let title: String
        let example: String
        let tint: Color
    }

    private static let abilities: [Ability] = [
        Ability(icon: "magnifyingglass", title: "Search the web, with sources", example: "What's new in the latest macOS?", tint: messageBlue),
        Ability(icon: "clock.arrow.circlepath", title: "Find what you saw before, with Recall", example: "What was that error in Terminal yesterday?", tint: .indigo),
        Ability(icon: "doc.text.magnifyingglass", title: "Find your files", example: "Find the invoice PDF from March", tint: .cyan),
        Ability(icon: "plusminus", title: "Work it out as you type", example: "22 × 300", tint: .mint),
        Ability(icon: "calendar", title: "Check your calendar", example: "What's on tomorrow afternoon?", tint: .red),
        Ability(icon: "cloud.sun", title: "Get the forecast", example: "Will it rain this weekend?", tint: .yellow),
        Ability(icon: "pencil.line", title: "Write it, reword it, translate it", example: "Make this friendlier: “Send me the file.”", tint: .orange),
        Ability(icon: "bolt", title: "Get things done", example: "Remind me to call Sam at 5", tint: .green),
        Ability(icon: "photo.on.rectangle", title: "Ask about a picture or a file", example: "Paste a screenshot with ⌘V, or drop a file here", tint: .pink),
        Ability(icon: "arrow.turn.down.right", title: "Carry on from Search", example: "Press ⌘↩ on any Search answer", tint: .purple),
        Ability(icon: "bubble.left.and.text.bubble.right", title: "Pick up an earlier chat", example: "They're under the clock, top left", tint: .teal),
    ]

    @State private var index = 0
    @State private var hovering = false
    private let timer = Timer.publish(every: 2.8, on: .main, in: .common).autoconnect()

    var body: some View {
        let ability = Self.abilities[index]
        // The last three are hints, not prompts to send.
        let sendable = index < Self.abilities.count - 3
        VStack(spacing: 14) {
            Image(systemName: ability.icon)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(ability.tint)
                .contentTransition(.symbolEffect(.replace.downUp))
                .frame(width: 58, height: 44)

            VStack(spacing: 5) {
                Text("Ask anything")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                // A new line each time, rolling up through a fixed slot that clips it.
                ZStack {
                    Text(ability.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .id(index)
                        .transition(Self.roll)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .clipped()
            }

            Button { if sendable { tryExample(ability.example) } } label: {
                // The capsule stays and eases to the new width; the words change in place.
                Text(sendable ? "Try “\(ability.example)”" : ability.example)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(hovering && sendable ? 0.85 : 0.5))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText())
                    .padding(.horizontal, 11)
                .frame(height: 24)
                .background(Capsule().fill(.white.opacity(hovering && sendable ? 0.12 : 0.06)))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(sendable ? "Put this in the field" : "")

            // Where in the cycle it is; a click jumps there.
            HStack(spacing: 5) {
                ForEach(Self.abilities.indices, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(i == index ? 0.7 : 0.18))
                        .frame(width: i == index ? 14 : 5, height: 5)
                        .contentShape(Rectangle().inset(by: -4))
                        .onTapGesture { show(i) }
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
        .padding(.horizontal, 24)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: index)
        // It holds still while the example is pointed at.
        .onReceive(timer) { _ in if !hovering { show((index + 1) % Self.abilities.count) } }
    }

    private static let roll = AnyTransition.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                         removal: .move(edge: .top).combined(with: .opacity))

    private func show(_ i: Int) { index = i }
}

/// A reply Search found by a route other than writing an answer: shown with Search's own views
/// (files, the forecast, the calendar, notes, Recall, actions to review), each in a card sized
/// for the chat.
private struct ChatResult: View {
    let job: AssistantStore.Job
    let messageID: UUID
    @EnvironmentObject private var chat: ChatStore
    @State private var excluded: Set<UUID> = []
    /// The Recall moment shown large; clicking another in the list shows that one.
    @State private var moment = 0

    /// Whether this job has something to show beyond words.
    static func shows(_ job: AssistantStore.Job) -> Bool {
        if job.ranTitle != nil || job.card != nil { return true }
        guard (job.answer ?? "").isEmpty else { return false }
        switch job.route {
        case .files?, .weather?, .calendar?, .notes?, .recall?, .actions?, .app?, .github?, .deploys?, .linear?, .parts?: return true
        // Words, with their sources.
        case .web?, .screen?, .help?, .write?, nil: return false
        }
    }

    var body: some View {
        if let card = job.card {
            CardReply(card: .drawn(card))
        } else if let ran = job.ranTitle {
            VStack(alignment: .leading, spacing: 8) {
                Label(ran, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .symbolRenderingMode(.multicolor)
                // Under the last thing done to it.
                if job.timer, !chat.hidden, chat.messages.last(where: { $0.job?.timer == true })?.id == messageID { TimerReply() }
            }
        } else {
            switch job.route {
            case .files?: files
            case .weather?: if let report = job.weather { card(height: 236) { WeatherCard(report: report, accent: messageBlue, stacked: true) } }
            case .calendar?: if let answer = job.calendar { card(height: 170) { CalendarResult(answer: answer) } }
            case .notes?: if let answer = job.notes { card(height: 170) { NotesResult(answer: answer) } }
            case .deploys?: if let answer = job.deploys { card(height: 230) { DeploysResults(answer: answer, selection: .constant(-1)) } }
            case .linear?: if let answer = job.linear { card(height: answer.issue == nil ? 230 : 190) { LinearResults(answer: answer, selection: .constant(-1), narrow: true) } }
            case .github?: if let answer = job.github { card(height: answer.pull == nil ? 230 : 170) { GitHubResults(answer: answer, selection: .constant(-1), narrow: true) } }
            case .recall?: if let answer = job.recall { recall(answer) }
            case .actions?: if let plan = job.plan { card(height: 190) { PlanView(plan: plan, excluded: $excluded, apply: apply, cancel: { chat.markRan(messageID, nil) }) } }
            case .app?: picks
            case .parts?:
                // There's one shop: an earlier list's reply says what it was.
                if chat.messages.last(where: { $0.job?.route == .parts })?.id == messageID { card(height: 250) { PartsResults() } }
                else { Text("An earlier parts list").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)) }
            case .web?, .screen?, .help?, .write?, nil: EmptyView()
            }
        }
    }

    private func card<Content: View>(height: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(10)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.05)))
    }

    @ViewBuilder private var files: some View {
        if job.files.isEmpty {
            Text("No files matched.").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
        } else {
            VStack(spacing: 0) {
                ForEach(job.files.prefix(8)) { hit in
                    FileRow(hit: hit) { QuickLookPreview.shared.show([hit.url]) }
                }
                if job.findingMore {
                    HStack(spacing: 6) {
                        ThinkingRing(size: 12, speed: 0.9, disc: false)
                        Text("Finding more").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.top, 4)
                }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.05)))
        }
    }

    /// Recall's own view, which puts its sentence (when a model wrote one) over the moments.
    private func recall(_ answer: RecallAnswer) -> some View {
        card(height: (answer.sentence?.isEmpty == false ? 50 : 0) + (answer.hits.count > 1 ? 268 : 120)) {
            RecallResults(answer: answer, selection: $moment, stacked: true)
        }
    }

    private var picks: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("In \(job.appName ?? "the app"):").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            ForEach(job.appPicks) { pick in
                Button { CommandCenter.shared.run([pick]) } label: {
                    Label(pick.title, systemImage: pick.icon).font(.system(size: 12.5))
                }
                .buttonStyle(NotchPillButtonStyle(height: 24))
            }
        }
    }

    /// The reviewed actions run, and the reply says so.
    private func apply(_ plan: CommandPlanner.Plan) {
        let chosen = plan.commands.filter { !excluded.contains($0.id) }
        guard !chosen.isEmpty else { return }
        CommandCenter.shared.run(chosen)
        chat.markRan(messageID, chosen.map(\.title).joined(separator: ", "))
    }
}

/// Search's card as a reply: clicking it copies the answer.
private struct CardReply: View {
    let card: LiveCard
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        LiveCardView(card: card, selected: hovering && card.copy != nil, key: false, copied: copied)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture {
                guard let answer = card.copy else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(answer, forType: .string)
                Haptics.tap()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            }
            .help(card.copy == nil ? "" : "Copy the answer")
    }
}

/// The timer that's going, in the reply that started it: it runs down there, and can be paused or stopped.
private struct TimerReply: View {
    @ObservedObject private var timer = TimerStore.shared

    var body: some View {
        if let card = LiveCards.running {
            LiveCardView(card: card, selected: false, key: false, copied: false)
            HStack(spacing: 6) {
                Button(timer.state == .paused ? "Resume" : "Pause") { if timer.state == .paused { timer.resume() } else { timer.pause() } }
                Button("Stop") { timer.reset() }
            }
            .buttonStyle(NotchPillButtonStyle(height: 22))
        }
    }
}

/// Under a reply: which model wrote it, the icon in the colour of where it ran (Settings › Models'
/// colours: green this Mac, orange a plan, blue a key).
private struct AnswererLabel: View {
    let by: Answerer

    var body: some View {
        let reach = by.local ? Reach.device : by.aiProvider.map(Reach.init) ?? .server
        HStack(spacing: 4) {
            Image(systemName: by.local ? "laptopcomputer" : "cloud")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(reach.tint.opacity(0.85))
            Text(by.name + (by.local ? " · this Mac" : ""))
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(by.local ? "Written on this Mac by \(by.name)" : "Written by \(by.name). \(by.aiProvider?.destination ?? "Sent to a server").")
    }
}

/// By the field: the model the next reply uses, and every model the chat can switch to.
/// Switching keeps the conversation; Search's own model (Settings › Models) stays as it is.
private struct ChatModelMenu: View {
    @EnvironmentObject private var chat: ChatStore
    @EnvironmentObject private var s: AppSettings
    @ObservedObject private var assistant = AssistantStore.shared
    @State private var claude = false
    @State private var codex = false
    @State private var hovering = false

    private var current: ToolModel { chat.nextModel }

    var body: some View {
        let local = s.runsOnThisMac(current.provider)
        let reach = local ? Reach.device : Reach(current.provider)
        Menu {
            Button { chat.use(nil) } label: {
                choiceLabel("Search's model · \(AppSettings.describe(s.route(for: .search), settings: s))", on: chat.pinned == nil)
            }
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.choices) { choice in
                        Button { chat.use(choice.model) } label: {
                            choiceLabel(choice.title, on: chat.pinned != nil && s.resolved(choice.model) == s.resolved(current))
                        }
                    }
                }
            }
            Divider()
            Button("Models Settings…") { SettingsRouter.shared.pane = .models; SettingsWindowController.shared.show() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: local ? "laptopcomputer" : "cloud")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(reach.tint)
                Text(Self.short(AppSettings.describe(current, settings: s)))
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(0.6)
            }
            .foregroundStyle(.white.opacity(hovering ? 0.85 : 0.6))
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(.white.opacity(hovering ? 0.12 : 0.06)))
            .overlay(Capsule().strokeBorder(.white.opacity(chat.pinned == nil ? 0.06 : 0.16), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help(chat.pinned == nil ? "Search's model answers. Pick another for this chat only." : "This chat's own model. Search keeps its own.")
        .task { await check() }
    }

    /// A long model name ("OpenRouter · anthropic/claude-…") kept to a chip's length.
    private static func short(_ name: String) -> String {
        name.count > 34 ? String(name.prefix(33)) + "…" : name
    }

    private var groups: [ChatModels.Group] {
        var available = ChatModels.Available()
        available.apple = AppleModel.isAvailable
        available.ollama = assistant.status == .notRunning ? [] : assistant.installed.map(\.name)
        available.claudeCode = claude
        available.codex = codex
        available.servers = AIProvider.allCases.filter { $0.isCloud && $0.cliTool == nil }.compactMap { provider in
            guard let config = CloudLLM.config(for: provider) else { return nil }
            return ChatModels.Server(provider: provider, model: config.model, local: s.runsOnThisMac(provider))
        }
        return ChatModels.groups(available) { AppSettings.describe($0, settings: s) }
    }

    private func choiceLabel(_ title: String, on: Bool) -> some View {
        Label { Text(title) } icon: { if on { Image(systemName: "checkmark") } }
    }

    private func check() async {
        assistant.refreshStatusIfStale()
        async let c = CLIAgent.availability(.claude)
        async let x = CLIAgent.availability(.codex)
        let (claudeState, codexState) = await (c, x)
        claude = claudeState.usable
        codex = codexState.usable
    }
}
