import Foundation
import NotchKit

/// File changes Guide has proposed (renames, moves into a folder, new folders), checked and laid
/// out old → new so they can be OK'd as a whole before anything on disk changes.
///
/// Only what can be put back: nothing is deleted, nothing is written over an existing file, and
/// everything stays inside the home folder (not ~/Library), by `GuideFiles.url`. Once done, the
/// list can be undone while every change is still where it left it.
@MainActor
final class GuideFileJob: ObservableObject, Identifiable {
    struct Change: Identifiable, Equatable {
        enum Kind: Equatable { case rename, move, makeFolder }
        let id = UUID()
        let kind: Kind
        /// What's there now (nil for a new folder).
        let source: URL?
        /// Where it ends up.
        let target: URL
        /// Why it can't be done; such changes are shown, and skipped.
        var problem: String?
        var done = false
    }

    enum State: Equatable {
        case proposed
        case done(String)
        case undone(String)
        case cancelled
    }

    let id = UUID()
    @Published private(set) var changes: [Change]
    @Published private(set) var state: State = .proposed

    var doable: [Change] { changes.filter { $0.problem == nil } }

    init(changes: [Change]) { self.changes = changes }

    /// The changes asked for by these tags (FIND tags are ignored), each checked. Nil when there are none.
    static func plan(_ tags: [GuideReply.FileTag]) -> GuideFileJob? {
        var changes: [Change] = []
        let fm = FileManager.default
        var newFolders: Set<String> = []
        // Paths taken by an earlier change in the list, and paths already moved or renamed by one.
        var claimed: Set<String> = []
        var moved: Set<String> = []
        func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() } // APFS is case-insensitive

