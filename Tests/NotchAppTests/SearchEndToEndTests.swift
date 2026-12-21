import Foundation
import Testing
@testable import NotchApp

/// Messages through the whole pipeline, to a finished job: with a real model and the real web when
/// UNSLOTH_LIVE names a GGUF, and always with a model that isn't there. Commands are only logged.
@MainActor
@Suite(.serialized) struct SearchEndToEndTests {
    /// E2E_ASK="one|two": only these.
    nonisolated static let own = ProcessInfo.processInfo.environment["E2E_ASK"]?.split(separator: "|").map(String.init)
    static let messages = own ?? [
        "hey, how's it going", "ugh today was rough", "thanks you're the best", "write a limerick about a cat who codes",
        "draft a text to my roommate about the dishes", "why do cats purr", "who won the super bowl this year",
        "fix the grammar: their going to there house", "asdkjh qwe", "🦄", "timer for soft boiled eggs", "launch window for mars",
        "order me a large pizza", "comment dit-on merci en japonais", "какая столица австралии", "ما هو أطول نهر في العالم",
        "turn on subtitles netflix", "what", "best noise cancelling headphones right now", "7 * (3 + 4) - 2^3",
        "what's the plot of dune in two sentences", "name three uses for baking soda", "tell me something weird",
        "mute swan", "stop snoring", "lock picking basics", "book me a table for two tonight",
        String(repeating: "The committee met on Tuesday and discussed the budget at length. ", count: 90),
    ]

    private func finish(_ q: String, limit: Double) async -> (job: AssistantStore.Job?, seconds: Double) {
        let started = Date()
        var last: AssistantStore.Job?
        let task = AssistantStore.shared.runForChat(q, conversation: nil, allowScreen: false) { last = $0 }
        let watchdog = Task { try? await Task.sleep(for: .seconds(limit)); if !Task.isCancelled { task.cancel() } }
        await task.value
        watchdog.cancel()
        return (last, Date().timeIntervalSince(started))
    }

    private func quietly(_ body: () async throws -> Void) async rethrows {
        UserDefaults.standard.set(true, forKey: "debugDryRun")
        PersonalContext.fixtures = []
        defer { UserDefaults.standard.removeObject(forKey: "debugDryRun"); PersonalContext.fixtures = nil }
        try await body()
    }

    private func ask(_ messages: [String], label: String, limit: Double) async -> Int {
        var bad = 0
        await withTaskGroup(of: (String, AssistantStore.Job?, Double).self) { group in
            var waiting = messages[...]
            func next() { if let q = waiting.popFirst() { group.addTask { @MainActor in let r = await self.finish(q, limit: limit); return (q, r.job, r.seconds) } } }
            for _ in 0..<4 { next() }
            for await (q, job, seconds) in group {
                next()
                let stuck = job == nil || job!.isRunning || (job!.state == .done && job!.isBlank)
                if stuck { bad += 1 }
                let said = job.map { j -> String in
                    if case .failed(let m) = j.state { return "FAILED \(m)" }
                    if let plan = j.plan { return "plan: \(plan.commands.map(\.title))" }
                    return j.ranTitle.map { "ran \($0)" } ?? (j.answer ?? "").replacingOccurrences(of: "\n", with: " / ")
                } ?? "nothing"
                print("E2E \(label) \(stuck ? "STUCK " : "")\(String(format: "%.1f", seconds))s [\(job?.route?.rawValue ?? "-")\(job?.fromKnowledge == true ? ", model" : "")] \(q.prefix(50)) → \(said.prefix(230)) {\(job?.sources.count ?? 0) sources}\(job?.note.map { " (\($0))" } ?? "")")
            }
        }
        return bad
    }

    @Test(.enabled(if: SearchStressTests.model != nil), arguments: [0, 1]) func everyMessageGetsSomewhere(half: Int) async throws {
        let part = ProcessInfo.processInfo.environment["E2E_PART"].flatMap(Int.init)
        guard part == nil || part == half else { return }
        let mine = Self.messages.enumerated().filter { $0.offset % 2 == half }.map(\.element)
        try await SearchStressTests.withModel(SearchStressTests.model!) {
            await quietly { #expect(await ask(mine, label: "live", limit: 90) == 0) }
        }
    }

    /// The model's server refuses every request: each message still ends, with links or a reason.
    @Test func withNoModelAnsweringNothingSpins() async throws {
        let settings = AppSettings.shared
        let before = settings.cloudBaseURLs
        settings.cloudBaseURLs[AIProvider.custom.rawValue] = "http://127.0.0.1:9/v1"
        defer { settings.cloudBaseURLs = before }
        await AITool.$pinned.withValue(ToolModel(provider: .custom, model: "nobody")) {
            await quietly {
                #expect(await ask(["hey, how's it going", "why do cats purr", "write a limerick", "fix the grammar: their going",
                                   "order me a large pizza", "какая столица австралии"], label: "no model", limit: 40) == 0)
            }
        }
    }
}
