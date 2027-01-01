import NotchDesign
import NotchSync
import SwiftUI

/// Your Mac: how it's doing, what's playing (with its controls), the agents at work, and a few
/// things to do on it. Everything you tap goes to the Mac as a request; it says when it's done.
struct MacHome: View {
    @Environment(MacStore.self) private var store
    @Environment(SyncCenter.self) private var sync
    @State private var showSettings = false
    @State private var waker = MacWaker.shared

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            if let mac = store.mac {
                let agents = store.snapshot.agents.filter { $0.macID == mac.id }.sorted(by: MacSnapshot.order)
                VStack(alignment: .leading, spacing: NP.sectionGap) {
                    MacHeader(mac: mac) { showSettings = true }
                    if mac.wake?.asleepSince != nil || waker.phase != .idle {
                        AsleepCard(mac: mac)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if let playing = mac.playing {
                        TitledSection(header: Header("Playing")) { NowPlaying(playing: playing) }
                    }
                    AgentsSection(mac: mac, agents: agents)
                    TitledSection(header: Header("On your Mac")) {
                        MacControls(mac: mac, agentsWorking: agents.contains { $0.state == .working })
                    }
                    .id("controls")
                    if let usage = mac.usage, !usage.isEmpty {
                        TitledSection(header: Header("Used today")) { UsagePanel(usage: usage, hours: mac.usageHours) }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, NP.side)
                .padding(.bottom, 32)
            } else {
                NoMac()
            }
        }
        .onAppear {
            #if DEBUG
            switch Demo.open {
            case "controls": Task { try? await Task.sleep(for: .milliseconds(300)); proxy.scrollTo("controls", anchor: .top) }
            case "settings": showSettings = true
            case "bottom": Task { try? await Task.sleep(for: .milliseconds(300)); proxy.scrollTo("bottom", anchor: .bottom) }
            default: break
            }
            #endif
        }
        }
        .background(NP.background)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topTrailing) {
            if store.mac == nil { SettingsButton { showSettings = true }.padding(.trailing, NP.side) }
        }
        .refreshable { await sync.syncNow() }
        .sheet(isPresented: $showSettings) { SettingsSheet().presentationDetents([.medium, .large]).presentationBackground(NP.background) }
        .animation(.snappy, value: store.snapshot)
        .animation(.snappy, value: waker.phase)
        // Once it's up and has reported in, the card goes; a failure stays until it's tried again.
        .onChange(of: store.mac?.wake?.asleepSince) { _, asleep in
            if asleep == nil, case .awake = waker.phase {
                Task { try? await Task.sleep(for: .seconds(2.5)); waker.reset() }
            }
            if asleep != nil, case .awake = waker.phase { waker.reset() }
        }
    }
}

/// The round glass button at a page title's right (Settings here, the note's menu on Note).
struct SettingsButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(NP.soft)
                .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Settings")
    }
}

private struct NoMac: View {
    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                IconGradient().clipShape(.rect(cornerRadius: 26, style: .continuous))
                Image(systemName: "laptopcomputer").font(.system(size: 40, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 96, height: 96)
            VStack(spacing: 6) {
                Text("Your Mac shows up here").font(.title3.weight(.semibold))
                Text("In NotchApp on your Mac: Settings › iPhone Link: turn it on, with Show This Mac on iPhone.")
                    .font(.subheadline).foregroundStyle(NP.soft).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 140)
        .frame(maxWidth: .infinity)
    }
}

