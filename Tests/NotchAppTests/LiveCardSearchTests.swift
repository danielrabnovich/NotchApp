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
        for q in ["2 + 3 * 4", "sqrt(2)", "-4 f in c"] {
            s.update(q)
            #expect(s.items.contains { if case .answer = $0 { true } else { false } }, "\(q)")
        }
        // What a card copies is what the row did.
        for q in ["15% of 240", "20% off 80", "7.5% of 1250", "5 miles in km", "3 kg to lbs", "72 f in c", "days until christmas", "12*7"] {
            s.update(q)
            guard case .answer(let shown)? = s.current, let plain = QuickAnswers.answer(q) else { Issue.record("no answer for \(q)"); continue }
            #expect(s.card?.isAnswer == true, "\(q)")
            #expect(shown.copyValue == plain.copyValue, "\(q)")
        }
        for q in ["task call mum", "volume 40", "dark mode on", "lunch time", "how far along is the project", "$200 flight deals"] {
            s.update(q)
            #expect(s.card == nil, "\(q)")
        }
    }

    /// A timer's card starts it, stays up, and can be paused and stopped from there.
    @Test func aTimerRunsDown() throws {
        let timer = TimerStore.shared
        defer { timer.reset(); s.clear() }
        s.update("timer 10 min")
        #expect(s.card?.title() == "10:00" && s.card?.leads == true && s.card?.isAnswer == false)
        guard case .command(let start)? = s.current, case .startTimer(10) = start.action else { Issue.record("Return doesn't start it"); return }
        timer.mode = .timer; timer.timerMinutes = 10; timer.start()
        s.holdTimer()
        #expect(s.holding && s.items.count == 2 && s.card?.leads == false)
        let left = try #require(s.card?.secondsLeft(at: Date()))
        #expect((598...600).contains(left))
        #expect(s.card?.secondsLeft(at: Date().addingTimeInterval(60)) ?? 0 <= 540)
        s.update("") // the bar empties when a command runs
        #expect(s.card != nil)
        timer.pause()
        s.holdTimer()
        #expect(s.card?.detail() == "Paused")
        timer.reset()
        s.holdTimer()
        #expect(s.card == nil && !s.holding && s.items.isEmpty)
    }

    /// The same coin while it's typed out; Return flips it again.
    @Test func aCoinIsFlippedAgain() {
        defer { s.clear() }
        s.update("flip a coin")
        let first = s.card
        s.refresh()
        #expect(s.card == first && first?.again == true)
        var sides = Set<String>()
        for _ in 0..<24 { s.throwAgain(); sides.insert(s.card?.title() ?? "") }
        #expect(sides == ["Heads", "Tails"])
    }

    /// Every question the router is trained and checked on: a card only for the few that are about
    /// how far, what time or a bill, whole or half typed.
    @Test func ordinaryQuestionsHaveNone() async throws {
        var questions: Set<String> = []
        for name in ["bench.jsonl", "train.jsonl"] {
            let text = try String(contentsOf: Self.root.appendingPathComponent("scripts/routing/" + name), encoding: .utf8)
            for line in text.split(separator: "\n") {
                guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                for value in row.values { if let q = value as? String, q.contains(" ") { questions.insert(q) } }
            }
        }
        #expect(questions.count > 500)
        // (Nothing of this Mac's or this person's is read for it, and no weather asked for.)
        let pretend: (inout LiveFacts) -> Void = { f in
            f.weather = { p, _ in .init(place: p?.name ?? "Here", temperature: "20°", detail: "", kind: .clear, night: false) }
            f.busy = { _ in [] }
            (f.battery, f.storage, f.memory) = ({ nil }, { (1, 2) }, { (1, 2) })
        }
        let about = ["far", "distance", "time", "miles", "km", "weather", "forecast", "free", "busy", "my day", "calendar", "schedule", "storage", "space", "days until", "sunset", "sunrise",
                     "%", "coin", "dice", "moon", "hex", "what's on", "whats on", "what do i have", "available", "agenda"]
        var shown: [String] = []
        let all = Array(questions)
        // A few at a time: the tests beside this one need the main thread too, some of them on time.
        for start in stride(from: 0, to: all.count, by: 40) {
            LiveCards.shared.pretend = pretend
            for q in all[start..<min(start + 40, all.count)] {
                if let card = LiveCards.shared.read(q) { shown.append("\(q) → \(card.leads ? "[leads] " : "")\(card.title()) | \(card.detail())") }
            }
            LiveCards.shared.pretend = nil
            await Task.yield()
        }
        print("LIVE \(shown.count) of \(questions.count) questions have a card")
        shown.sorted().forEach { print("LIVE", $0) }
        let odd = shown.filter { line in !about.contains { line.lowercased().contains($0) } }
        #expect(odd.isEmpty)
    }
}
