import SwiftUI

/// One permission as a row: its icon, what it unlocks, and its state (Allowed, or the button
/// that grants it). Statuses stay live while it's on screen.
struct PermissionCard: View {
    let kind: Permissions.Kind
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        let info = Permissions.info(kind)
        let status = permissions.status[kind] ?? .notAsked
        HStack(spacing: 12) {
            Image(systemName: info.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Ink.tile(Color(nsColor: info.tint))))
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 13, weight: .semibold))
                Text(info.unlocks)
                    .font(.caption)
                    .foregroundStyle(Ink.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            switch status {
            case .granted:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Ink.good)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Ink.good.opacity(0.14)))
            case .denied:
                Button("Open Settings…") { permissions.openSettings(kind) }
                    .help("Turned off in System Settings: switch NotchApp on there")
            case .notAsked:
                Button("Allow…") { permissions.request(kind) }
                    .buttonStyle(.capsuleProminent)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Settings → Permissions: every permission, by how much it matters.
struct PermissionsPane: View {
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        SettingsPage(pane: .permissions) {
            ForEach([Permissions.Level.essential, .recommended, .optional], id: \.self) { level in
                Section {
                    ForEach(Permissions.Kind.allCases.filter { Permissions.info($0).level == level }) { PermissionCard(kind: $0) }
                } header: {
                    Text(level.rawValue)
                } footer: {
                    if level == .optional {
                        FooterText("NotchApp only asks when you press Allow. Nothing it sees leaves your Mac unless you've chosen a cloud model in Search, and then only what you ask about.")
                    }
                }
            }
            Section {
                Button("Show the Welcome Window") { Onboarding.show() }
            }
        }
        .onAppear { permissions.watch(true) }
        .onDisappear { permissions.watch(false) }
    }
}

/// The first launch: what NotchApp is, the permissions worth granting now, and how to open it.
@MainActor
enum Onboarding {
    private static var window: NSWindow?

    /// Once ever: closing it counts as seen (Settings → Permissions has the same list, and reopens it).
    static func showIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: "onboarded") else { return }
        UserDefaults.standard.set(true, forKey: "onboarded")
        show()
    }

    static func show() {
        if window == nil {
            let host = NSHostingController(rootView: OnboardingView { finish() }
                .environmentObject(AppSettings.shared))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 560, height: 680))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private static func finish() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        window?.close()
        // Show what it looks like, right where it lives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NotchPresenter.shared.primary?.open(tab: .ask, takeKeyboard: true, reason: .keyboard)
        }
    }
}

struct OnboardingView: View {
    let done: () -> Void
    @ObservedObject private var permissions = Permissions.shared
    @EnvironmentObject private var settings: AppSettings
    /// First what the notch is for, then the permissions that needs.
    @State private var step: Int

    init(step: Int = 0, done: @escaping () -> Void) {
        _step = State(initialValue: step)
        self.done = done
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    .accessibilityHidden(true)
                Text(step == 0 ? "Welcome to NotchApp" : "A few permissions")
                    .font(.system(size: 24, weight: .bold))
                Text(step == 0 ? "Your notch becomes a search bar and more. Pick what you'd like in it: you can change any of it later in Settings."
                               : "macOS asks before NotchApp can do some things. Grant them now, or when a feature first needs one.")
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.soft)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .padding(.top, 36)
            .padding(.bottom, 18)