/// The Mac's name, a line about it, and its Duo: the very one its Duo Glance shows (battery in the
/// ring, how it's connected in the middle, its volume in the dots), synced and drawn by the same view.
private struct MacHeader: View {
    let mac: SyncMac
    let settings: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            PageTitle(title: mac.name, subtitle: line) {
                HStack(spacing: 12) {
                    if let duo {
                        DuoFace(duo, palette: .adaptive)
                            .animation(.easeInOut(duration: 0.5), value: duo.level)
                            .frame(width: 50, height: 50)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(accessibility(duo))
                    }
                    SettingsButton(action: settings)
                }
            }
        }
    }

    /// The Mac's own Duo; from a Mac that doesn't send one yet, just its battery.
    private var duo: DuoState? {
        if let duo = mac.duo { return duo }
        guard let battery = mac.battery else { return nil }
        let onPower = mac.charging || mac.pluggedIn
        return DuoState(level: Double(battery) / 100, ring: onPower ? .charging : battery <= 20 ? .low : .normal,
                        bolt: onPower, link: .network, dots: 0)
    }

    private var line: String {
        let power = mac.battery == nil ? "On power" : mac.charging ? "Charging" : mac.pluggedIn ? "Plugged in" : "On battery"
        let percent = mac.battery.map { "\($0)% · " } ?? ""
        // Its battery is in the ring beside this; the line has room for one thing, and this is it.
        if let asleep = mac.wake?.asleepSince {
            return "Asleep since \(asleep.formatted(date: .omitted, time: .shortened))"
        }
        let age = Date().timeIntervalSince(mac.modified)
        let seen = age < 120 ? "Now" : mac.modified.formatted(.relative(presentation: .named))
        return "\(percent)\(power) · \(seen)"
    }

    private func accessibility(_ duo: DuoState) -> String {
        let ring = duo.cpu ? "Processor \(Int(duo.level * 100)) percent busy" : "Battery \(Int(duo.level * 100)) percent\(duo.bolt ? ", charging" : "")"
        let link = switch duo.link {
        case .wifi: "Wi-Fi"
        case .ethernet: "Ethernet"
        case .hotspot: "Personal Hotspot"
        case .network: "Connected"
        case .offline: "Offline"
        }
        return "\(ring), \(link), volume \(duo.dots == 0 ? "off" : "\(duo.dots) of 4")"
    }
}

// MARK: - Playing

/// What's playing, with the notch's controls: bare glyphs, no buttons around them. Hold the card
/// for the same controls in a menu, and to copy the song.
private struct NowPlaying: View {
    @Environment(AskStore.self) private var asks
    let playing: SyncMac.Playing
    /// Play and pause show straight away, then follow the Mac when it reports back.
    @State private var optimistic: Bool?
    @State private var skipped = 0
    @State private var coverColor: Color?

    private var isPlaying: Bool { optimistic ?? playing.isPlaying }

    var body: some View {
        Panel {
            // The notch's player: the cover, then the song over its controls.
            HStack(alignment: .center, spacing: 16) {
                Artwork(playing: playing, size: 92)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(playing.title).font(.headline).lineLimit(1)
                            .contentTransition(.opacity)
                        Spacer(minLength: 0)
                        Image(systemName: "waveform")
                            .font(.footnote.weight(.semibold))
                            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                            .foregroundStyle(isPlaying ? glow : Color.secondary.opacity(0.4))
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(NP.soft).lineLimit(1)
                    HStack(spacing: 0) {
                        transport("backward.fill", .previousTrack, "Previous", size: 20) { skipped -= 1 }
                        Spacer(minLength: 0)
                        transport(isPlaying ? "pause.fill" : "play.fill", .playPause, isPlaying ? "Pause" : "Play", size: 30) {
                            optimistic = !isPlaying
                        }
                        Spacer(minLength: 0)
                        transport("forward.fill", .nextTrack, "Next", size: 20) { skipped += 1 }
                    }
                    .padding(.top, 8)
                    .padding(.horizontal, -10)
                }
            }
        }
        .contentShape(.contextMenuPreview, .rect(cornerRadius: NP.radius))
        .contextMenu {
            Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") {
                optimistic = !isPlaying
                send(.playPause, isPlaying ? "Pause" : "Play")
            }
            Button("Next Track", systemImage: "forward.fill") { send(.nextTrack, "Next") }
            Button("Previous Track", systemImage: "backward.fill") { send(.previousTrack, "Previous") }
            Divider()
            Button("Copy Song", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = [playing.title, playing.artist].filter { !$0.isEmpty }.joined(separator: " — ")
                Haptics.success()
            }
        }
        .onChange(of: playing) { _, _ in optimistic = nil }
        .task(id: playing.artwork) {
            coverColor = playing.artwork.flatMap(UIImage.init(data:))?.vividColor.map(Color.init(uiColor:))
        }
    }

    private var subtitle: String {
        [playing.artist, playing.app].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The cover's own colour for the level, as the notch tints its spectrum; else Music's pink.
    private var glow: Color { (coverColor ?? NP.music).ink }

    private func transport(_ symbol: String, _ command: SyncRequest.Command, _ label: String, size: CGFloat,
                           local: @escaping () -> Void) -> some View {
        Button {
            local()
            send(command, label)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: command == .playPause ? 0 : skipped)
                .frame(width: 52, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable(0.85))
        .accessibilityLabel(label)
    }

    private func send(_ command: SyncRequest.Command, _ label: String) {
        Haptics.tap()
        _ = asks.command(command, label: label)
    }
}

