import Foundation

/// What a background agent may reach, worked out from its task before it starts (the person OK'd that
/// text). An agent reads web pages, and a page can carry instructions of its own; so one that can see
/// something private (files, the calendar, notes) can't fetch any address it likes, and one that can
/// roam the web sees nothing private. Neither can carry anything out.
struct AgentAccess: Equatable {
    /// Folders it may read, besides its own.
    var folders: [URL] = []
    /// Reads the calendar, tasks and notes through NotchApp's tools.
    var apps = false
    /// Sites named in the task.
    var sites: [String] = []

    /// Sees something of theirs: the web is then only a search, and the sites the task names.
    var isPrivate: Bool { apps || !folders.isEmpty }

    /// `allowApps`: their setting for the calendar, tasks and notes.
    init(task: String, allowApps: Bool, home: URL = GuideFiles.home) {
        folders = Self.folders(in: task, home: home)
        apps = allowApps && Self.mentionsApps(task)
        sites = Self.sites(in: task)
    }

    // MARK: - From the task

    /// Paths written in the task ("~/Downloads/a.pdf" gives its folder), and the everyday folders by name.
    private static func folders(in task: String, home: URL) -> [URL] {
        var found: [URL] = []
        func add(_ url: URL) {
            let url = url.standardizedFileURL.resolvingSymlinksInPath()
            guard isAllowed(url, home: home), !found.contains(url) else { return }
            found.append(url)
        }
        for name in ["Downloads", "Desktop", "Documents", "Pictures", "Movies", "Music"] {
            // "in Downloads", "my desktop folder": not "movies to watch" or "draft two documents".
            let pattern = #"\b(?:in|on|from|inside|to|my|their|your|the user's)\s+(?:(?:my|their|your|the)\s+)?\#(name)\b(?=\s*(?:folder|directory|$|[.,;:!?)]|and\b|for\b|that\b|from\b|into\b|to\b|by\b|which\b|with\b|on\b))|\b\#(name)\s+(?:folder|directory)\b"#
            if task.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { add(home.appendingPathComponent(name)) }
        }
        // Quoted paths may hold spaces; a bare one ends at the first.
        for match in task.matches(of: #/["“'‘`]((?:~|\/Users)\/[^"”'’`\n]+)["”'’`]|((?:~|\/Users)\/[^\s"”'’`,;)]+)/#) {
            let raw = String(match.output.1 ?? match.output.2 ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
            var url = URL(fileURLWithPath: raw.hasPrefix("~/") ? home.path + String(raw.dropFirst(1)) : raw)
            // The longest part of it that's there: a bare path with a space in it is cut short.
            var isFolder: ObjCBool = false
            while url.pathComponents.count > 1, !FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) || !isFolder.boolValue {
                url.deleteLastPathComponent()
            }
            add(url)
        }
        return found
    }

    /// A folder inside home: never home itself, ~/Library, or anything hidden (~/.ssh).
    private static func isAllowed(_ url: URL, home: URL) -> Bool {
        let root = home.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard url.path.hasPrefix(root) else { return false }
        let inside = url.path.dropFirst(root.count).split(separator: "/")
        return !inside.isEmpty && inside.first?.lowercased() != "library" && !inside.contains { $0.hasPrefix(".") }
    }

    private static func mentionsApps(_ task: String) -> Bool {
        // Theirs, not "events in Tokyo" or "take notes on".
        task.range(of: #"\bcalendar\b|\bto-?do list\b|\bfree time\b|\b(?:my|their|your|user['’]s)\s+(?:\w+\s+){0,2}(?:schedule|appointments?|meetings?|events?|agenda|to-?dos?|tasks?|notes?|day|week|plans|availability)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func sites(in task: String) -> [String] {
        var found: [String] = []
        for match in task.matches(of: #/https?://([A-Za-z0-9.-]+)/#.ignoresCase()) {
            let host = String(match.output.1).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if host.contains("."), !found.contains(host) { found.append(host) }
        }
        return found
    }

    // MARK: - For Claude Code

    /// Never read, wherever they are: keys, passwords and settings that hold them.
    static let denied = [".env", ".env.*", "*.pem", "*.key", "*.p8", "*.p12", "*.pfx", "*.kdbx", "*.keychain", "*.keychain-db", "id_rsa*", "id_ed25519*",
                         "id_ecdsa*", ".netrc", ".npmrc", ".pypirc", ".git-credentials", "credentials.json"].map { "Read(//**/\($0))" }
        + [".ssh", ".aws", ".gnupg", ".kube", ".docker", ".config", ".claude", ".codex"].map { "Read(//**/\($0)/**)" }
        + ["Keychains", "Cookies", "Messages", "Mail", "Safari", "Containers", "Group Containers"].map { "Read(~/Library/\($0)/**)" }

    /// Tools that run without being asked about. Reading isn't among them: Claude Code reads its working
    /// folders (its own, and `--add-dir`) without a rule, and "Read" here would open the whole disk.
    var rules: [String] {
        ["WebSearch"] + (isPrivate ? sites.map { "WebFetch(domain:\($0))" } : ["WebFetch"]) + ["Write(./**)", "Edit(./**)"]
    }

    /// Everything else it's started with.
    var arguments: [String] {
        let settings: [String: Any] = ["permissions": ["blockReadsOutsideWorkingDirectories": true, "blockWritesOutsideWorkingDirectories": true,
                                                       "deny": Self.denied]]
        let json = (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return ["--settings", json] + folders.flatMap { ["--add-dir", $0.path] }
    }

    /// The same, in words, for the agent's instructions.
    var note: String {
        let files = folders.isEmpty ? "You can't read files on this Mac, except the ones you make."
            : "You can read files in: \(folders.map { GuideFiles.short($0) }.joined(separator: ", ")). Nothing else on this Mac."
        let web = !isPrivate ? "You can search and read the web."
            : "You can search the web, and open pages on \(sites.isEmpty ? "no other site, because this job reads something private" : sites.joined(separator: ", ") + " only")."
        return files + " " + web + " If the task needs more than that, do what you can and say which folder or site they'd have to name."
    }
}
