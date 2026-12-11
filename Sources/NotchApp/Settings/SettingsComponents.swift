import NotchKit
import SwiftUI

/// A settings page: a header with the pane's icon, title and summary, then grouped sections.
/// An accessory, if given, stays put under the header while the sections scroll.
struct SettingsPage<Content: View, Accessory: View>: View {
    let pane: SettingsPane
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @EnvironmentObject private var s: AppSettings

    init(pane: SettingsPane, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.pane = pane
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        Form {
            // A feature that's off: what turns it on, rather than an empty page.
            if pane.switchHidesPage, let on = pane.enabled(s), !on.wrappedValue {
                Section {
                    VStack(spacing: 10) {
                        SettingsIcon(pane: pane, size: 44)
                            .saturation(0.2)
                            .opacity(0.7)
                        Text("\(pane.title) is off")
                            .font(.system(size: 15, weight: .semibold))
                        Text(pane.offDetail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                        Button("Turn On") { withAnimation(.snappy) { on.wrappedValue = true } }
                            .buttonStyle(.capsuleProminent)
                            .controlSize(.large)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                }
            } else {
                content
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        // One set of controls on every page: see SettingsControls.
        .toggleStyle(NotchSwitchStyle())
        .buttonStyle(.capsule)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PaneHeader(pane: pane)
                if Accessory.self != EmptyView.self {
                    accessory
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, 4)
                        .background(NotchControl.page.opacity(0.97))
                }
            }
        }
    }
}

extension SettingsPage where Accessory == EmptyView {
    init(pane: SettingsPane, @ViewBuilder content: () -> Content) {
        self.init(pane: pane, accessory: { EmptyView() }, content: content)
    }
}

/// The page's title, in a black notch hanging from the top edge of the page, like the Mac's own:
/// its icon and name inside, its shortcut keys in the left wing and its on/off switch in the
/// right, where Glances sit beside the real notch. What the page is for goes under it, small.
struct PaneHeader: View {
    let pane: SettingsPane
    @EnvironmentObject private var s: AppSettings

    private static let height: CGFloat = 34