// MARK: - Agents

private struct AgentsSection: View {
    let mac: SyncMac
    let agents: [SyncAgent]

    var body: some View {
        let active = agents.filter { $0.state != .idle }
        let finished = agents.filter { $0.state == .idle }
        let waiting = active.filter { $0.state == .waiting }.count
        TitledSection(header: Header("Agents", detail: waiting > 0 ? "\(waiting) waiting" : active.isEmpty ? nil : "\(active.count) working")) {
            if agents.isEmpty {
                Panel {
                    HStack(spacing: 12) {
                        GlyphTile(symbol: "sparkle", color: Color.secondary.opacity(0.5))
                        Text(mac.agentsOn ? "None running. Hand one a job from Ask, or start Claude Code on the Mac."
                                          : "Agents are off in NotchApp on \(mac.name). Turn them on there to follow Claude Code, Codex and the rest from here.")
                            .font(.subheadline).foregroundStyle(NP.soft)
                    }
                }
            }
            ForEach(active) { AgentPanel(agent: $0) }
            if !finished.isEmpty {
                RowGroup(data: finished, inset: 64) { agent in
                    HStack(spacing: 14) {
                        AgentTile(tool: agent.tool).opacity(0.55)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.title).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(agent.project) · \(agent.updated.formatted(.relative(presentation: .named)))")
                                .font(.subheadline).foregroundStyle(NP.soft).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(NP.calm.ink)
                    }
                    .padding(.horizontal, NP.padding)
                    .padding(.vertical, 12)
                    .contentShape(.rect)
                    .contextMenu { AgentMenu(agent: agent) }
                }
            }
        }
    }
}

/// One agent at work, as Droppy shows them: its tool, its project in the tool's colour, then what
/// it said. One that's waiting for you is outlined in the notch's "now" orange.
private struct AgentPanel: View {
    let agent: SyncAgent

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AgentTile(tool: agent.tool)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agent.toolName).font(.headline)
                        Text(agent.project).font(.subheadline).foregroundStyle(AgentLook.color(agent.tool).ink).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    trailing
                }
                if agent.state == .waiting {
                    Text(agent.lastWords ?? agent.title).font(.body).lineLimit(8)
                    if agent.asksPermission {
                        Label("Answer this on your Mac", systemImage: "lock.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(NP.soft)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(NP.raised, in: .rect(cornerRadius: NP.innerRadius, style: .continuous))
                    }
                } else {
                    Text(agent.title).font(.subheadline).foregroundStyle(NP.soft).lineLimit(2)
                }
            }
        }
        .overlay {
            if agent.state == .waiting {
                RoundedRectangle(cornerRadius: NP.radius, style: .continuous)
                    .strokeBorder(NP.now.opacity(0.55), lineWidth: 1.5)
            }
        }
        .contentShape(.contextMenuPreview, .rect(cornerRadius: NP.radius))
        .contextMenu { AgentMenu(agent: agent) }
    }

    @ViewBuilder private var trailing: some View {
        switch agent.state {
        case .waiting:
            Pill(text: "Waiting", color: NP.now, symbol: "hand.raised.fill")
        case .working:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(agent.updated, style: .timer).font(.subheadline.monospacedDigit()).foregroundStyle(NP.soft)
            }
        case .idle:
            Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(NP.calm.ink)
        }
    }
}

private struct AgentMenu: View {
    let agent: SyncAgent

