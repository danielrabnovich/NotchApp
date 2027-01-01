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
        #expect(AssistantStore.shared.suggestionCard > 0)
        #expect(AssistantStore.shared.suggestionRows == min(2, s.items.count - 1))
        s.update("red pandas")
        #expect(s.card == nil && AssistantStore.shared.suggestionCard == 0)
        s.update("$184 dinner, 4 people")
        #expect(s.card?.isAnswer == true)
    }

    @Test func clearingTakesTheCardAway() {
        s.update("what time is it in tokyo")
        #expect(s.card?.isAnswer == true)
        s.clear()
        #expect(s.card == nil && s.items.isEmpty && AssistantStore.shared.suggestionCard == 0)
    }

    /// Sums and conversions keep their row, and commands stay commands.
    @Test func othersAreAsTheyWere() {
        defer { s.clear() }
        for q in ["2 + 3 * 4", "sqrt(2)", "-4 f in c"] {
            s.update(q)
            #expect(s.items.contains { if case .answer = $0 { true } else { false } }, "\(q)")
        }
        // Each of these has a card, and it leads: Return copies the answer.
        for (q, answer) in [("22*300", "6600"), ("22*30+15", "675"), ("(22+8)*15", "450"), ("240 + 15%", "276"), ("5 ft 11 in in cm", "180.34"), ("how many km in 5 miles", "8.05"),
                            ("=24/7", "3.4286"), ("2 days in hours", "48"), ("2 weeks in days", "14"), ("1 acre in sq ft", "43560")] {
            s.update(q)
            #expect(s.card?.leads == true && s.card?.copy == answer, "\(q): \(s.card?.copy ?? "no card")")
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
        guard case .command(let start)? = s.current, case .startTimer(10, 0) = start.action else { Issue.record("Return doesn't start it"); return }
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

    /// "24/7" searches, with its sum under that; the examples offered under the bar all show a card.
    @Test func hintsHoldUp() {
        defer { s.clear() }
        for (q, answer) in [("24/7", "3.4286"), ("9/11", "0.8182"), ("1920x1080", "2,073,600")] {
            s.update(q)
            #expect(s.card == nil)
            guard case .search? = s.items.first, case .answer(let a)? = s.items.dropFirst().first else { Issue.record("\(q): \(s.items)"); continue }
            #expect(a.title == answer && a.subtitle.hasSuffix("type =\(q) to get this first"))
        }
        for q in ["555-1234", "2026-12-31", "24/7 support", "12/31/2026", "iphone 16", "1/0"] {
            s.update(q)
            #expect(!s.items.contains { if case .answer = $0 { true } else { false } }, "\(q)")
        }
        for q in AIStatusLine.examples { s.update(q); #expect(s.card != nil, "\(q)") }
    }

    /// Ninety seconds are ninety seconds (they were two minutes), and the next timer is its own length.
    @Test func timersHaveSeconds() {
        let timer = TimerStore.shared, before = timer.timerMinutes, mode = timer.mode
        defer { timer.reset(); timer.timerMinutes = before; timer.mode = mode; s.clear() }
        for (q, seconds, title) in [("timer 90 seconds", 90, "1:30"), ("45 second timer", 45, "0:45"), ("10 minute timer", 600, "10:00"), ("set a 5 min timer", 300, "5:00"), ("timer 1h30m", 5400, "1:30:00")] {
            s.update(q)
            #expect(s.card?.title() == title, "\(q)")
            timer.start(seconds: seconds)
            #expect(timer.duration == Double(seconds), "\(q)")
        }
        timer.start(seconds: 90)
        #expect(timer.timerLength == "1 min 30 sec")
        // Changing the minutes by hand is whole minutes again, and so is starting over.
        timer.timerMinutes = 5
        #expect(timer.duration == 300)
        timer.start(seconds: 90)
        timer.reset()
        #expect(timer.duration == 120)
        for q in ["egg timer", "set a timer", "best 10 minute timer app"] { s.update(q); #expect(s.card == nil, "\(q)") }
    }

    /// Worked out from a fixed day: Friday 1 January 2027.
    @Test func datesAreCounted() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 15)))
        func days(_ q: String) -> Int? { QuickAnswers.dates(q, now: now)?.days }
        #expect(days("45 days from now") == 45)
        #expect(days("3 weeks ago") == -21)
        #expect(days("in 2 months") == 59)
        #expect(days("days since march 3") == 304)
        #expect(days("days between march 1 and april 15") == 45)
        #expect(days("days between november 1 and february 1") == 92)
        #expect(QuickAnswers.dates("what day was july 4 1976", now: now)?.title == DateFormatter().weekdaySymbols[0])
        #expect(days("what day is february 29") == 424)
        for q in ["what day is garbage day", "days between jobs", "in 5 minutes", "days since we met", "what day is february 30 2027", "what day is it"] { #expect(QuickAnswers.dates(q, now: now) == nil, "\(q)") }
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
                     "%", "coin", "dice", "moon", "hex", "what's on", "whats on", "what do i have", "available", "agenda", "square root", "how many", "what day",
                     // A word's meaning, from the Mac's dictionary.
                     "define ", "what does "]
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