    var body: some View {
        VStack(spacing: 7) {
            // The wings hug the notch, as Glances do; the two sides share the rest of the width
            // equally, so the notch stays centred whatever sits in them.
            HStack(spacing: 12) {
                // Each wing keeps its share of the width even when it has nothing in it.
                ZStack(alignment: .trailing) {
                    Color.clear.frame(height: 1)
                    PaneShortcuts(pane: pane)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                notch
                ZStack(alignment: .leading) {
                    Color.clear.frame(height: 1)
                    // The feature's master switch, where you look first.
                    if let on = pane.enabled(s) {
                        Toggle("", isOn: Binding(get: { on.wrappedValue }, set: { v in withAnimation(.snappy) { on.wrappedValue = v } }))
                            .toggleStyle(NotchSwitchStyle(bare: true))
                            .help(on.wrappedValue ? "Turn \(pane.title) off" : "Turn \(pane.title) on")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: Self.height, alignment: .top)
            Text(pane.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: 460)
                .padding(.horizontal, 24)
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(NotchControl.page.opacity(0.97))
    }

    private var notch: some View {
        HStack(spacing: 7) {
            SettingsIcon(pane: pane, size: 18)
            Text(pane.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 22)
        .frame(height: Self.height)
        .background(NotchShape(topRadius: 7, bottomRadius: 13, roundness: NotchShape.circle).fill(Color.black))
        // The flares reach out past the text, as the real notch's do past its corners.
        .padding(.horizontal, -7)
        .fixedSize()
    }
}

// MARK: - Sidebar

/// Raycast-style navigation: a search field that finds settings by what they do, the pages in
/// groups with on/off dots for features, and keyboard control (↑ ↓ ↩, ⌘F to search).
/// The sidebar's seven places. Notch, Features and Assistant fold open to their pages; the rest
/// are one page each.
enum SidebarSection: String, CaseIterable, Identifiable {
    case notch, glances, features, assistant, iphone, privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch: "Notch"
        case .glances: "Glances"
        case .features: "Features"
        case .assistant: "Assistant"
        case .iphone: "iPhone Link"
        case .privacy: "Privacy"
        }
    }

    var icon: String {
        switch self {
        case .notch: "rectangle.topthird.inset.filled"
        case .glances: "capsule.inset.filled"
        case .features: "square.grid.2x2"
        case .assistant: "sparkle"
        case .iphone: "iphone.gen3"
        case .privacy: "hand.raised"
        }
    }

    var panes: [SettingsPane] {
        switch self {
        case .notch: [.general, .appearance, .addOns, .shortcuts]
        case .glances: [.live]
        case .features: [.home, .shelf, .tasks, .timer, .controls, .stats, .tools, .agents, .developer, .hud, .battery, .mouse, .updates]
        case .assistant: [.assistant, .text, .guide, .recall, .models]
        case .iphone: [.iphone]
        case .privacy: [.permissions]
        }
    }

    /// The page, for a place that is only one.
    var single: SettingsPane? { panes.count == 1 ? panes[0] : nil }

    static func holding(_ pane: SettingsPane) -> SidebarSection? { allCases.first { $0.panes.contains(pane) } }
}

struct SettingsSidebar: View {
    @ObservedObject private var router = SettingsRouter.shared
    @EnvironmentObject private var settings: AppSettings
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var highlighted: SettingsPane?
    /// Open sections: the one holding the page shown, and any opened by hand.
    @State private var expanded: Set<SidebarSection> = []

    private var results: [SettingsPane] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return SettingsPane.allCases.filter { $0.matches(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 12)
                .padding(.top, 40)
                .padding(.bottom, 10)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 1) {
                        if query.isEmpty {
                            // Seven places; three of them fold open to their pages. About isn't a
                            // row: the NotchApp footer below opens it.
                            ForEach(SidebarSection.allCases) { section in
                                if let only = section.single {
                                    row(only, icon: section.icon, label: section.title)
                                } else {
                                    sectionRow(section)
                                    if expanded.contains(section) {
                                        ForEach(section.panes) { row($0, indent: true) }
                                    }
                                }
                            }
                        } else if results.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(.tertiary)
                                Text("No settings match “\(query)”").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                        } else {
                            ForEach(results) { row($0, hint: $0.matchHint(query)) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                // Only scrolls if the row is out of sight (picked by keyboard or search), and only as far as needed.
                .onChange(of: router.pane) { _, p in
                    if let section = SidebarSection.holding(p), section.single == nil { expanded.insert(section) }
                    proxy.scrollTo(p)
                }
                .onAppear {
                    if let section = SidebarSection.holding(router.pane), section.single == nil { expanded.insert(section) }
                }
            }
            footer
        }
        .background(VisualEffect(material: .sidebar))
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.return) {
            if let highlighted { router.pane = highlighted }
            searching = false
            return .handled
        }
        .background {
            // ⌘F jumps to search.
            Button("") { searching = true }.keyboardShortcut("f", modifiers: .command).opacity(0)
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searching)
                .onChange(of: query) { _, _ in highlighted = results.first }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .accessibilityLabel("Clear search")
                .buttonStyle(.plain)
            } else {
                Text("⌘F")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.3)))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(searching ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: searching ? 1.5 : 1))
    }

    /// A section that folds open: its pages below it, and the first one opened with it.
    private func sectionRow(_ section: SidebarSection) -> some View {
        let open = expanded.contains(section)
        let holdsSelection = section.panes.contains(router.pane)
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                if open { expanded.remove(section) } else { expanded.insert(section) }
            }
            if !open, !holdsSelection, let first = section.panes.first { router.pane = first }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(section.title)
                    .font(.system(size: 13, weight: holdsSelection && !open ? .semibold : .regular))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if section.panes.count > 4 {
                    Text("\(section.panes.count)").font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(holdsSelection && !open ? Color.accentColor.opacity(0.22) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(section.title), \(open ? "expanded" : "collapsed")")
    }

    private func row(_ pane: SettingsPane, hint: String? = nil, icon: String? = nil, label: String? = nil, indent: Bool = false) -> some View {
        let selected = router.pane == pane
        let lit = selected || (!query.isEmpty && highlighted == pane)
        return Button {
            router.pane = pane
        } label: {
            HStack(spacing: 9) {
                if indent {
                    Color.clear.frame(width: 20)
                } else {
                    Image(systemName: icon ?? pane.icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(label ?? pane.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let hint {
                        Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                // Said in words, not by a coloured dot: only the ones that are off.
                if pane.enabled(settings)?.wrappedValue == false {
                    Text("Off").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: hint == nil ? 28 : 36)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : lit ? Color.primary.opacity(0.07) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(pane)
    }

    /// NotchApp itself: its icon, name and version, and the way to its About page (version,
    /// its own updates, what's new). An update for NotchApp shows here, not under Homebrew & Apps.
    private var footer: some View {
        FooterButton(selected: router.pane == .about) { router.pane = .about }
            .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(height: 1) }
    }

    private func move(_ delta: Int) {
        let list = query.isEmpty ? SettingsPane.allCases : results
        guard !list.isEmpty else { return }
        let current = query.isEmpty ? router.pane : (highlighted ?? list[0])
        let i = list.firstIndex(of: current) ?? 0
        let next = list[(i + delta + list.count) % list.count]
        if query.isEmpty { router.pane = next } else { highlighted = next }
    }
}

/// An NSVisualEffectView, for the translucent sidebar.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

extension SettingsPane {
    /// Words people might search for that aren't in the title or summary.
    var keywords: [String] {
        switch self {
        case .general: ["open", "hover", "click", "display", "monitor", "menu bar", "fake notch", "login", "startup"]
        case .addOns: ["features", "tabs", "enable", "disable", "music", "calendar", "timer", "mixer", "stats", "tools", "agents", "clipboard"]
        case .appearance: ["accent", "color", "colour", "animation", "bouncy", "shadow", "theme", "haptic", "haptics", "alerts", "notifications", "banners"]
        case .live: ["glances", "live activities", "compact", "density", "spacing", "pin", "beside the notch", "menu bar", "cpu", "battery", "vpn", "network", "agents", "disk", "keep awake", "layout", "apple shortcuts", "shortcuts app", "duo", "duobar"]
        case .assistant: ["search", "chat", "conversation", "follow-up", "web", "weather", "files", "pictures", "screenshots", "ocr", "notifications", "screen questions", "brave"]
        case .text: ["ai commands", "selection", "selected text", "rewrite", "translate", "summarize", "ask about this", "bar", "grammar"]
        case .guide: ["voice", "point", "pointer", "cursor", "clicky", "speak", "hold", "drag", "area", "color", "colour", "agent", "agents", "background", "research", "walkthrough", "steps", "click for me", "type"]
        case .recall: ["history", "remember", "seen", "screen history", "timeline", "your data"]
        case .models: ["ollama", "ai", "model", "claude", "codex", "openai", "anthropic", "gemini", "apple intelligence", "api key", "llm", "local"]
        case .home: ["music", "spotify", "now playing", "visualizer", "cards", "layout", "weather", "clock", "world clock", "batteries",
                     "calendar", "events", "meetings", "zoom", "meet", "teams", "join", "alerts", "transcribe", "transcripts", "captions",
                     "notes", "action items", "birthdays", "leave"]
        case .hud: ["volume", "brightness", "overlay", "osd", "hud", "mixer", "sound", "per-app"]
        case .battery: ["charging", "plug", "power"]
        case .shelf: ["files", "drag", "drop", "airdrop", "taildrop", "tailscale", "screenshots", "downloads", "clipboard", "history", "yt-dlp", "youtube", "video", "convert", "ffmpeg", "gif", "quality"]
        case .tasks: ["todo", "reminders", "notes", "scratchpad", "due", "nudges", "brief"]
        case .iphone: ["iphone", "phone", "sync", "icloud", "wake", "wake mac", "clipboard", "chats", "meetings", "pocket", "companion", "ios"]
        case .timer: ["pomodoro", "stopwatch", "countdown", "focus", "sounds"]
        case .stats: ["cpu", "gpu", "memory", "ram", "temperature", "fahrenheit", "celsius", "fans", "power"]
        case .tools: ["network", "wifi", "speed test", "vpn", "proton", "pia", "mullvad", "ip", "ping", "cleaner", "disk", "uninstall", "bluetooth", "airpods", "battery", "microphone", "camera", "dev server", "ports", "alerts", "offline"]
        case .agents: ["claude", "claude code", "codex", "opencode", "zcode", "tokens", "usage", "keep awake", "ai agents"]
        case .developer: ["vercel", "linear", "deploys", "deployments", "previews", "issues", "tickets", "api key", "github", "gh", "pull requests", "prs", "reviews", "actions", "ci", "checks", "workflow", "push", "notifications", "token"]
        case .controls: ["quick actions", "tiles", "wifi", "dark mode", "ports", "copy text", "ocr", "night shift", "hidden files", "flush dns", "keep awake", "camera", "mirror"]
        case .mouse: ["scroll", "reverse", "middle click", "trackpad", "three finger"]
        case .updates: ["homebrew", "brew", "sparkle", "upgrade"]
        case .shortcuts: ["hotkeys", "keyboard", "keys", "⌃⌥", "hyper"]
        case .permissions: ["privacy", "accessibility", "screen recording", "calendar", "files", "camera", "notifications", "allow", "access"]
        case .about: ["version", "credits"]
        }
    }

    func matches(_ q: String) -> Bool {
        title.lowercased().contains(q) || summary.lowercased().contains(q) || rawValue.lowercased().contains(q)
            || keywords.contains { $0.contains(q) } || FuzzyMatch.score(title, q) >= 60
    }

    /// Why a search matched, when it wasn't the title ("vpn, proton").
    func matchHint(_ query: String) -> String? {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !title.lowercased().contains(q) else { return nil }
        let hits = keywords.filter { $0.contains(q) }.prefix(3)
        return hits.isEmpty ? nil : hits.joined(separator: ", ")
    }

    /// Pages whose settings all belong to their feature: while it's off, the page offers to turn it
    /// on instead. (Keyboard Shortcuts and Updates keep their settings in view.)
    var switchHidesPage: Bool {
        [.assistant, .guide, .recall, .shelf, .tasks, .timer, .stats, .tools, .agents, .controls].contains(self)
    }

    var offDetail: String {
        "Turn it on for its tab in the notch, and its settings here."
    }

    /// The feature's master switch, for pages that have one.
    @MainActor func enabled(_ s: AppSettings) -> Binding<Bool>? {
        func bind(_ path: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
            Binding(get: { s[keyPath: path] }, set: { s[keyPath: path] = $0 })
        }
        switch self {
        case .assistant: return bind(\.assistantEnabled)
        case .text: return bind(\.selectionPill)
        case .guide: return bind(\.guideEnabled)
        case .recall: return bind(\.recall)
        case .shelf: return bind(\.shelfEnabled)
        case .tasks: return bind(\.tasksEnabled)
        case .iphone: return MacSync.shared.isAvailable ? bind(\.iPhoneSync) : nil
        case .timer: return bind(\.timerEnabled)
        case .stats: return bind(\.statsEnabled)
        case .tools: return bind(\.toolsEnabled)
        case .agents: return bind(\.agentsEnabled)
        case .controls: return bind(\.controlsEnabled)
        case .updates: return bind(\.updateChecks)
        case .shortcuts: return bind(\.hotKeysEnabled)
        case .battery: return bind(\.chargingAnimation)
        default: return nil
        }
    }
}

/// The rounded, tinted icon tile used in the sidebar and page headers.
struct SettingsIcon: View {
    let pane: SettingsPane
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: pane.icon)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(LinearGradient(colors: [pane.tint.opacity(0.95), pane.tint.opacity(0.75)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            )
            .shadow(color: pane.tint.opacity(0.25), radius: size * 0.08, y: size * 0.04)
    }
}

/// A toggle with its explanation behind an ⓘ (or under the title, `shown`, when it reports state).
struct ToggleRow: View {
    let title: String
    var subtitle: String? = nil
    var shown = false
    @Binding var isOn: Bool

    init(_ title: String, subtitle: String? = nil, shown: Bool = false, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.shown = shown
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            RowLabel(title: title, subtitle: subtitle, shown: shown)
        }
    }
}

/// A row's title, one line. What it does is behind the ⓘ beside it, as in System Settings, so a
/// page reads as a list of settings rather than paragraphs. `shown` keeps the line under the
/// title instead, for text that says how things stand (a path found, an error, last checked).
struct RowLabel: View {
    let title: String
    var subtitle: String?
    var shown = false

    var body: some View {
        if shown || subtitle == nil {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            HStack(spacing: 6) {
                Text(title)
                if let subtitle { InfoButton(text: subtitle) }
            }
        }
    }
}

/// ⓘ: the explanation in a small popover, on a short rest of the pointer or a click.
struct InfoButton: View {
    let text: String
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        // A button: Form rows don't pass tap gestures their clicks.
        Button { showing.toggle() } label: {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(hovering || showing ? .primary : .secondary)
                .contentShape(Circle())
        }
        .accessibilityLabel("More information")
        .buttonStyle(.plain)
            .onHover { on in
                hovering = on
                if on {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { if hovering { showing = true } }
                }
            }
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
                    .padding(12)
            }
            .accessibilityLabel("About this setting")
            .accessibilityHint(text)
    }
}

/// A macOS permission with its state: an "Allowed" pill, or a button to grant it.
struct PermissionRow: View {
    enum State { case granted, denied, unknown }

    let title: String
    var subtitle: String? = nil
    let state: State
    let request: () -> Void
    var openSettings: (() -> Void)? = nil

    var body: some View {
        LabeledContent {
            switch state {
            case .granted:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(.green.opacity(0.14)))
            case .denied:
                Button("Open System Settings…") { (openSettings ?? request)() }
            case .unknown:
                Button("Allow…", action: request)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: state == .granted ? "lock.open.fill" : "lock.fill")
                    .foregroundStyle(state == .granted ? Color.secondary : Color.orange)
                    .frame(width: 16)
                RowLabel(title: title, subtitle: subtitle, shown: true)
            }
        }
    }
}