    var body: some View {
        if let words = agent.lastWords, !words.isEmpty {
            Button("Copy What It Said", systemImage: "text.quote") { copy(words) }
        }
        Button("Copy Task", systemImage: "doc.on.doc") { copy(agent.title) }
        Button("Copy Project Name", systemImage: "folder") { copy(agent.project) }
        if let model = agent.model, !model.isEmpty {
            Divider()
            Text("Model: \(model)")
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        Haptics.success()
    }
}

// MARK: - Controls

/// Things to do on the Mac, as its notch's Controls: Keep Awake and a timer as big cards (tap for
/// the last length used, hold for the others), then the Mac's switches and actions as small ones,
/// showing what the Mac reports. What can't be taken back (sleep, the Trash, agents) is a hold.
private struct MacControls: View {
    @Environment(AskStore.self) private var asks
    @State private var waker = MacWaker.shared
    let mac: SyncMac
    let agentsWorking: Bool
    @State private var sent: [SyncRequest.Command: UUID] = [:]
    /// A switch flipped here, shown until the Mac reports its new state.
    @State private var pending: [SyncRequest.Command: Bool] = [:]
    @AppStorage("awakeUntil") private var awakeUntil: Double = 0
    @AppStorage("focusUntil") private var focusUntil: Double = 0
    /// What a tap on Keep Awake or Timer starts: the length last picked from the hold menu.
    @AppStorage("awakeMinutes") private var awakeMinutes = 60
    @AppStorage("timerMinutes") private var timerMinutes = 25

    /// Keep Awake or Timer, held: the ruler to pick a length on.
    @State private var picking: DurationSheet.Kind?
    private let columns = [GridItem(.flexible(), spacing: NP.gap), GridItem(.flexible(), spacing: NP.gap)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date.timeIntervalSince1970
            let awake = awakeUntil > now && !failed(.keepAwake)
            let timing = focusUntil > now && !failed(.timer25)
            VStack(spacing: NP.gap) {
                HStack(spacing: NP.gap) {
                    BigControl(title: "Keep Awake", symbol: awake ? "cup.and.heat.waves.fill" : "cup.and.saucer.fill",
                               color: NP.awake, on: awake,
                               status: status(awake ? .keepAwake : .stopKeepAwake) ?? awakeStatus(awake)) {
                        awake ? letSleep() : keepAwake(awakeMinutes)
                    } hold: { picking = .awake }
                    BigControl(title: "Timer", symbol: "timer", color: NP.timer, on: timing,
                               status: timing ? countdown(focusUntil - now)
                                   : status(.timer25) ?? status(.stopTimer) ?? "\(Self.length(timerMinutes).lowercased()), in the notch") {
                        timing ? stopTimer() : startTimer(timerMinutes)
                    } hold: { picking = .timer }
                }
                LazyVGrid(columns: columns, spacing: NP.gap) {
                    SmallControl(title: "Lock Screen", symbol: "lock.fill", color: .indigo,
                                 status: status(.lockScreen) ?? "Locks it now") { send(.lockScreen, "Lock") }
                    HoldControl(title: "Sleep", symbol: "moon.zzz.fill", color: Color(red: 0.4, green: 0.45, blue: 0.95),
                                status: status(.sleep) ?? "Hold to sleep") { send(.sleep, "Sleep") }
                    toggle(.darkMode, title: "Dark Mode", symbol: "circle.lefthalf.filled", color: Color(white: 0.45),
                           isOn: mac.controls?.darkMode, onText: "On", offText: "Light")
                    toggle(.muteMic, title: "Microphone", symbol: switchOn(.muteMic, mac.controls?.micMuted) == true ? "mic.slash.fill" : "mic.fill",
                           color: .red, isOn: mac.controls?.micMuted, onText: "Muted", offText: "On")
                    toggle(.nightShift, title: "Night Shift", symbol: "moon.circle.fill", color: Color(red: 1, green: 0.62, blue: 0.25),
                           isOn: mac.controls?.nightShift, onText: "On", offText: "Off")
                    toggle(.desktopIcons, title: "Desktop", symbol: "menubar.dock.rectangle", color: .blue,
                           isOn: mac.controls?.desktopIconsHidden, onText: "Icons hidden", offText: "Icons shown")
                    SmallControl(title: "Paste on Mac", symbol: "arrow.up.doc.on.clipboard", color: NP.clipboard,
                                 status: status(.setClipboard) ?? "What you copied") { sendClipboard() }
                    SmallControl(title: "Ring Mac", symbol: "speaker.wave.3.fill", color: .pink,
                                 status: status(.ring) ?? "Plays a sound") { send(.ring, "Ring") }
                    SmallControl(title: "Wake Mac", symbol: "sun.max.fill", color: NP.awake,
                                 on: wakingSince != nil,
                                 status: wakeStatus) { Task { await waker.wake(mac) } }
                    HoldControl(title: "Empty Trash", symbol: "trash.fill", color: Color(white: 0.5),
                                status: status(.emptyTrash) ?? "Hold to empty") { send(.emptyTrash, "Empty Trash") }
                    if agentsWorking {
                        HoldControl(title: "Stop Agents", symbol: "stop.fill", color: NP.today,
                                    status: status(.stopAgents) ?? "Hold to stop") { send(.stopAgents, "Stop Agents") }
                    }
                }
            }
        }
        .sheet(item: $picking) { kind in
            let now = Date().timeIntervalSince1970
            DurationSheet(kind: kind, minutes: kind == .timer ? timerMinutes : awakeMinutes,
                          running: kind == .timer ? focusUntil > now : awakeUntil > now,
                          start: { kind == .timer ? startTimer($0) : keepAwake($0) },
                          stop: { kind == .timer ? stopTimer() : letSleep() })
                .presentationDetents([.height(290)])
                .presentationDragIndicator(.visible)
        }
        #if DEBUG
        .onAppear {
            if Demo.open == "timer" { picking = .timer }
            if Demo.open == "awake" { picking = .awake }
        }
        #endif
        .onChange(of: mac.controls, initial: true) { _, controls in
            pending = [:]
            guard let controls else { return }
            // The Mac's own word on Keep Awake and the timer, whoever started them.
            awakeUntil = controls.awake ? (controls.awakeUntil ?? .distantFuture).timeIntervalSince1970 : 0
            focusUntil = controls.timerEnds?.timeIntervalSince1970 ?? 0
        }
    }

