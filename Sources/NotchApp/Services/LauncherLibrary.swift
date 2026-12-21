import AppKit
import Combine

struct LauncherItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case snippet = "Snippet", quicklink = "Quicklink"
        var prefix: String { self == .snippet ? "snip" : "link" }
        var icon: String { self == .snippet ? "text.quote" : "link" }
    }

    var id = UUID()
    var kind: Kind
    var keyword = ""
    var content = ""

    var invocation: String { "\(kind.prefix) \(keyword)" }
    var needsInput: Bool { content.contains("{query}") }

    func validationError(in items: [Self]) -> String? {
        guard !keyword.isEmpty, keyword.allSatisfy({ $0.isLetter || $0.isNumber || "-_".contains($0) }) else {
            return "Use letters, numbers, hyphens or underscores for the keyword."
        }
        if items.contains(where: { $0.id != id && $0.kind == kind && $0.keyword.lowercased() == keyword.lowercased() }) {
            return "That keyword is already in use."
        }
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter some content." }
        if kind == .quicklink && destination(input: "example") == nil {
            return "Use an HTTPS URL. Place {query} in the path or search parameters."
        }
        return nil
    }

    func destination(input: String) -> URL? {
        // Keep substitutions out of the authority and encode a single parameter or path segment.
        guard content.lowercased().hasPrefix("https://"),
              !content.contains(where: { $0.isWhitespace || $0 == "\\" }),
              !content.dropFirst(8).prefix(while: { !"/?#".contains($0) }).contains("{query}"),
              let encoded = input.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: content.replacingOccurrences(of: "{query}", with: encoded),
                            encodingInvalidCharacters: false),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    func expanded(input: String, now: Date = Date()) -> String {
        content.replacingOccurrences(of: "{date}", with: now.formatted(date: .numeric, time: .omitted))
            .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
            .replacingOccurrences(of: "{query}", with: input)
    }
}

@MainActor
final class LauncherLibrary: ObservableObject {
    static let shared = LauncherLibrary()
    private let defaults: UserDefaults
    private let key = "launcherLibrary.v1"
    @Published private(set) var items: [LauncherItem]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([LauncherItem].self, from: $0) } ?? []
    }

    func save(_ item: LauncherItem) {
        guard item.validationError(in: items) == nil else { return }
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        else { items.append(item) }
        persist()
    }

    func remove(_ item: LauncherItem) {
        items.removeAll { $0.id == item.id }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(items), forKey: key)
    }

    func commands(_ query: String) -> [Command]? {
        let parts = query.split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first?.lowercased(),
              let kind = LauncherItem.Kind.allCases.first(where: {
                  [$0.prefix, $0.rawValue.lowercased(), $0.rawValue.lowercased() + "s"].contains(first)
              }) else { return nil }
        let term = parts.count > 1 ? parts[1].lowercased() : ""
        let input = parts.count > 2 ? String(parts[2]) : ""
        let matches = items.filter {
            $0.kind == kind && (term.isEmpty || $0.keyword.lowercased().hasPrefix(term))
                && (input.isEmpty || ($0.needsInput && $0.keyword.lowercased() == term))
        }.sorted {
            if $0.keyword.count != $1.keyword.count { return $0.keyword.count < $1.keyword.count }
            return $0.keyword.localizedStandardCompare($1.keyword) == .orderedAscending
        }
        var rows = matches.compactMap { item -> Command? in
            if item.needsInput && input.isEmpty {
                return Command(action: .template(item.invocation + " "), title: item.invocation,
                               subtitle: "Add text after the keyword", icon: kind.icon, verb: "Fill")
            }
            if kind == .quicklink {
                guard let url = item.destination(input: input) else { return nil }
                return Command(action: .openURL(url), title: item.invocation, subtitle: url.absoluteString,
                               icon: kind.icon, verb: "Open")
            }
            let copy = Command.Closure(id: item.id.uuidString) {
                let board = NSPasteboard.general
                board.clearContents()
                return board.setString(item.expanded(input: input), forType: .string) ? "Snippet copied" : "Couldn’t copy snippet"
            }
            return Command(action: .perform(copy), title: item.invocation, subtitle: String(item.expanded(input: input).prefix(100)),
                           icon: kind.icon, verb: "Copy")
        }
        rows.append(Command(action: .settingsPane(.library), title: "Manage Snippets & Quicklinks",
                            subtitle: rows.isEmpty ? "No matches · Create or edit a keyword" : "Open Settings",
                            icon: "gearshape", verb: "Open", isMiss: rows.isEmpty && !term.isEmpty))
        return rows
    }
}
