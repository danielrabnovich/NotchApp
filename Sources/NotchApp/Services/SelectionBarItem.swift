import AppKit

/// A button on the bar over selected text: one of the built-in actions or one of your AI Commands.
/// Stored by id ("copy", "cmd:<uuid>") in `AppSettings.selectionBarItems`, in the bar's order.
enum SelectionBarItem: Hashable, Identifiable {
    case ask, copy, search, translate, addTask
    case command(UUID)

    /// The most the bar shows: past this it stops reading as a glance.
    static let limit = 9

    static let builtIns: [SelectionBarItem] = [.ask, .copy, .search, .translate, .addTask]

    var id: String {
        switch self {
        case .ask: "ask"
        case .copy: "copy"
        case .search: "search"
        case .translate: "translate"
        case .addTask: "task"
        case .command(let id): "cmd:" + id.uuidString
        }
    }

    init?(id: String) {
        switch id {
        case "ask": self = .ask
        case "copy": self = .copy
        case "search": self = .search
        case "translate": self = .translate
        case "task": self = .addTask
        default:
            guard id.hasPrefix("cmd:"), let uuid = UUID(uuidString: String(id.dropFirst(4))) else { return nil }
            self = .command(uuid)
        }
    }

    var isCommand: Bool { if case .command = self { true } else { false } }

    /// Translate needs macOS 15's translator.
    var isAvailable: Bool {
        if case .translate = self { if #available(macOS 15, *) { return true } else { return false } }
        return true
    }

    @MainActor func command(in commands: [AICommand]) -> AICommand? {
        guard case .command(let id) = self else { return nil }
        return commands.first { $0.id == id }
    }

    @MainActor func title(in commands: [AICommand]) -> String {
        switch self {
        case .ask: "Ask about this"
        case .copy: "Copy"
        case .search: "Search in the notch"
        case .translate: "Translate"
        case .addTask: "Add as a task"
        case .command: command(in: commands)?.name ?? "AI Command"
        }
    }

    @MainActor func icon(in commands: [AICommand]) -> String {
        switch self {
        case .ask: "sparkles"
        case .copy: "doc.on.doc"
        case .search: "magnifyingglass"
        case .translate: "translate"
        case .addTask: "checklist"
        case .command: command(in: commands)?.icon ?? "wand.and.stars"
        }
    }

    /// What it does, for Settings.
    @MainActor func detail(in commands: [AICommand]) -> String {
        switch self {
        case .ask: "Ask a question about the text, answered right there"
        case .copy: "Copy the text"
        case .search: "Search for it in the notch"
        case .translate: "Translate it with Apple's translator, and replace it if you like"
        case .addTask: "Make it a task in the notch"
        case .command: command(in: commands).map { $0.output == .replace ? "Replaces the text with the result" : "Shows the result in the notch" } ?? ""
        }
    }

    /// The bar as set in Settings: items that still exist and work on this Mac, in order. Until it's
    /// been edited, the built-ins (but adding a task) and the first four AI Commands, as before.
    @MainActor static func current() -> [SelectionBarItem] {
        current(settings: AppSettings.shared, commands: AICommandStore.shared.commands)
    }

    @MainActor static func current(settings: AppSettings, commands: [AICommand]) -> [SelectionBarItem] {
        let ids = settings.selectionBarItems ?? defaultIDs(commands: commands)
        var seen = Set<String>()
        return ids.compactMap(SelectionBarItem.init(id:)).filter { item in
            guard seen.insert(item.id).inserted, item.isAvailable else { return false }
            return !item.isCommand || item.command(in: commands) != nil
        }.prefix(limit).map { $0 }
    }

    static func defaultIDs(commands: [AICommand]) -> [String] {
        [SelectionBarItem.ask, .copy, .search, .translate].map(\.id) + commands.prefix(4).map { SelectionBarItem.command($0.id).id }
    }
}