        for tag in tags {
            switch tag {
            case .find:
                continue
            case .makeFolder(let path):
                guard let url = try? GuideFiles.url(path) else {
                    changes.append(Change(kind: .makeFolder, source: nil, target: GuideFiles.home.appendingPathComponent(path), problem: reason(path)))
                    continue
                }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
                    if !isDir.boolValue { changes.append(Change(kind: .makeFolder, source: nil, target: url, problem: "A file has that name")) }
                    continue // already there: nothing to do
                }
                guard !newFolders.contains(key(url)) else { continue }
                newFolders.insert(key(url))
                claimed.insert(key(url))
                changes.append(Change(kind: .makeFolder, source: nil, target: url))
            case let .rename(path, name):
                var name = name.trimmingCharacters(in: .whitespaces)
                guard let source = try? GuideFiles.url(path) else {
                    changes.append(Change(kind: .rename, source: URL(fileURLWithPath: path), target: URL(fileURLWithPath: name), problem: reason(path)))
                    continue
                }
                // "Filament 1" for "x.opus" keeps its kind: the extension stays unless a new one is given.
                if (name as NSString).pathExtension.isEmpty, !source.pathExtension.isEmpty, !source.hasDirectoryPath, !isFolder(source) {
                    name += "." + source.pathExtension
                }
                let target = source.deletingLastPathComponent().appendingPathComponent(name)
                var change = Change(kind: .rename, source: source, target: target)
                change.problem = check(source: source, target: target, name: name, claimed: claimed, moved: moved, key: key)
                if change.problem == nil { claimed.insert(key(target)); moved.insert(key(source)) }
                changes.append(change)
            case let .move(paths, folder):
                let dest = try? GuideFiles.url(folder)
                var destProblem: String?
                if let dest {
                    var isDir: ObjCBool = false
                    let exists = fm.fileExists(atPath: dest.path, isDirectory: &isDir) && isDir.boolValue
                    if !exists, !newFolders.contains(key(dest)) { destProblem = "There's no folder \(GuideFiles.short(dest))" }
                } else {
                    destProblem = reason(folder)
                }
                for path in paths {
                    guard let source = try? GuideFiles.url(path) else {
                        changes.append(Change(kind: .move, source: URL(fileURLWithPath: path), target: URL(fileURLWithPath: folder), problem: reason(path)))
                        continue
                    }
                    let target = (dest ?? URL(fileURLWithPath: folder)).appendingPathComponent(source.lastPathComponent)
                    var change = Change(kind: .move, source: source, target: target)
                    change.problem = destProblem ?? check(source: source, target: target, name: source.lastPathComponent,
                                                          claimed: claimed, moved: moved, key: key)
                    if change.problem == nil { claimed.insert(key(target)); moved.insert(key(source)) }
                    changes.append(change)
                }
            }
        }
        // A folder that only exists for moves that can't happen isn't worth making.
        let usedFolders = Set(changes.filter { $0.kind == .move && $0.problem == nil }.map { key($0.target.deletingLastPathComponent()) })
        let movesInList = changes.contains { $0.kind != .makeFolder }
        changes.removeAll { $0.kind == .makeFolder && $0.problem == nil && movesInList && !usedFolders.contains(key($0.target)) }
        return changes.isEmpty ? nil : GuideFileJob(changes: Array(changes.prefix(200)))
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func reason(_ path: String) -> String {
        do { _ = try GuideFiles.url(path); return "Can't use \(path)" } catch { return error.localizedDescription }
    }

    private static func check(source: URL, target: URL, name: String, claimed: Set<String>, moved: Set<String>,
                              key: (URL) -> String) -> String? {
        let fm = FileManager.default
        if name.isEmpty || name.contains("/") || name.hasPrefix(".") || name.contains(":") { return "“\(name)” isn't a file name" }
        guard fm.fileExists(atPath: source.path) else { return "It isn't there" }
        if moved.contains(key(source)) { return "Already changed above" }
        if source.standardizedFileURL.path == target.standardizedFileURL.path { return "Already has that name" }
        if claimed.contains(key(target)) { return "Another file above gets that name" }
        // A name that differs only in case is the same file on APFS: allowed (a case-only rename).
        if fm.fileExists(atPath: target.path), key(source) != key(target) { return "\(target.lastPathComponent) is already there" }
        if moved.contains(key(target)) { return "Another file above has that name now" }
        return nil
    }

    // MARK: Doing it

    /// Makes the changes that can be made, in order (new folders first), checking each again just
    /// before. Says what happened in a sentence.
    @discardableResult
    func apply() -> String {
        guard state == .proposed else { return summary }
        let fm = FileManager.default
        let order = changes.indices.filter { changes[$0].kind == .makeFolder } + changes.indices.filter { changes[$0].kind != .makeFolder }
        for i in order where changes[i].problem == nil {
            let change = changes[i]
            do {
                switch change.kind {
                case .makeFolder:
                    try fm.createDirectory(at: change.target, withIntermediateDirectories: true)
                case .rename, .move:
                    guard let source = change.source, fm.fileExists(atPath: source.path) else { changes[i].problem = "It wasn't there any more"; continue }
                    let caseOnly = source.path.lowercased() == change.target.path.lowercased()
                    if fm.fileExists(atPath: change.target.path), !caseOnly { changes[i].problem = "\(change.target.lastPathComponent) was there by then"; continue }
                    try fm.moveItem(at: source, to: change.target)
                }
                changes[i].done = true
            } catch {
                changes[i].problem = error.localizedDescription
            }
        }
        state = .done(Self.describe(changes, undone: false))
        return summary
    }

    /// Puts back what was done, last first, where nothing has taken its old place since. Folders
    /// Guide made are taken away only if they're empty again.
    @discardableResult
    func undo() -> String {
        guard case .done = state else { return summary }
        let fm = FileManager.default
        for i in changes.indices.reversed() where changes[i].done {
            let change = changes[i]
            switch change.kind {
            case .makeFolder:
                if let items = try? fm.contentsOfDirectory(atPath: change.target.path), items.isEmpty {
                    try? fm.removeItem(at: change.target)
                    changes[i].done = false
                }
            case .rename, .move:
                guard let source = change.source, fm.fileExists(atPath: change.target.path) else { continue }
                let caseOnly = source.path.lowercased() == change.target.path.lowercased()
                guard caseOnly || !fm.fileExists(atPath: source.path) else { continue }
                if (try? fm.moveItem(at: change.target, to: source)) != nil { changes[i].done = false }
            }
        }
        state = .undone(Self.describe(changes, undone: true))
        return summary
    }

    func cancel() {
        guard state == .proposed else { return }
        state = .cancelled
    }

    var summary: String {
        switch state {
        case .proposed: "Waiting for an OK: " + Self.verb(changes)
        case .done(let s), .undone(let s): s
        case .cancelled: "Cancelled. Nothing was changed."
        }
    }

    /// "Rename 7 files", "Move 3 files and rename 2", for the button.
    var actionTitle: String { Self.verb(doable).prefix(1).uppercased() + Self.verb(doable).dropFirst() }

    private static func verb(_ changes: [Change]) -> String {
        let renames = changes.filter { $0.kind == .rename }.count
        let moves = changes.filter { $0.kind == .move }.count
        let folders = changes.filter { $0.kind == .makeFolder }.count
        var parts: [String] = []
        if renames > 0 { parts.append("rename \(renames) \(renames == 1 ? "file" : "files")") }
        if moves > 0 { parts.append("move \(moves) \(moves == 1 ? "file" : "files")") }
        if folders > 0 { parts.append("make \(folders == 1 ? "a folder" : "\(folders) folders")") }
        return parts.isEmpty ? "nothing to do" : parts.joined(separator: " and ")
    }

    private static func describe(_ changes: [Change], undone: Bool) -> String {
        let done = changes.filter(\.done)
        let skipped = changes.filter { $0.problem != nil }
        if undone {
            let left = done.count
            return left == 0 ? "Undone. Everything is back as it was." : "Undid most of it; \(left) couldn't be put back."
        }
        guard !done.isEmpty else { return "Nothing was changed" + (skipped.isEmpty ? "." : ": " + (skipped.first?.problem ?? "") + ".") }
        let renamed = done.filter { $0.kind == .rename }.count, movedCount = done.filter { $0.kind == .move }.count
        var parts: [String] = []
        if renamed > 0 { parts.append("renamed \(renamed) \(renamed == 1 ? "file" : "files")") }
        if movedCount > 0 { parts.append("moved \(movedCount) \(movedCount == 1 ? "file" : "files")") }
        if parts.isEmpty { parts.append("made the folder") }
        var out = "Done: " + parts.joined(separator: " and ")
        if let folder = done.first(where: { $0.kind != .makeFolder })?.target.deletingLastPathComponent() {
            out += " in \(GuideFiles.short(folder))"
        }
        out += "."
        if !skipped.isEmpty { out += " Skipped \(skipped.count)." }
        return out
    }

    /// The list as lines, old → new, for the chat history.
    var transcript: String {
        changes.map { c in
            let line: String = switch c.kind {
            case .makeFolder: "New folder \(GuideFiles.short(c.target))"
            case .rename: "\(c.source?.lastPathComponent ?? "") → \(c.target.lastPathComponent)"
            case .move: "\(c.source?.lastPathComponent ?? "") → \(GuideFiles.short(c.target.deletingLastPathComponent()))/"
            }
            return "• " + line + (c.problem.map { " (skipped: \($0))" } ?? "")
        }.joined(separator: "\n")
    }
}