/// A section footer: small secondary text, aligned with the card's leading edge like System Settings.
struct FooterText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            // Form footers otherwise wrap their second line to the right.
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The keyboard shortcuts that open a pane's feature, as keycaps in its header. Clicking one goes
/// to Keyboard Shortcuts to change it.
private struct PaneShortcuts: View {
    let pane: SettingsPane
    @ObservedObject private var settings = AppSettings.shared

    private var actions: [HotKeys.Action] {
        switch pane {
        case .assistant: [.search]
        case .text: [.askScreen]
        case .guide: [.guide, .guideArea, .guideType]
        case .home: [.home]
        case .hud: [.mixer]
        case .shelf: [.shelf, .downloads, .clipboard]
        case .tasks: [.tasks, .notes]
        case .timer: [.timer]
        case .stats: [.stats]
        case .tools: [.tools, .copyText]
        case .agents: [.agents]
        case .controls: [.controls, .camera]
        default: []
        }
    }

    var body: some View {
        if settings.hotKeysEnabled {
            HStack(spacing: 6) {
                ForEach(actions) { action in
                    if let combo = HotKeys.combo(for: action) {
                        Button { SettingsRouter.shared.pane = .shortcuts } label: {
                            Text(combo.display)
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .frame(height: 20)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .help("\(action.title): \(combo.display). Click to change.")
                    }
                }
            }
        }
    }
}

// MARK: - Preview cards

/// Your desktop picture, read once, for previews that show the notch as it sits on your screen.
@MainActor
enum WallpaperPreview {
    static let image: NSImage? = {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main,
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        // Big wallpapers are scaled down once, so the cards stay cheap.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary)
        else { return NSImage(contentsOf: url) }
        return NSImage(cgImage: thumb, size: .zero)
    }()
}

/// A feature shown as it looks: a small notch over your wallpaper, its name and a line under it.
/// Click to turn it on or off (or pick it, among several); the ring says which.
struct NotchPreviewCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    /// How tall the notch in the preview is (it grows to show what opens).
    var notchHeight: CGFloat = 26
    var notchWidth: CGFloat = 150
    var glass = false
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 74)
                    .background { wallpaper }
                    .overlay(alignment: .top) { notch }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor : Color.primary.opacity(hovering ? 0.25 : 0.12), lineWidth: isOn ? 2.5 : 1))
                .shadow(color: .black.opacity(hovering ? 0.18 : 0.1), radius: hovering ? 6 : 3, y: 2)
                .scaleEffect(hovering ? 1.015 : 1)
                VStack(spacing: 1) {
                    HStack(spacing: 4) {
                        if isOn { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).font(.system(size: 11)) }
                        Text(title).font(.system(size: 12, weight: .semibold))
                    }
                    if let subtitle {
                        Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { hovering = h } }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isOn)
    }

    private var wallpaper: some View {
        Group {
            if let image = WallpaperPreview.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [.blue.opacity(0.6), .purple.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var notch: some View {
        let shape = NotchShape(topRadius: 6, bottomRadius: min(14, notchHeight / 2.2))
        return ZStack(alignment: .top) {
            if glass {
                // Black at the notch, melting into glass: the wallpaper shows through below.
                Color.clear.background { wallpaper.blur(radius: 3) }.clipShape(shape)
                shape.fill(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.35),
                                                  .init(color: .black.opacity(0.35), location: 1)], startPoint: .top, endPoint: .bottom))
                shape.stroke(LinearGradient(colors: [.clear, .white.opacity(0.45)], startPoint: .center, endPoint: .bottom), lineWidth: 1)
            } else {
                shape.fill(.black)
            }
            content()
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: notchWidth, height: notchHeight)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
    }
}

private struct FooterButton: View {
    let selected: Bool
    let open: () -> Void
    @ObservedObject private var updater = AppUpdater.shared
    @State private var hovering = false

    private var version: String { AppUpdater.currentVersion }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("NotchApp").font(.system(size: 12, weight: .semibold))
                        if case .available(let release) = updater.state {
                            Text("Update to \(release.version)").font(.system(size: 10, weight: .medium)).foregroundStyle(Color.accentColor)
                        } else {
                            Text("Version \(version)").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if case .available = updater.state {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : hovering ? Color.primary.opacity(0.07) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("About NotchApp: version, updates and what's new")
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Quit NotchApp")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }
}
