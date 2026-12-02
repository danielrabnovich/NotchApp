import Foundation

/// Guide's file moves, for jobs that are exact with files and fiddly with the mouse: listing a
/// folder, making one, moving, copying, renaming, and moving to the Trash. Never a permanent
/// delete, never over an existing file, and only inside the home folder (not ~/Library).
enum GuideFiles {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// `home` is the root everything must be inside (tests use a temporary one).
    nonisolated(unsafe) static var home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL

    /// "~/Downloads/a.pdf" or "/Users/…/a.pdf" as a URL inside the home folder; a reason otherwise.
    static func url(_ path: String) throws -> URL {
        let path = path.trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { throw Failure(message: "A path was empty.") }
        let expanded: String
        if path == "~" { expanded = home.path }
        else if path.hasPrefix("~/") { expanded = home.path + "/" + path.dropFirst(2) }
        else if path.hasPrefix("/") { expanded = path }
        else { throw Failure(message: "“\(path)” isn't a full path. Start it with ~/ or /.") }
        let url = URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
        let root = home.resolvingSymlinksInPath().path
        guard url.path == root || url.path.hasPrefix(root + "/") else {
            throw Failure(message: "“\(path)” is outside the home folder, which Guide doesn't touch.")
        }
        guard !url.path.hasPrefix(root + "/Library/"), url.path != root + "/Library" else {
            throw Failure(message: "“\(path)” is in ~/Library, where apps keep their data. Guide doesn't touch it.")
        }
        return url
    }

    /// "~/Downloads/a.pdf", for showing.
    static func short(_ url: URL) -> String {
        let root = home.resolvingSymlinksInPath().path
        let path = url.resolvingSymlinksInPath().path
        return path.hasPrefix(root) ? "~" + path.dropFirst(root.count) : path
    }

    // MARK: Finding

    /// The files in `folder` (not inside its subfolders) matching a name pattern ("*.pdf") and
    /// changed or made within an age ("7d", "24h", "this week"), newest first, with their dates.
    static func find(in folder: String, pattern: String?, age: String?) throws -> [String] {
        let dir = try url(folder)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure(message: "There's no folder at \(folder).")
        }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey, .isDirectoryKey, .fileSizeKey]
        let items = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        let since = age.flatMap(cutoff)
        let glob = pattern?.trimmingCharacters(in: .whitespaces).lowercased()
        let dated: [(URL, Date, Date?, Bool)] = items.compactMap { item in
            let v = try? item.resourceValues(forKeys: Set(keys))
            let modified = v?.contentModificationDate ?? .distantPast
            let created = v?.creationDate
            if let glob, !glob.isEmpty, glob != "*", fnmatch(glob, item.lastPathComponent.lowercased(), 0) != 0 { return nil }
            if let since, max(modified, created ?? .distantPast) < since { return nil }
            return (item, modified, created, v?.isDirectory ?? false)
        }
        let f = Date.FormatStyle(date: .abbreviated, time: .shortened)
        return dated.sorted { $0.1 > $1.1 }.prefix(80).map { item, modified, created, folder in
            var line = short(item) + (folder ? "/" : "")
            line += " — modified \(modified.formatted(f))"
            if let created, abs(created.timeIntervalSince(modified)) > 60 { line += ", created \(created.formatted(f))" }
            return line
        }
    }

    /// "7d", "24h", "30m", "this week", "today" as the date they reach back to.
    static func cutoff(_ age: String) -> Date? {
        let a = age.trimmingCharacters(in: .whitespaces).lowercased()
        let calendar = Calendar.current
        switch a {
        case "", "any": return nil
        case "today": return calendar.startOfDay(for: .now)
        case "this week", "week": return calendar.dateInterval(of: .weekOfYear, for: .now)?.start
        default: break
        }
        guard let unit = a.last, let n = Double(a.dropLast()) else { return nil }
        switch unit {
        case "m": return .now.addingTimeInterval(-n * 60)
        case "h": return .now.addingTimeInterval(-n * 3600)
        case "d": return .now.addingTimeInterval(-n * 86400)
        default: return nil
        }
    }

    // MARK: Changing

    /// Makes the folder (and any missing ones above it). Says so if it was already there.
    static func makeFolder(_ path: String) throws -> String {
        let dir = try url(path)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) {
            if isDir.boolValue { return "\(short(dir)) was already there" }
            throw Failure(message: "There's a file called \(short(dir)) already.")
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return "Made the folder \(short(dir))"
    }

    /// Moves (or copies) each file into `folder`, skipping any whose name is taken there.
    static func move(_ paths: [String], into folder: String, copy: Bool = false) throws -> String {
        let dest = try url(folder)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dest.path, isDirectory: &isDir), isDir.boolValue else {
            throw Failure(message: "There's no folder at \(folder). Make it first.")
        }
        var done: [String] = [], skipped: [String] = []
        for path in paths {
            let source = try url(path)
            guard FileManager.default.fileExists(atPath: source.path) else { skipped.append("\(source.lastPathComponent) (not found)"); continue }
            let target = dest.appendingPathComponent(source.lastPathComponent)
            guard !FileManager.default.fileExists(atPath: target.path) else { skipped.append("\(source.lastPathComponent) (already there)"); continue }
            if copy { try FileManager.default.copyItem(at: source, to: target) } else { try FileManager.default.moveItem(at: source, to: target) }
            done.append(source.lastPathComponent)
        }
        var out = "\(copy ? "Copied" : "Moved") \(done.count) to \(short(dest))"
        if !done.isEmpty { out += ": " + done.joined(separator: ", ") }
        if !skipped.isEmpty { out += ". Skipped " + skipped.joined(separator: ", ") }
        return out
    }

    /// Renames a file or folder in place (a name only, not a path).
    static func rename(_ path: String, to name: String) throws -> String {
        let source = try url(path)
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { throw Failure(message: "“\(name)” isn't a file name.") }
        guard FileManager.default.fileExists(atPath: source.path) else { throw Failure(message: "There's nothing at \(path).") }
        let target = source.deletingLastPathComponent().appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: target.path) else { throw Failure(message: "\(short(target)) is already taken.") }
        try FileManager.default.moveItem(at: source, to: target)
        return "Renamed \(source.lastPathComponent) to \(name)"
    }

    /// Moves each to the Trash (they can be put back from there).
    static func trash(_ paths: [String]) throws -> String {
        var done: [String] = []
        for path in paths {
            let source = try url(path)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            try FileManager.default.trashItem(at: source, resultingItemURL: nil)
            done.append(source.lastPathComponent)
        }
        return "Moved \(done.count) to the Trash" + (done.isEmpty ? "" : ": " + done.joined(separator: ", "))
    }
}
