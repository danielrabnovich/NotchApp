import Foundation
import Testing
@testable import NotchApp

/// A long question holds many words that also turn up in a calendar ("due date", "every month"): the
/// word classifier may not be sure of one on those alone.
@MainActor @Suite struct LongQuestionTests {
    static func rows() throws -> [(q: String, mine: Bool)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try ["long-heldout.tsv", "long-heldout-2.tsv", "long-heldout-3.tsv", "long-heldout-4.tsv"].flatMap { name in
            try String(contentsOf: root.appendingPathComponent("scripts/routing/" + name), encoding: .utf8)
                .split(separator: "\n").filter { !$0.hasPrefix("#") }.map {
                    let c = $0.split(separator: "\t").map(String.init)
                    return (c[0], c[1] == "mine")
                }
        }
    }

    private static let theirs: Set<AssistantStore.Route> = [.calendar, .notes, .actions, .files]

    @Test func questionsAboutTheWorldAreNotTheirs() throws {
        var wrong: [String] = [], lost: [String] = []
        for (q, mine) in try Self.rows() {
            let sure = RouteClassifier.understanding(q)?.0.route
            // Without a model to ask, the plain-word reading has it.
            let plain = Router.understandWithoutAI(q).route
            if !mine, let sure, Self.theirs.contains(sure) { wrong.append("\(sure.rawValue): \(q)") }
            if !mine, sure == nil, Self.theirs.contains(plain) { print("LONG plain words say \(plain.rawValue): \(q)") }
            // Theirs may be left to the model, but never sent off as something else.
            if mine, let sure, sure != .calendar { lost.append("\(sure.rawValue): \(q)") }
        }
        print("LONG taken for theirs \(wrong.count): \(wrong.joined(separator: " | "))\nLONG sent elsewhere \(lost.count): \(lost)")
        // One at the limit's edge ("how soon after closing is the first mortgage payment due") still is.
        #expect(wrong.count <= 1, "\(wrong)")
        #expect(lost.isEmpty)
    }

    /// What the limit costs: real calendar questions that now wait for the model.
    @Test func calendarQuestionsAreStillKnownAtOnce() throws {
        struct Row: Decodable { let q: String; let label: String }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let rows = try String(contentsOf: root.appendingPathComponent("scripts/routing/train.jsonl"), encoding: .utf8).split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(Row.self, from: Data($0.utf8)) }.filter { $0.label == "calendar" }
        let missed = rows.filter { $0.q.split(separator: " ").count > RouteClassifier.longest }.map(\.q)
        print("LONG calendar questions left to the model: \(missed.count) of \(rows.count): \(missed.prefix(25))")
        #expect(Double(missed.count) < Double(rows.count) * 0.02)
    }
}

/// What a chat's model says when a question needs Search, and where that sends it.
@MainActor @Suite struct ChatSearchLineTests {
    typealias Line = ChatStore.SearchLine

    @Test func thePlaceItNamesIsWhereItGoes() {
        #expect(Line("SEARCH web: do card balances paid by the due date count") == Line(place: .web, request: "do card balances paid by the due date count"))
        #expect(Line("SEARCH calendar: dentist appointment\nmore") == Line(place: .calendar, request: "dentist appointment"))
        // As models write it anyway.
        #expect(Line("**SEARCH [Web]:** passport times")?.place == .web)
        #expect(Line("search(files): invoice")?.place == .files)
        // Without a place, or with something to do, Search sorts it as before.
        #expect(Line("SEARCH: passport times") == Line(place: nil, request: "passport times"))
        #expect(Line("SEARCH actions: timer 5 min") == Line(place: nil, request: "timer 5 min"))
        for answer in ["Search for it in the menu: File, then Open.", "Yes, it counts.", "Searching: a guide", "SEARCH moon: x"] { #expect(Line(answer) == nil) }
    }

    @Test func aSearchLineNeverFlashesUpAsAnAnswer() {
        let whole = "SEARCH calendar: dentist appointment"
        for n in 0...whole.count { #expect(Line.mayBe(String(whole.prefix(n)))) }
        #expect(!Line.mayBe("Search for it"))
        #expect(!Line.mayBe("Searching the form"))
        #expect(!Line.mayBe("Yes, it"))
    }
}

/// The conversation that went wrong, asked of the real model as it's set up on this Mac: CHAT_LIVE=codex or claudeCode.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["CHAT_LIVE"] != nil)) struct ChatFollowUpLiveTests {
    nonisolated private static let talk = """
    User: how is the family discount worked out at the gym

    Assistant: It takes 20% off each membership after the first.

    User: and does it cover classes

    Assistant: Only the group ones. Personal training is charged in full.
    """
    nonisolated private static let astray = talk + """


    User: do pending charges count toward the monthly spending limit on a card

    Assistant: No events matching “Card”
    """

    @Test(arguments: [
        ("does it still apply if one of us joins next month, before the due date?", talk, ["answer", "web"]),
        ("what are you on about", astray, ["answer", "web"]),
        ("when is my dentist appointment again?", talk, ["calendar"]),
        ("make that shorter", talk, ["answer"]),
    ])
    func goesToTheRightPlace(_ question: String, _ conversation: String, _ fine: [String]) async throws {
        let model = try #require(ToolModel(encoded: ProcessInfo.processInfo.environment["CHAT_LIVE"]!))
        let reply = try await AITool.$pinned.withValue(model) {
            try await AITool.$current.withValue(.search) { try await ChatStore.followUp(question, conversation: conversation) { _, _ in } }
        }
        let (went, said): (String, String) = switch reply {
        case .answer(let text): ("answer", text)
        case .search(let request, let place): (place?.rawValue ?? "unplaced", request)
        }
        print("CHATLIVE \(question) → \(went): \(said.prefix(200).replacingOccurrences(of: "\n", with: " / "))")
        #expect(fine.contains(went))
    }
}
