import Foundation
import NotchKit
import Testing
@testable import NotchApp

/// The card above Search's rows: an answered one is what Return takes, one still waiting isn't, and
/// an ordinary search never has one.
@MainActor @Suite(.serialized) struct LiveCardSearchTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
    private let s = SearchSuggestions.shared

    init() { LiveCards.shared.loadNow(from: Self.root.appendingPathComponent("Resources/Places.tsv")) }

    private var isSearch: Bool { if case .search? = s.items.first { true } else { false } }

    @Test func anAnswerLeads() {
        defer { s.clear() }
        s.update("how far is tokyo from")
        #expect(s.card != nil && s.card?.isAnswer == false)
        #expect(isSearch)
        s.update("how far is tokyo from paris")
        guard case .answer(let answer)? = s.current else { Issue.record("no answer first"); return }
        #expect(answer.copyValue == s.card?.title())
        #expect(s.items.contains(.search("how far is tokyo from paris")))
        #expect(s.items.filter { if case .answer = $0 { true } else { false } }.count == 1)
        // The card isn't a row, and the notch makes room for both.
        #expect(AssistantStore.shared.suggestionCard)
        #expect(AssistantStore.shared.suggestionRows == min(2, s.items.count - 1))
        s.update("red pandas")
        #expect(s.card == nil && !AssistantStore.shared.suggestionCard)
        s.update("$184 dinner, 4 people")
        #expect(s.card?.isAnswer == true)
    }

    @Test func clearingTakesTheCardAway() {
        s.update("what time is it in tokyo")
        #expect(s.card?.isAnswer == true)
        s.clear()
        #expect(s.card == nil && s.items.isEmpty && !AssistantStore.shared.suggestionCard)
    }

    /// Sums and conversions keep their row, and commands stay commands.
    @Test func othersAreAsTheyWere() {
        defer { s.clear() }
        for q in ["15% of 240", "5 miles in km", "12*7"] {
            s.update(q)
            #expect(s.card == nil, "\(q)")
            #expect(s.items.contains { if case .answer = $0 { true } else { false } }, "\(q)")
        }
        for q in ["timer 10 min", "task call mum", "lunch time", "how far along is the project", "$200 flight deals"] {
            s.update(q)
            #expect(s.card == nil, "\(q)")
        }
    }

    /// Every question the router is trained and checked on: a card only for the few that are about
    /// how far, what time or a bill, whole or half typed.
    @Test func ordinaryQuestionsHaveNone() throws {
        var questions: Set<String> = []
        for name in ["bench.jsonl", "train.jsonl"] {
            let text = try String(contentsOf: Self.root.appendingPathComponent("scripts/routing/" + name), encoding: .utf8)
            for line in text.split(separator: "\n") {
                guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                for value in row.values { if let q = value as? String, q.contains(" ") { questions.insert(q) } }
            }
        }
        #expect(questions.count > 500)
        let about = ["far", "distance", "time", "miles", "km", "bill", "tip", "split", "dinner", "lunch"]
        var shown: [String] = []
        for q in questions { if let card = LiveCards.shared.read(q) { shown.append("\(q) → \(card.title()) | \(card.detail())") } }
        print("LIVE \(shown.count) of \(questions.count) questions have a card")
        shown.sorted().forEach { print("LIVE", $0) }
        let odd = shown.filter { line in !about.contains { line.lowercased().contains($0) } }
        #expect(odd.isEmpty)
    }
}