    /// What Wake Mac says: it works when the Mac is asleep, and confirms it's up when it isn't.
    private var wakeStatus: String {
        switch waker.phase {
        case .waking: "Waking…"
        case .awake: "It's awake"
        case .failed: "Didn't wake"
        case .idle: "From sleep"
        }
    }

    private var wakingSince: Date? { if case .waking(let since) = waker.phase { since } else { nil } }

    private func toggle(_ command: SyncRequest.Command, title: String, symbol: String, color: Color, isOn: Bool?,
                        onText: String, offText: String) -> some View {
        let on = switchOn(command, isOn)
        return SmallControl(title: title, symbol: symbol, color: color, on: on == true,
                            status: status(command) ?? on.map { $0 ? onText : offText } ?? "Tap to switch") {
            let next = !(on ?? false)
            pending[command] = next
            send(command, next ? "on" : "off")
        }
    }

    private func switchOn(_ command: SyncRequest.Command, _ reported: Bool?) -> Bool? {
        pending[command] ?? reported
    }

    private func awakeStatus(_ awake: Bool) -> String {
        guard awake else { return awakeMinutes == 0 ? "Until you turn it off" : "For \(Self.length(awakeMinutes).lowercased())" }
        let until = Date(timeIntervalSince1970: awakeUntil)
        if until > .now.addingTimeInterval(86400 * 30) { return "On until you stop it" }
        let time = until.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(until) { return "On until \(time)" }
        if calendar.isDateInTomorrow(until) { return "On until tomorrow \(time)" }
        return "On until \(until.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }

    // MARK: Sending

    private func keepAwake(_ minutes: Int) {
        awakeMinutes = minutes
        send(.keepAwake, "\(minutes)")
        awakeUntil = minutes == 0 ? Date.distantFuture.timeIntervalSince1970 : Date().addingTimeInterval(Double(minutes) * 60).timeIntervalSince1970
    }

    private func letSleep() {
        send(.stopKeepAwake, "Let It Sleep")
        awakeUntil = 0
    }

    private func startTimer(_ minutes: Int) {
        timerMinutes = minutes
        send(.timer25, "\(minutes)")
        focusUntil = Date().addingTimeInterval(Double(minutes) * 60).timeIntervalSince1970
    }

    private func stopTimer() {
        send(.stopTimer, "Stop Timer")
        focusUntil = 0
    }

    private func sendClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            Haptics.warning()
            return
        }
        send(.setClipboard, text)
    }

    private func send(_ command: SyncRequest.Command, _ text: String) {
        Haptics.send()
        sent[command] = asks.command(command, label: text)
    }

    /// While a command's on its way, or just answered: what the Mac said. Then back to normal.
    private func status(_ command: SyncRequest.Command) -> String? {
        guard let id = sent[command] else { return nil }
        guard let reply = asks.replies[id] else { return "Sending…" }
        if reply.state == .failed { return reply.text }
        if reply.state == .working { return reply.stage ?? "Working…" }
        return Date().timeIntervalSince(reply.modified) < 4 ? reply.text : nil
    }

    private func failed(_ command: SyncRequest.Command) -> Bool {
        sent[command].flatMap { asks.replies[$0] }?.state == .failed
    }

    private func countdown(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d left", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d left", s / 60, s % 60)
    }

    static func length(_ minutes: Int) -> String {
        if minutes >= 2880, minutes % 1440 == 0 { return "\(minutes / 1440) Days" }
        return minutes < 60 ? "\(minutes) Minutes" : minutes == 60 ? "1 Hour" : minutes % 60 == 0 ? "\(minutes / 60) Hours" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// A big card: its tile, a light when it's on, its name over what it's doing. A tap starts or
/// stops it; holding it opens the length picker.
private struct BigControl: View {
    let title: String
    let symbol: String
    let color: Color
    let on: Bool
    let status: String
    let tap: () -> Void
    let hold: () -> Void
    /// Set when a press became a hold, so letting go doesn't also tap.
    @State private var held = false

    var body: some View {
        Button {
            if held { held = false; return }
            Haptics.tap()
            tap()
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    GlyphTile(symbol: symbol, color: color)
                        .contentTransition(.symbolEffect(.replace))
                    Spacer()
                    if on {
                        Circle().fill(color).frame(width: 8, height: 8)
                            .shadow(color: color.opacity(0.8), radius: 4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(status)
                        .font(.footnote.monospacedDigit()).foregroundStyle(on ? color.ink : NP.soft)
                        .lineLimit(2, reservesSpace: true)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NP.padding)
            .background(NP.panel, in: .rect(cornerRadius: NP.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: NP.radius, style: .continuous)
                    .strokeBorder(color.opacity(on ? 0.45 : 0), lineWidth: 1.5)
            }
            .contentShape(.rect(cornerRadius: NP.radius))
        }
        .buttonStyle(.pressable)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in
            held = true
            Haptics.select()
            hold()
            // If the sheet swallowed the release, the next tap still counts.
            Task { try? await Task.sleep(for: .seconds(1.5)); held = false }
        })
        .accessibilityAction(named: "Choose Length", hold)
        .accessibilityIdentifier("control.\(title)")
        .animation(.snappy, value: on)
    }
}

