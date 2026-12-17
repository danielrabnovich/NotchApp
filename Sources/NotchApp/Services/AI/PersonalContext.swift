import EventKit
import Foundation
import NotchKit

/// What of the person's own a search might be about: calendar events (half a year back, a year
/// ahead), lines of Notes and open tasks, and files whose names share its words. Search checks these
/// alongside routing (PersonalMatch decides what fits), so "when is berlin wall fall" goes to the
/// calendar because that event exists, and "when did the Berlin Wall fall" shows it beside the answer.
@MainActor
enum PersonalContext {
    struct Item: Sendable {
        let kind: PersonalMatch.Kind
        let title: String
        /// When it is (events) or where (files), for the row beside an answer.
        let detail: String?
    }

    /// Debug (`routebench` with fixtures): these instead of the real calendar, notes and files.
    static var fixtures: [Item]?

    private static var events: (at: Date, items: [Item])?

    /// Everything that might fit, scored, best first. Files take a Spotlight lookup (tens of ms).
    static func hits(for query: String) async -> [(PersonalMatch.Hit, Item)] {
        var items = fixtures ?? []
        if fixtures == nil { items = calendarItems() + notesItems() + (await fileItems(query)) }
        return items.compactMap { item in
            let fit = PersonalMatch.fit(query: query, title: item.title, kind: item.kind)
            return fit.strength > .none ? (PersonalMatch.Hit(kind: item.kind, title: item.title, fit: fit), item) : nil
        }
    }

    private static func calendarItems() -> [Item] {
        let calendar = CalendarManager.shared
        guard calendar.hasAccess, AppSettings.shared.calendarEnabled else { return [] }
        if let events, Date().timeIntervalSince(events.at) < 300 { return events.items }
        let now = Date(), cal = Calendar.current
        let start = cal.date(byAdding: .month, value: -6, to: now)!, end = cal.date(byAdding: .month, value: 12, to: now)!
        let found = calendar.store.events(matching: calendar.store.predicateForEvents(withStart: start, end: end, calendars: nil))
        // One row per title: the next time it's on, else the last.
        var byTitle: [String: EKEvent] = [:]
        for event in found {
            guard let title = event.title, !title.isEmpty else { continue }
            if let kept = byTitle[title] {
                let keptAhead = kept.startDate >= now, ahead = event.startDate >= now
                if ahead && (!keptAhead || event.startDate < kept.startDate) || !ahead && !keptAhead && event.startDate > kept.startDate {
                    byTitle[title] = event
                }
            } else {
                byTitle[title] = event
            }
        }
        let items = byTitle.map { title, event in
            Item(kind: .calendar, title: title,
                 detail: cal.isDate(event.startDate, equalTo: now, toGranularity: .year)
                    ? event.startDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    : event.startDate.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        events = (now, items)
        return items
    }

    private static func notesItems() -> [Item] {
        NotesQuery.lines().map { Item(kind: .notes, title: $0, detail: nil) }
    }

    /// Files whose names have any of the query's words; PersonalMatch then wants most of the name.
    private static func fileItems(_ query: String) async -> [Item] {
        let words = PersonalMatch.words(query).filter { $0.count >= 3 }.prefix(4)
        guard !words.isEmpty else { return [] }
        let spotlight = words.map { "kMDItemDisplayName == \"*\($0)*\"cd" }.joined(separator: " || ")
        let urls = await Task.detached(priority: .userInitiated) { FileFinder.mdfind(spotlight, limit: 30) }.value
        return urls.map { url in
            Item(kind: .files, title: url.lastPathComponent,
                 detail: url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        }
    }
}
