import Foundation
import NotchKit

/// Switches the developer can flip without a release, for the parts of NotchApp that lean on
/// private or unofficial macOS behaviour (Liquid Glass's backdrop layer, the perl-hosted
/// now-playing bridge, banners read through Accessibility, search engines' result pages). When a
/// macOS update breaks one badly (a crash, a hang), it's turned off for the affected versions
/// until a fix ships, instead of everyone waiting for an update.
///
/// The list is `remote/switches.json` in the public repo, read once a day (and kept, so it applies
/// from launch even offline). It only ever turns features off; nothing about the Mac is sent.
///
///     { "off": [ { "feature": "glass", "macOS": ">=27.2", "app": "<=1.13.0", "note": "…" } ] }
///
/// `macOS` and `app` are optional ranges: one of `<=`, `>=`, `<`, `>`, `=` and a version.
@MainActor
final class RemoteSwitches: ObservableObject {
    static let shared = RemoteSwitches()

    enum Feature: String, CaseIterable {
        case glass, nowPlaying, notificationMirror, lockScreenPlayer
        case braveSearch, duckDuckGoSearch, bingSearch
    }

    struct Rule: Codable, Equatable, Sendable {
        let feature: String
        var macOS: String?
        var app: String?
        var note: String?
    }

    private struct List: Codable { var off: [Rule] }

    @Published private(set) var rules: [Rule] = []
    nonisolated private static let cacheKey = "remoteSwitches"
    private static let url = URL(string: "https://raw.githubusercontent.com/\(AppUpdater.repo)/main/remote/switches.json")!
    private var timer: Timer?

    private init() {
        rules = Self.cachedRules()
        publishOff()
    }

    /// The list read last time (kept, so it applies from launch even offline).
    nonisolated private static func cachedRules() -> [Rule] {
        guard let data = UserDefaults.standard.data(forKey: cacheKey), let list = try? JSONDecoder().decode(List.self, from: data) else { return [] }
        return list.off
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { RemoteSwitches.shared.refresh() }
        }
        timer?.tolerance = 600
    }

    func refresh() {
        Task {
            var request = URLRequest(url: Self.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("NotchApp/\(AppUpdater.currentVersion)", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // No file at all means nothing is switched off.
            if status == 404 { apply(List(off: []), data: nil); return }
            guard status == 200, let list = try? JSONDecoder().decode(List.self, from: data) else { return }
            apply(list, data: data)
        }
    }

    private func apply(_ list: List, data: Data?) {
        let before = Feature.allCases.filter(isOff)
        rules = list.off
        if let data { UserDefaults.standard.set(data, forKey: Self.cacheKey) } else { UserDefaults.standard.removeObject(forKey: Self.cacheKey) }
        let after = Feature.allCases.filter(isOff)
        publishOff()
        guard before != after else { return }
        DebugHooks.log("Remote switches off: \(after.map(\.rawValue))")
        // Features that are running stop (or start again) now, not at the next launch.
        if before.contains(.nowPlaying) != after.contains(.nowPlaying) {
            if after.contains(.nowPlaying) { MediaController.shared.stop() } else { MediaController.shared.start() }
        }
        if before.contains(.notificationMirror) != after.contains(.notificationMirror) { NotificationMirror.shared.apply() }
        if before.contains(.glass) != after.contains(.glass) { AppSettings.shared.objectWillChange.send() }
    }

    /// Whether a feature is switched off for this copy on this Mac.
    func isOff(_ feature: Feature) -> Bool { Self.isOff(feature, by: rules) }

    nonisolated private static func isOff(_ feature: Feature, by rules: [Rule]) -> Bool {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let mac = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return rules.contains { rule in
            rule.feature == feature.rawValue
                && matches(mac, rule.macOS) && matches(AppUpdater.currentVersion, rule.app)
        }
    }

    /// What's off right now, for readers anywhere (glass is asked on every layout; web search runs
    /// off the main thread). Written only on the main thread, when the list changes.
    /// Nil until first asked: then read from the kept list, so whatever starts first at launch
    /// already sees what's off.
    nonisolated(unsafe) private static var offNow: Set<Feature>?
    nonisolated private static let offLock = NSLock()

    nonisolated static func isOff(_ feature: Feature) -> Bool {
        offLock.withLock {
            if offNow == nil {
                let rules = cachedRules()
                offNow = Set(Feature.allCases.filter { isOff($0, by: rules) })
            }
            return offNow?.contains(feature) == true
        }
    }

    private func publishOff() {
        let off = Set(Feature.allCases.filter(isOff))
        Self.offLock.withLock { Self.offNow = off }
    }

    /// "1.13.0" against ">=1.12" and the like; no range matches every version.
    nonisolated static func matches(_ version: String, _ range: String?) -> Bool {
        guard let range = range?.trimmingCharacters(in: .whitespaces), !range.isEmpty else { return true }
        let ops = ["<=", ">=", "<", ">", "="]
        let op = ops.first { range.hasPrefix($0) } ?? "="
        let bound = range.dropFirst(range.hasPrefix(op) ? op.count : 0).trimmingCharacters(in: .whitespaces)
        guard let v = ReleaseVersion(version), let b = ReleaseVersion(bound) else { return false }
        switch op {
        case "<=": return !(b < v)
        case ">=": return !(v < b)
        case "<": return v < b
        case ">": return b < v
        default: return v == b
        }
    }
}