/// A small card for one switch or action: its tile, its name, its state in a word.
private struct SmallControl: View {
    let title: String
    let symbol: String
    let color: Color
    var on = false
    let status: String
    let tap: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            tap()
        } label: {
            SmallControlLabel(title: title, symbol: symbol, color: color, on: on, status: status)
        }
        .buttonStyle(.pressable)
        .animation(.snappy, value: on)
    }
}

/// A small card that acts only once held: it fills as it's held, with firming ticks.
private struct HoldControl: View {
    let title: String
    let symbol: String
    let color: Color
    let status: String
    let action: () -> Void

    var body: some View {
        HoldToConfirm(tint: color, action: action) { progress in
            SmallControlLabel(title: title, symbol: symbol, color: color, on: false,
                              status: progress > 0 && progress < 1 ? "Keep holding…" : status)
        }
    }
}

private struct SmallControlLabel: View {
    let title: String
    let symbol: String
    let color: Color
    let on: Bool
    let status: String

    var body: some View {
        HStack(spacing: 11) {
            GlyphTile(symbol: symbol, color: color, size: 32)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(status).font(.caption).foregroundStyle(on ? color.ink : NP.soft).lineLimit(1).minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NP.panel, in: .rect(cornerRadius: NP.radius - 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: NP.radius - 4, style: .continuous)
                .strokeBorder(color.opacity(on ? 0.5 : 0), lineWidth: 1.5)
        }
        .contentShape(.rect(cornerRadius: NP.radius - 4))
    }
}