            ScrollView {
                if step == 0 {
                    FeaturePicker().padding(.horizontal, 28).padding(.bottom, 12)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        group(.essential, note: "Needed for most of what makes NotchApp useful.")
                        group(.recommended, note: "Grant these now or when you first need them.")
                        group(.optional, note: "Each one asks on its own the first time you use its feature.")
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
                }
            }

            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text("Hover over the notch, or press")
                    Text(HotKeys.combo(for: .search)?.display ?? "⌃⌥G")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1)))
                    Text("to search.")
                }
                .font(.callout)
                .foregroundStyle(Ink.soft)
                HStack(spacing: 10) {
                    if step == 1 {
                        Button("Back") { withAnimation(.snappy) { step = 0 } }
                            .buttonStyle(.capsule)
                            .controlSize(.large)
                    }
                    Button {
                        if step == 0 { withAnimation(.snappy) { step = 1 } } else { done() }
                    } label: {
                        Text(step == 0 ? "Continue" : permissions.essentialsGranted ? "Start Using NotchApp" : "Continue Without Accessibility")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.capsuleProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .background(.bar)
        }
        .frame(width: 560, height: 680)
        .onAppear { permissions.watch(true) }
        .onDisappear { permissions.watch(false) }
    }

    private func group(_ level: Permissions.Level, note: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(level.rawValue).font(.system(size: 13, weight: .bold))
                Text(note).font(.caption).foregroundStyle(Ink.soft)
            }
            VStack(spacing: 0) {
                let kinds = Permissions.Kind.allCases.filter { Permissions.info($0).level == level }
                ForEach(Array(kinds.enumerated()), id: \.element) { i, kind in
                    PermissionCard(kind: kind)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    if i < kinds.count - 1 { Divider().padding(.leading, 54) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        }
    }
}

/// The welcome window's first step: what the notch is for. Each tile switches the features behind it
/// on or off (Search is always there), so a new notch starts with only what the person wants.
private struct FeaturePicker: View {
    @EnvironmentObject private var s: AppSettings

    private struct Feature: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let isOn: (AppSettings) -> Bool
        let set: (AppSettings, Bool) -> Void
    }

    private let features: [Feature] = [
        Feature(id: "music", icon: "music.note", title: "Music", detail: "What's playing, beside the notch and on Home",
                isOn: { $0.musicEnabled }, set: { $0.musicEnabled = $1 }),
        Feature(id: "files", icon: "tray.full", title: "Files", detail: "A shelf to drop files on, and recent downloads",
                isOn: { $0.shelfEnabled }, set: { $0.shelfEnabled = $1; $0.downloadsEnabled = $1 }),
        Feature(id: "day", icon: "calendar", title: "Your day", detail: "Calendar, meeting alerts with Join, weather",
                isOn: { $0.calendarEnabled }, set: { $0.calendarEnabled = $1 }),
        Feature(id: "tasks", icon: "checklist", title: "Tasks & notes", detail: "A to-do list and a scratchpad",
                isOn: { $0.tasksEnabled }, set: { $0.tasksEnabled = $1; $0.notesEnabled = $1 }),
        Feature(id: "clipboard", icon: "doc.on.clipboard", title: "Clipboard history", detail: "What you copied, encrypted on this Mac",
                isOn: { $0.clipboardHistory }, set: { $0.clipboardHistory = $1 }),
        Feature(id: "notifications", icon: "bell.badge", title: "Notifications", detail: "Messages in the notch, with Reply",
                isOn: { $0.notificationMirror != .off }, set: { $0.notificationMirror = $1 ? .chats : .off }),
        Feature(id: "mac", icon: "gauge.with.dots.needle.33percent", title: "Your Mac", detail: "Stats, controls, network and cleaner",
                isOn: { $0.statsEnabled }, set: { $0.statsEnabled = $1; $0.controlsEnabled = $1; $0.toolsEnabled = $1 }),
        Feature(id: "agents", icon: "terminal", title: "Coding agents", detail: "Claude Code, Codex and others: who's waiting",
                isOn: { $0.agentsEnabled }, set: { $0.agentsEnabled = $1 }),
        // The Controls tab is where they're listed.
        Feature(id: "updates", icon: "arrow.down.circle", title: "App updates", detail: "Asks Homebrew and your other apps' sites every six hours",
                isOn: { $0.updateChecks }, set: { $0.updateChecks = $1; if $1 { $0.controlsEnabled = true } }),
    ]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(features) { feature in
                let on = feature.isOn(s)
                Button { feature.set(s, !on) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: feature.icon)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(on ? Color.accentColor : Ink.soft)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.title).font(.system(size: 13, weight: .semibold))
                            Text(feature.detail).font(.caption).foregroundStyle(Ink.soft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? Color.accentColor : Ink.soft)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(on ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(on ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isSelected] : [])
                .accessibilityHint(on ? "On. Click to turn off." : "Off. Click to turn on.")
            }
        }
    }
}
