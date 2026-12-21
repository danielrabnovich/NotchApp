import Foundation
import Testing
@testable import NotchApp

/// Unsloth's server starts for a request and stops once unused. Live: it loads the real model, so it
/// runs only with UNSLOTH_LIVE set to a GGUF's path. It uses port 8092, beside the installed copy's.
@MainActor
@Suite struct UnslothIdleTests {
    nonisolated static let model = ProcessInfo.processInfo.environment["UNSLOTH_LIVE"]

    @Test(.enabled(if: model != nil))
    func startsWhenAskedAndStopsWhenIdle() async throws {
        let d = UserDefaults.standard
        d.set(Self.model, forKey: UnslothServer.modelKey)
        d.set(2.0, forKey: "unslothIdleSeconds")
        d.set(8092, forKey: "unslothPort")
        defer {
            d.removeObject(forKey: "unslothPort")
            d.removeObject(forKey: UnslothServer.modelKey)
            d.removeObject(forKey: "unslothIdleSeconds")
            UnslothServer.shared.stop()
        }
        let server = UnslothServer.shared
        #expect(await !UnslothServer.isHealthy(), "something else is on port 8092")
        #expect(server.state == .stopped)

        let config = CloudLLM.Config(provider: .custom, key: nil, model: server.alias, baseURL: URL(string: UnslothServer.baseURL)!)
        let started = Date()
        let reply = try await CloudLLM.chat(config, system: "Answer in one short sentence.",
                                            user: "What is the capital of Australia?", images: [], json: false, quick: true)
        print("UNSLOTH first reply in \(Date().timeIntervalSince(started)) s: \(reply)")
        #expect(reply.localizedCaseInsensitiveContains("canberra"))
        #expect(server.state == .running)

        // A reply longer than the idle time isn't cut off.
        let long = try await CloudLLM.chat(config, system: "", user: "Write about 200 words on why rivers bend.",
                                           images: [], json: false, quick: false)
        print("UNSLOTH long reply: \(long.split(separator: " ").count) words")
        #expect(long.split(separator: " ").count > 100)
        #expect(server.state == .running)

        try await Task.sleep(for: .seconds(2.5))
        #expect(server.state == .stopped)
        #expect(await !UnslothServer.isHealthy())

        // And back for the next one.
        let again = try await CloudLLM.chat(config, system: "Answer with one word.", user: "Is water wet? Yes or no.",
                                            images: [], json: false, quick: true)
        #expect(!again.isEmpty)
        #expect(server.state == .running)
    }
}