// MARK: - Usage

/// Today's agent use, as the notch's Agents › Usage shows it: the API value with its hours as bars,
/// then each tool with its plan, its share of the value, its tokens, and what the plan paid back.
private struct UsagePanel: View {
    let usage: [SyncMac.Usage]
    let hours: [Double]?

    var body: some View {
        let total = usage.reduce(0) { $0 + $1.cost }
        let tokens = usage.reduce(0) { $0 + $1.tokens }
        Panel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(total, format: .currency(code: "USD"))
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("API value").font(.subheadline.weight(.semibold)).foregroundStyle(NP.soft)
                    Spacer()
                    Text(tokens.formatted(.number.notation(.compactName)) + " tokens")
                        .font(.footnote.monospacedDigit()).foregroundStyle(NP.soft)
                }
                if let hours, hours.count > 1 {
                    UsageBars(values: hours)
                        .frame(height: 54)
                }
                VStack(spacing: 6) {
                    ForEach(usage.sorted { $0.cost > $1.cost }) { tool in
                        UsageRow(tool: tool, share: total > 0 ? tool.cost / total : 0)
                    }
                }
                Text("At list prices, as your Mac counts them.").font(.caption).foregroundStyle(NP.soft)
            }
        }
    }
}

/// The hours of today as bars, the last (this hour) brighter, as on the Mac.
private struct UsageBars: View {
    let values: [Double]

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let peak = values.max() ?? 0
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(values.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.purple.opacity(i == values.count - 1 ? 1 : 0.75))
                            .frame(height: peak > 0 ? max(2, geo.size.height * values[i] / peak) : 2)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            HStack {
                Text("Midnight")
                Spacer()
                Text("Now")
            }
            .font(.caption2.weight(.medium)).foregroundStyle(NP.soft)
        }
        .accessibilityHidden(true)
    }
}

private struct UsageRow: View {
    let tool: SyncMac.Usage
    let share: Double

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AgentTile(tool: tool.tool, size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tool.toolName).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1)
                    if let plan = tool.plan {
                        let api = tool.planIsAPI == true
                        Text(plan)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(api ? Color.orange.ink : NP.soft)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((api ? Color.orange.opacity(0.15) : NP.hairline), in: .capsule)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Text(tool.cost, format: .currency(code: "USD"))
                        .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                        .layoutPriority(2)
                }
                ThinBar(value: max(0.02, share), color: AgentLook.color(tool.tool))
                HStack(spacing: 6) {
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(NP.soft).lineLimit(1)
                    Spacer(minLength: 4)
                    if let roi { Text(roi).font(.caption.weight(.semibold)).foregroundStyle(NP.calm.ink).layoutPriority(1) }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: NP.innerRadius, style: .continuous))
    }

    private var detail: String {
        func short(_ n: Int) -> String { n.formatted(.number.notation(.compactName)) }
        var parts = [short(tool.tokens)]
        if let output = tool.output, output > 0 { parts.append("\(short(output)) out") }
        if let cached = tool.cached, cached > 0 { parts.append("\(short(cached)) cached") }
        return parts.joined(separator: " · ")
    }

    /// Against a monthly plan: how many days of it today's use was worth ("6.2× plan").
    private var roi: String? {
        guard let monthly = tool.planMonthly, monthly > 0, tool.planIsAPI != true else { return nil }
        let ratio = tool.cost / (monthly / 30)
        return ratio >= 0.1 ? String(format: ratio >= 10 ? "%.0f× plan" : "%.1f× plan", ratio) : nil
    }
}
