import Foundation
import Testing
@testable import NotchKit

/// Putting a long list together from what each stop of a scroll showed, and picking days out of it.
struct ListTranscriptTests {
    private let calendar = Calendar.current
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    private func items(_ r: Range<Int>) -> [TranscriptItem] { r.map { TranscriptItem(text: "m\($0)") } }

    @Test func spans() {
        let one = ListTranscript.Span("2026-12-14")
        guard case let .days(from, to)? = one else { Issue.record("no span"); return }
        #expect(from == day(2026, 12, 14, 0) && calendar.isDate(to, inSameDayAs: from))
        #expect(ListTranscript.Span("2026-12-14..2026-12-10") == ListTranscript.Span("2026-12-10..2026-12-14"))
        #expect(ListTranscript.Span("up") == .up && ListTranscript.Span("down") == .down)
        #expect(ListTranscript.Span("last tuesday") == nil && ListTranscript.Span("2026-13-40") == nil)
    }

    @Test func onlyAWholeDateIsADate() {
        let now = day(2026, 12, 25)
        #expect(ListTranscript.date("December 14, 2026", now: now).map { calendar.isDate($0.date, inSameDayAs: day(2026, 12, 14)) } == true)
        let full = ListTranscript.date("Monday, December 14, 2026 at 20:34", now: now)
        #expect(full?.date == day(2026, 12, 14, 20, 34) && full?.timed == true)
        #expect(ListTranscript.date("December 14, 2026", now: now)?.timed == false)
        #expect(ListTranscript.date("20:34", now: now) == nil)
        #expect(ListTranscript.date("see you December 14, 2026 at the office", now: now) == nil)
        #expect(ListTranscript.date("ok", now: now) == nil)
        #expect(ListTranscript.date("may 5 people come", now: now) == nil)
    }

    @Test func joinsAboveAndBelow() {
        // The list drops its far end as it loads.
        let up = ListTranscript.joinAbove(items(50..<100), items(20..<70))
        #expect(up.items == items(20..<100) && !up.gap)
        let down = ListTranscript.joinBelow(items(0..<50), items(30..<80))
        #expect(down.items == items(0..<80) && !down.gap)
        // Scrolling back over what's kept adds nothing.
        #expect(ListTranscript.joinBelow(items(0..<100), items(30..<80)).items == items(0..<100))
        // Nothing in common: said, not hidden.
        #expect(ListTranscript.joinAbove(items(50..<100), items(0..<20)).gap)
    }

    @Test func anEditedEndStillJoins() {
        var have = items(0..<50)
        have[49].text = "m49 (edited)"
        let r = ListTranscript.joinBelow(have, items(30..<80))
        #expect(r.items == items(0..<80) && !r.gap)
    }

    @Test func picksDaysAndKeepsUndatedOnes() {
        let list = [
            TranscriptItem(text: "", date: day(2026, 12, 13), isDay: true), TranscriptItem(text: "before"),
            TranscriptItem(text: "", date: day(2026, 12, 14), isDay: true), TranscriptItem(text: "a", date: day(2026, 12, 14, 9, 5), timed: true),
            TranscriptItem(text: "no date of its own"),
            TranscriptItem(text: "", date: day(2026, 12, 15), isDay: true), TranscriptItem(text: "after"),
        ]
        guard case let .days(from, to)? = ListTranscript.Span("2026-12-14") else { return }
        let picked = ListTranscript.pick(list, from: from, to: to)
        #expect(picked.map(\.text) == ["", "a", "no date of its own"])
        #expect(ListTranscript.text(picked) == "### Monday, December 14, 2026\n\n[09:05] a\n\nno date of its own")
        #expect(ListTranscript.newestLast(list) && !ListTranscript.newestLast(list.reversed()))
    }

    @Test func timesAndPieces() {
        #expect(ListTranscript.isTime("8:34 PM", hour: 20, minute: 34) && ListTranscript.isTime("20:34", hour: 20, minute: 34))
        #expect(!ListTranscript.isTime("at 20:34", hour: 20, minute: 34))
        let text = (0..<40).map { "entry \($0)" }.joined(separator: "\n\n")
        let pieces = ListTranscript.pieces(text, limit: 60)
        #expect(pieces.allSatisfy { $0.count <= 60 } && pieces.joined(separator: "\n\n") == text)
    }
}
