import AppKit
import SwiftUI

/// Removes an app together with the support files it left in ~/Library: everything goes to the
/// Trash, so it can be put back.
@MainActor
final class AppUninstaller: ObservableObject {
    static let shared = AppUninstaller()

    struct Target: Equatable {
        let appURL: URL
        let name: String
        let bundleID: String?
        var appSize: Int64
        var leftovers: [Cleaner.Item]
        var total: Int64 { appSize + leftovers.reduce(0) { $0 + $1.size } }
    }

    @Published private(set) var target: Target?
    @Published private(set) var searching = false
    @Published private(set) var removing = false
    @Published var excluded: Set<URL> = []
    @Published var message: String?

    private init() {}

    /// An app's files to draw (ScreenRenders).
    func preview(_ target: Target?, message: String? = nil) {
        self.target = target
        self.message = message
    }

    /// Places apps keep their data, relative to ~/Library.
    nonisolated private static let locations = ["Application Support", "Caches", "Preferences", "Containers", "Group Containers",
                                    "Saved Application State", "Logs", "HTTPStorages", "WebKit", "Cookies",
                                    "LaunchAgents", "Application Scripts", "Preferences/ByHost"]

    func inspect(_ appURL: URL) {
        guard appURL.pathExtension == "app" else {
            message = "Drop an app (.app) to uninstall it"
            return
        }
        let path = appURL.resolvingSymlinksInPath().path
        guard !path.hasPrefix("/System/"), path != Bundle.main.bundleURL.path else {
            message = "That app is part of macOS"
            return
        }
        let bundle = Bundle(url: appURL)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let bundleID = bundle?.bundleIdentifier
        message = nil
        excluded = []
        searching = true
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            target = Target(appURL: appURL, name: name, bundleID: bundleID, appSize: 0, leftovers: [])
        }
        Task {
            async let size = Task.detached { Cleaner.allocatedSize(appURL) }.value
            async let found = Task.detached { Self.leftovers(of: appURL, name: name, bundleID: bundleID) }.value
            let (appSize, (leftovers, otherCopy)) = await (size, found)
            guard target?.appURL == appURL else { return }
            target = Target(appURL: appURL, name: name, bundleID: bundleID, appSize: appSize, leftovers: leftovers)
            // A vendor's apps share these folders: yours to tick.
            excluded = Set(leftovers.map(\.url).filter { $0.deletingLastPathComponent().lastPathComponent == "Group Containers" })
            if let otherCopy {
                message = "\(name) is also in \(otherCopy.deletingLastPathComponent().lastPathComponent), so its settings and data stay"
            }
            searching = false
        }
    }

    /// Finds an installed app by name ("uninstall slack").
    func inspect(named name: String) -> Bool {
        guard let hit = AppIndex.shared.search(name, limit: 1).first, hit.score >= 70 else { return false }
        inspect(hit.app.url)
        return true
    }

    func cancel() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { target = nil }
        searching = false
        message = nil
    }

    var isRunning: Bool {
        !running.isEmpty
    }

    /// This very copy, running: another copy of the same app is left alone.
    private var running: [NSRunningApplication] {
        guard let target, let id = target.bundleID else { return [] }
        let path = target.appURL.resolvingSymlinksInPath().path
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.bundleURL?.resolvingSymlinksInPath().path == path }
    }

    func uninstall() {
        guard let target, !removing else { return }
        let wasRunning = isRunning
        running.forEach { $0.terminate() }
        removing = true
        let urls = [target.appURL] + target.leftovers.map(\.url).filter { !excluded.contains($0) }
        // Give a quitting app a moment to let go of its files.
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasRunning ? 1.5 : 0)) {
            // NSWorkspace asks for an administrator password itself when the app needs one.
            NSWorkspace.shared.recycle(urls) { moved, error in
                Task { @MainActor in
                    let shared = AppUninstaller.shared
                    shared.removing = false
                    if moved[target.appURL] == nil {
                        shared.message = error.map { "Couldn't remove \(target.name): \($0.localizedDescription)" } ?? "Couldn't remove \(target.name)"
                        return
                    }
                    ActivityCenter.shared.show(.notice(title: "Uninstalled \(target.name)", detail: "\(formatBytes(target.total)) to the Trash",
                                                       icon: "trash.fill"), for: 4)
                    shared.cancel()
                    AppIndex.shared.refreshIfNeeded()
                }
            }
        }
    }

    /// An app on this Mac, as far as telling whose files are whose goes.
    struct Installed: Equatable {
        let url: URL
        let name: String
        let bundleID: String
    }

    /// Whether a file in ~/Library/<location> belongs to the app: named by its bundle ID in any of the
    /// usual forms, or (in Application Support, Caches and Logs) exactly by its name of four letters or more.
    /// Never when it fits one of the `others` installed better.
    nonisolated static func isLeftover(_ name: String, in location: String, appName: String, bundleID: String?, others: [Installed] = []) -> Bool {
        let file = name.lowercased()
        let appName = appName.lowercased()
        if let id = bundleID?.lowercased(), !id.isEmpty {
            // com.foo.bar (the name itself: its last part isn't an extension), com.foo.bar.plist,
            // com.foo.bar.savedState, com.foo.bar.helper, TEAMID.com.foo.bar and TEAMID.com.foo.bar.plist.
            func fits(_ id: String) -> Bool {
                if file == id || file.hasPrefix(id + ".") { return true }
                // What comes before the ID can only be a team or "group": "com.other.app" isn't the app called "app".
                guard id.split(separator: ".").count >= 3, let dot = file.firstIndex(of: ".") else { return false }
                let first = file[..<dot], rest = file[file.index(after: dot)...]
                guard first == "group" || (first.count == 10 && first.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
                return rest == id || rest.hasPrefix(id + ".")
            }
            // com.google.Chrome.canary is Chrome Canary's, installed or not.
            let channels: Set<String> = ["beta", "canary", "dev", "nightly", "alpha", "insiders", "preview", "developer", "edge", "stable", "eap"]
            if fits(id), !channels.contains(where: { fits(id + "." + $0) }) {
                return !others.contains { let other = $0.bundleID.lowercased(); return other.count > id.count && other.hasPrefix(id + ".") && fits(other) }
            }
        }
        // Folders named exactly like the app ("Slack" in Application Support). Short or generic
        // names would catch other apps' data, so only exact names of four letters or more count, and never a
        // maker's name (Application Support/Google is Chrome's, Drive's and the rest's) or another app's.
        let makers: Set<String> = ["google", "microsoft", "adobe", "apple", "jetbrains", "mozilla", "autodesk", "affinity", "logitech", "amazon", "meta", "valve", "oracle", "homebrew"]
        guard appName.count >= 4, !makers.contains(appName), ["application support", "caches", "logs"].contains(location.lowercased()),
              !others.contains(where: { $0.name.lowercased() == appName }) else { return false }
        return file == appName || file == appName.replacingOccurrences(of: " ", with: "")
    }

    /// The apps in the Applications folders (and folders in them), without this one.
    nonisolated private static func installed(besides app: URL) -> [Installed] {
        let fm = FileManager.default
        let own = app.resolvingSymlinksInPath().path
        func children(_ folder: URL) -> [URL] { (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] }
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), URL(fileURLWithPath: "/System/Applications")]
        // In steps: as one expression, an older compiler gives up on it.
        var apps: [URL] = []
        for item in roots.flatMap(children) {
            if item.pathExtension == "app" {
                apps.append(item)
            } else if item.hasDirectoryPath {
                apps += children(item).filter { $0.pathExtension == "app" }
            }
        }
        var found: [Installed] = []
        for url in apps where url.resolvingSymlinksInPath().path != own {
            guard let info = CFBundleCopyInfoDictionaryInDirectory(url as CFURL) as? [String: Any],
                  let id = info["CFBundleIdentifier"] as? String else { continue }
            let shown = info["CFBundleDisplayName"] as? String
            let plain = info["CFBundleName"] as? String
            let name: String = shown ?? plain ?? url.deletingPathExtension().lastPathComponent
            found.append(Installed(url: url, name: name, bundleID: id))
        }
        return found
    }

    /// The app's files, or the other installed copy that still uses them.
    nonisolated static func leftovers(of app: URL, name: String, bundleID: String?) -> (items: [Cleaner.Item], otherCopy: URL?) {
        let others = installed(besides: app)
        if let bundleID, let copy = others.first(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) { return ([], copy.url) }
        let fm = FileManager.default
        let library = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        var found: [URL] = []
        for location in locations {
            let folder = library.appendingPathComponent(location)
            guard let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for child in children where isLeftover(child.lastPathComponent, in: location, appName: name, bundleID: bundleID, others: others) {
                found.append(child)
            }
        }
        return (found.map { Cleaner.Item(url: $0, size: Cleaner.allocatedSize($0)) }.sorted { $0.size > $1.size }, nil)
    }
}
