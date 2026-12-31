import Foundation

/// Reading back what NotchApp saved without ever losing it. A file that can't be read (damaged, from a
/// newer version, one odd entry) used to load as empty, and the next save then replaced it. Here
/// each entry is read on its own, so one bad one doesn't take the rest with it, and the file as it was is
/// set aside before anything is written in its place.
enum SavedData {
    struct Loaded<T> {
        var items: [T]
        /// The file may be written over: it was read, wasn't there, or is safely set aside. When false,
        /// nothing may be saved (the data key isn't there yet, or the file couldn't be moved).
        var canSave: Bool
        /// Some or all of it couldn't be read.
        var lost = false
    }

    /// A list kept in a file; `sealed` for DataVault's. `name` is what to call it ("Tasks").
    static func list<T: Decodable>(_ type: T.Type, at url: URL, sealed: Bool, name: String) -> Loaded<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return Loaded(items: [], canSave: true) }
        var plain: Data?
        if sealed {
            do {
                plain = try DataVault.open(Data(contentsOf: url))
            } catch DataVault.Failure.noKey {
                // Fine, just locked for now.
                return Loaded(items: [], canSave: false)
            } catch {
                // Sealed with a key this Mac doesn't have. (A test's throwaway key opens nobody's files.)
                guard DataVault.usesKeychain || DataVault.isTemporary(url) else { return Loaded(items: [], canSave: false) }
            }
        } else {
            plain = try? Data(contentsOf: url)
        }
        let read = plain.flatMap { entries(type, in: $0) }
        if let read, read.lost == 0 { return Loaded(items: read.items, canSave: true) }
        let kept = setAside(url)
        if kept != nil, let read, !read.items.isEmpty {
            tell("\(read.lost) of your \(name.lowercased()) couldn't be read", kept: kept)
        } else {
            tell("\(name) couldn't be read", kept: kept)
        }
        return Loaded(items: read?.items ?? [], canSave: kept != nil, lost: true)
    }

    /// A list kept in the settings: what couldn't be read stays under "<key>.unreadable". Nil when there's none.
    static func list<T: Decodable>(_ type: T.Type, in defaults: UserDefaults, key: String, name: String) -> Loaded<T>? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let read = entries(type, in: data)
        if let read, read.lost == 0 { return Loaded(items: read.items, canSave: true) }
        defaults.set(data, forKey: key + ".unreadable")
        DebugHooks.log("SavedData: \(key) had \(read.map { "\($0.lost) entries" } ?? "nothing") that couldn't be read; kept under \(key).unreadable")
        return Loaded(items: read?.items ?? [], canSave: true, lost: true)
    }

    /// The entries that can be read, and how many couldn't. Nil when it isn't a list at all.
    static func entries<T: Decodable>(_ type: T.Type, in data: Data) -> (items: [T], lost: Int)? {
        guard let all = try? JSONDecoder().decode([Entry<T>].self, from: data) else { return nil }
        let items = all.compactMap(\.value)
        return (items, all.count - items.count)
    }

    private struct Entry<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Renames a file out of the way ("tasks.json.unreadable", then "… 2"): never over an earlier one.
    /// Nil when it couldn't be moved.
    static func setAside(_ url: URL) -> URL? {
        let first = url.appendingPathExtension("unreadable")
        var target = first, n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = first.deletingLastPathComponent().appendingPathComponent("\(first.lastPathComponent) \(n)")
            n += 1
        }
        do {
            try FileManager.default.moveItem(at: url, to: target)
            DebugHooks.log("SavedData: set aside \(url.lastPathComponent) as \(target.lastPathComponent)")
            return target
        } catch {
            DebugHooks.log("SavedData: couldn't set aside \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    /// Whether something was ever set aside from here (what belongs to it shouldn't be tidied away).
    static func hasSetAside(_ url: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        return names.contains { $0.hasPrefix(url.lastPathComponent + ".unreadable") }
    }

    /// Says so, once the app is up. Not from tests.
    static func tell(_ title: String, kept: URL?) {
        guard DataVault.usesKeychain else { return }
        let detail = kept.map { "Kept as \($0.lastPathComponent) in NotchApp's folder" } ?? "Changes won't be saved until it can be"
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            MainActor.assumeIsolated {
                ActivityCenter.shared.show(.notice(title: title, detail: detail, icon: "exclamationmark.triangle.fill", tone: .warning), for: 10)
            }
        }
    }
}
