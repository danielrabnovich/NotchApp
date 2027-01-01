import Foundation
import Testing
@testable import NotchApp

/// A model server left running by a NotchApp that never got to stop it is found again; nothing else is.
@MainActor
@Suite(.serialized) struct UnslothLeftBehindTests {
    /// A process with nothing left running it, as after a crash.
    private func orphan() throws -> pid_t {
        let sh = Process(), out = Pipe()
        sh.executableURL = URL(fileURLWithPath: "/bin/sh")
        sh.arguments = ["-c", "/bin/sleep 30 >/dev/null 2>&1 & echo $!"]
        sh.standardOutput = out
        try sh.run()
        sh.waitUntilExit()
        return pid_t(String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))!
    }

    @Test func findsOnlyItsOwn() async throws {
        let key = "unslothStarted", d = UserDefaults.standard
        // When it starts, not after the wait: on a busy machine that can be seconds longer.
        let now = Date().timeIntervalSince1970
        let pid = try orphan()
        defer { kill(pid, SIGKILL); d.removeObject(forKey: key) }
        try await Task.sleep(for: .milliseconds(200))
        d.set(["pid": Int(pid), "path": "/bin/sleep", "at": now], forKey: key)
        #expect(UnslothServer.leftBehind() == pid)
        // Another program that has the number now, or one started at another time.
        d.set(["pid": Int(pid), "path": "/bin/cat", "at": now], forKey: key)
        #expect(UnslothServer.leftBehind() == nil)
        d.set(["pid": Int(pid), "path": "/bin/sleep", "at": now - 3600], forKey: key)
        #expect(UnslothServer.leftBehind() == nil)
        // One that something still runs (this test).
        d.set(["pid": Int(ProcessInfo.processInfo.processIdentifier), "path": "/bin/sleep", "at": now], forKey: key)
        #expect(UnslothServer.leftBehind() == nil)
        d.removeObject(forKey: key)
        #expect(UnslothServer.leftBehind() == nil)
    }

    @Test func resultsAboutOneWordAreNotRelevant() {
        func source(_ title: String, _ snippet: String = "") -> WebSource { WebSource(title: title, url: URL(string: "https://example.com")!, snippet: snippet) }
        let q = "best noise cancelling headphones right now"
        #expect(WebSearcher.relevance(of: [source("Best Buy | Official Online Store"), source("BEST Definition & Meaning")], to: q) < 0.2)
        #expect(WebSearcher.relevance(of: [source("The Best Noise-Cancelling Headphones for 2026"), source("Best noise canceling headphone picks")], to: q) > 0.7)
        #expect(WebSearcher.relevance(of: [source("Anything")], to: "what is this") == 1)
    }

    @Test func pressingThingsIsForGuide() {
        for q in ["click the blue button", "fill out this form for me", "please close the pop-up", "scroll down this page"] {
            #expect(RecallSearch.asksToOperate(q), "\(q)")
        }
        for q in ["close the deal", "click clack moo", "fill in the blanks worksheet", "check the weather", "what does this button do"] {
            #expect(!RecallSearch.asksToOperate(q), "\(q)")
        }
    }

    @Test func anEmptyHandedReplyIsSpotted() {
        for r in ["NOT IN SOURCES", "The provided sources do not list the best headphones.", "The sources don't say who won.", "Unfortunately, the search results do not mention it."] {
            #expect(WebSearcher.saysNothing(r), "\(r)")
        }
        for r in ["The Seahawks won Super Bowl LX [1].", "Sources of vitamin C include oranges [2].", "The source of the Nile does not have one agreed spot [1]."] {
            #expect(!WebSearcher.saysNothing(r), "\(r)")
        }
    }

    /// Stopping a request while the model loads lets go at once, and the app stays free meanwhile.
    @Test func stoppingWhileItLoadsDoesNotSpin() async throws {
        let server = UnslothServer.shared, d = UserDefaults.standard
        // A "server" that never gets ready.
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("slow-\(UUID().uuidString).sh")
        try "#!/bin/sh\nexec /bin/sleep 20\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let before = server.serverPath
        server.serverPath = script.path
        d.set(script.path, forKey: UnslothServer.modelKey)
        d.set(8093, forKey: "unslothPort")
        defer {
            server.stop()
            server.serverPath = before
            d.removeObject(forKey: UnslothServer.modelKey); d.removeObject(forKey: "unslothPort"); d.removeObject(forKey: "unslothStarted")
            try? FileManager.default.removeItem(at: script)
        }
        let request = Task { await server.begin() }
        try await Task.sleep(for: .milliseconds(400))
        guard case .starting = server.state else { Issue.record("not starting: \(server.state)"); return }
        request.cancel()
        let cancelled = Date()
        #expect(await request.value == false)
        // (Spinning would go on for as long as it waits for the server. A second alone can go to other tests.)
        #expect(Date().timeIntervalSince(cancelled) < 5)
        server.end()
    }
}
