import AppKit
import Combine

struct AppearancePreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var accent: String
    var album = false
    var glass = true
    var amount = 1.0
    var style = "smooth"
    var speed = "normal"
    var shadow = true
    var effect = "glow"

    static let defaults = [
        Self(id: UUID(uuidString: "87B98B07-44B4-4DDD-A82A-283E92AEE240")!, name: "Midnight", accent: "#829DFF", glass: false, style: "snappy", effect: "none"),
        Self(id: UUID(uuidString: "87B98B07-44B4-4DDD-A82A-283E92AEE241")!, name: "Lagoon", accent: "#29C5AC", amount: 2, effect: "shimmer"),
        Self(id: UUID(uuidString: "87B98B07-44B4-4DDD-A82A-283E92AEE242")!, name: "Apricot", accent: "#FF925F", amount: 0.5, style: "bouncy")
    ]

    @MainActor static func capture(_ name: String, from s: AppSettings) -> Self {
        Self(name: name, accent: s.customAccentHex, album: s.accentMode == .albumArt,
             glass: s.notchMaterial == .glass, amount: s.glassAmount, style: s.animationStyle.rawValue,
             speed: s.animationSpeed.rawValue, shadow: s.showShadow, effect: s.searchBarEffect.rawValue)
    }

    @MainActor func apply(to s: AppSettings) {
        s.customAccentHex = accent
        s.accentMode = album ? .albumArt : .custom
        s.notchMaterial = glass ? .glass : .black
        s.glassAmount = amount
        s.animationStyle = .init(rawValue: style) ?? .smooth
        s.animationSpeed = .init(rawValue: speed) ?? .normal
        s.showShadow = shadow
        s.searchBarEffect = .init(rawValue: effect) ?? .none
    }
}

struct NotchWorkflow: Codable, Identifiable, Equatable {
    enum Trigger: String, Codable, CaseIterable { case manual = "Manual", wake = "Mac wakes", launch = "App launches" }
    enum Action: String, Codable, CaseIterable {
        case theme = "Apply theme", layout = "Restore layout", note = "Float scratchpad", append = "Append to scratchpad"
    }
    struct Step: Codable, Identifiable, Equatable {
        var id = UUID()
        var action: Action = .note
        var value = ""
    }
    var id = UUID()
    var name = ""
    var trigger = Trigger.manual
    var bundle = ""
    var enabled = false
    var steps = [Step()]

    func matches(_ event: Trigger, bundleID: String?) -> Bool {
        enabled && trigger == event && event != .manual && (event != .launch || (!bundle.isEmpty && bundle == bundleID))
    }
}

@MainActor
final class WorkflowStore: NSObject, ObservableObject {
    static let shared = WorkflowStore()
    @Published var themes: [AppearancePreset] { didSet { save(themes, "appearancePresets") } }
    @Published var layouts: [SavedLayout] { didSet { save(layouts, "windowLayouts") } }
    @Published var workflows: [NotchWorkflow] { didSet { save(workflows, "workflows") } }
    @Published var status = ""
    @Published private(set) var running = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func read<T: Decodable>(_ key: String, _ fallback: [T]) -> [T] {
            guard let saved = SavedData.list(T.self, in: defaults, key: key, name: key) else { return fallback }
            return saved.items.isEmpty && saved.lost ? fallback : saved.items
        }
        themes = read("appearancePresets", AppearancePreset.defaults)
        layouts = read("windowLayouts", [])
        workflows = read("workflows", [])
        super.init()
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(event(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(event(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
    }

    @objc private func event(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let trigger: NotchWorkflow.Trigger = note.name == NSWorkspace.didWakeNotification ? .wake : .launch
        let matches = workflows.filter { $0.matches(trigger, bundleID: app?.bundleIdentifier) }
        guard !matches.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for flow in matches where workflows.contains(flow) { enqueue(flow) }
        }
    }

    func valid(_ step: NotchWorkflow.Step) -> Bool {
        switch step.action {
        case .note: true
        case .append: !step.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .layout: layouts.contains { $0.id.uuidString == step.value }
        case .theme: themes.contains { $0.id.uuidString == step.value }
        }
    }

    func used(_ id: UUID) -> Bool {
        workflows.contains { flow in flow.steps.contains { $0.value == id.uuidString && [.layout, .theme].contains($0.action) } }
    }

    private var queue: [NotchWorkflow] = []
    func enqueue(_ flow: NotchWorkflow) {
        queue.append(flow)
        guard !running else { return }
        running = true
        Task {
            while !queue.isEmpty { await execute(queue.removeFirst()) }
            running = false
        }
    }

    private func execute(_ flow: NotchWorkflow) async {
        var warning = false
        defer {
            ActivityCenter.shared.show(.notice(title: "Workflows & Layouts", detail: status,
                                                icon: "arrow.triangle.branch", tone: warning ? .warning : .info), for: 3)
        }
        guard !flow.steps.isEmpty, flow.steps.allSatisfy(valid) else { warning = true; status = "Check the steps in \(flow.name)."; return }
        if flow.steps.contains(where: { $0.action == .layout }), !AXIsProcessTrusted() {
            warning = true
            status = "Allow Accessibility to restore layouts."
            return
        }
        status = "Running \(flow.name)…"
        var results: [String] = []
        for step in flow.steps {
            switch step.action {
            case .note: FloatingNote.shared.show()
            case .append:
                let store = ScratchpadStore.shared
                store.text += (store.text.isEmpty || store.text.hasSuffix("\n") ? "" : "\n") + step.value
            case .theme:
                themes.first { $0.id.uuidString == step.value }?.apply(to: .shared)
            case .layout:
                guard let layout = layouts.first(where: { $0.id.uuidString == step.value }) else { continue }
                let count = await WindowManager.restoreLayout(layout)
                if count < layout.windows.count { warning = true }
                results.append("\(count) of \(layout.windows.count) windows restored")
            }
        }
        status = ([flow.name] + (results.isEmpty ? ["Done"] : results)).joined(separator: " · ")
    }

    func restore(_ layout: SavedLayout) {
        enqueue(NotchWorkflow(name: layout.name, steps: [.init(action: .layout, value: layout.id.uuidString)]))
    }

    func commands(_ query: String) -> [Command]? {
        let parts = query.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let prefix = parts.first?.lowercased() else { return nil }
        let term = parts.count > 1 ? String(parts[1]) : ""
        var rows: [Command] = []
        func add(_ name: String, _ icon: String, _ action: @escaping @MainActor () -> Void) {
            guard term.isEmpty || name.localizedCaseInsensitiveContains(term) else { return }
            rows.append(Command(action: .perform(.init(id: prefix + name) { action(); return nil }),
                                title: name, icon: icon, verb: "Run"))
        }
        var pane = SettingsPane.workflows
        switch prefix {
        case "theme":
            pane = .appearance
            for theme in themes { add(theme.name, "paintpalette") { theme.apply(to: .shared) } }
        case "layout":
            for layout in layouts { add(layout.name, "rectangle.split.2x1") { self.restore(layout) } }
        case "workflow":
            for flow in workflows { add(flow.name, "arrow.triangle.branch") { self.enqueue(flow) } }
        default: return nil
        }
        rows.append(Command(action: .settingsPane(pane), title: "Manage " + pane.title, icon: "gearshape", verb: "Open",
                            isMiss: rows.isEmpty && !term.isEmpty))
        return rows
    }
}
