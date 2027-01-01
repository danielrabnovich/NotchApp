import Foundation
import Testing
@testable import NotchApp

/// Any message at all, typed into the bar: what ↩ would do with it (scripts/routing/stress*.tsv). The
/// top row must be the right kind, and there must always be a "Search for…" row to fall back on.
/// With UNSLOTH_LIVE set to a GGUF's path, the requests the model routes are routed too (port 8092).
@MainActor
@Suite(.serialized) struct SearchStressTests {
    nonisolated static let model = ProcessInfo.processInfo.environment["UNSLOTH_LIVE"]
    /// One set only: STRESS_SET=stress-3.tsv.
    nonisolated static let only = ProcessInfo.processInfo.environment["STRESS_SET"]
    nonisolated static let sets: [String] = ["stress.tsv", "stress-2.tsv", "stress-3.tsv", "stress-4.tsv"].filter { only == nil || $0 == only }

    struct Case { let q: String; let top: String; let routes: Set<String> }

    static func cases(_ name: String) throws -> [Case] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/routing/" + name)
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap {
            let c = $0.split(separator: "\t").map(String.init)
            return c.count == 3 ? Case(q: c[0], top: c[1], routes: Set(c[2].split(separator: "|").map(String.init))) : nil
        }
    }

    static func top(_ q: String) -> (kind: String, title: String, hasSearch: Bool) {
        let s = SearchSuggestions.shared
        s.update(q)
        defer { s.clear() }
        let hasSearch = s.items.isEmpty || s.items.contains { if case .search = $0 { true } else { false } }
        switch s.items.first {
        case .command(let c)?: return ("cmd", c.title, hasSearch)
        case .search?, nil: return ("search", "", hasSearch)
        case .plan?: return ("plan", "", hasSearch)
        case .doInApp?: return ("app", "", hasSearch)
        case .answer(let a)?: return ("answer", a.title, hasSearch)
        case .app(let a)?: return ("launch", a.name, hasSearch)
        case .file?: return ("file", "", hasSearch)
        case .send(_, let place)?: return ("send", place.title, hasSearch)
        case .followUp?: return ("followUp", "", hasSearch)
        }
    }

    @Test(arguments: sets) func topRow(name: String) async throws {
        AppIndex.shared.refreshIfNeeded()
        try await Task.sleep(for: .seconds(2))
        var misses: [String] = [], stuck: [String] = []
        let all = try Self.cases(name)
        for c in all {
            let got = Self.top(c.q)
            if !got.hasSearch, c.top != "cmd", c.q != "?" { stuck.append("\(c.q) → only “\(got.title)”") }
            let kind = ["plan", "app", "send"].contains(got.kind) ? "search" : got.kind
            if c.top != "any", kind != c.top { misses.append("\(c.q) → \(got.kind) “\(got.title)”, wanted \(c.top)") }
            await Task.yield() // the tests beside this one need the main thread too
        }
        print("STRESS \(name) top row \(all.count - misses.count)/\(all.count), no way to search \(stuck.count)")
        misses.forEach { print("STRESS top: \($0)") }
        stuck.forEach { print("STRESS stuck: \($0)") }
        // Room for one or two arguable ones, none for a kind of request going wrong.
        #expect(Double(misses.count) <= Double(all.count) * 0.02 + 1, "\(misses)")
        #expect(stuck.count <= 1, "\(stuck)")
    }

    @Test(arguments: sets) func whereItGoes(name: String) async throws {
        AppIndex.shared.refreshIfNeeded()
        try await Task.sleep(for: .seconds(2))
        // Nobody's real calendar, notes or files decide a score (and Spotlight isn't asked per message).
        PersonalContext.fixtures = []
        defer { PersonalContext.fixtures = nil }
        let all = try Self.cases(name).filter { !$0.routes.contains("*") }
        var misses: [String] = [], skipped = 0
        func score(useAI: Bool) async {
            // A few at a time: most of the wait is the model's server.
            await withTaskGroup(of: (Case, (name: String, detail: String), Double).self) { group in
                var waiting = all[...]
                func next() {
                    guard let c = waiting.popFirst() else { return }
                    group.addTask { @MainActor in
                        let started = Date()
                        let got = await SearchLayers.layer(for: c.q, useAI: useAI)
                        return (c, got, Date().timeIntervalSince(started))
                    }
                }
                for _ in 0..<4 { next() }
                for await (c, got, secs) in group {
                    next()
                    // Without a model here, the ones it would route aren't scored.
                    if !useAI, got.detail.hasPrefix("by keywords") { skipped += 1; continue }
                    if useAI { print("STRESS route: \(c.q) → \(got.name) \(got.detail) \(String(format: "%.1f", secs))s") }
                    if !c.routes.contains(got.name), !c.routes.contains(got.name.lowercased()) {
                        misses.append("\(c.q) → \(got.name) (\(got.detail)), wanted \(c.routes.sorted().joined(separator: "|"))")
                    }
                }
            }
        }
        if let gguf = Self.model { try await Self.withModel(gguf) { await score(useAI: true) } } else { await score(useAI: false) }
        let scored = all.count - skipped
        print("STRESS \(name) routes \(scored - misses.count)/\(scored) (\(skipped) left to the model)")
        misses.forEach { print("STRESS route miss: \($0)") }
        #expect(Double(misses.count) <= Double(max(scored, 1)) * (Self.model == nil ? 0.25 : 0.1) + 1, "\(misses)")
    }

    /// Runs `body` with Search on the given model, on its own server beside the installed copy's.
    static func withModel(_ gguf: String, _ body: () async throws -> Void) async throws {
        let d = UserDefaults.standard
        d.set(gguf, forKey: UnslothServer.modelKey)
        d.set(8092, forKey: "unslothPort")
        let settings = AppSettings.shared
        let before = settings.cloudBaseURLs
        settings.cloudBaseURLs[AIProvider.custom.rawValue] = UnslothServer.baseURL
        defer {
            settings.cloudBaseURLs = before
            d.removeObject(forKey: "unslothPort")
            d.removeObject(forKey: UnslothServer.modelKey)
            UnslothServer.shared.stop()
        }
        try await AITool.$pinned.withValue(ToolModel(provider: .custom, model: UnslothServer.shared.alias)) { try await body() }
    }
}
