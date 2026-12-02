import Foundation
import NotchSync

/// Due dates in free text. Tasks' half lives in NotchSync (DueDates) so the iPhone app reads
/// "call mom 5pm" exactly as the notch does; events are the Mac's own.
enum DueDateParser {
    static func extract(from text: String) -> (title: String, due: Date?) { DueDates.extract(from: text) }

    static func detect(_ text: String) -> (date: Date, hasTime: Bool, range: Range<String.Index>)? { DueDates.detect(text) }

    /// "lunch with sam friday 1pm for 90 min" → title, start, length. Without a time it's all-day.
    static func event(from text: String) -> EventDraft? {
        var rest = text
        // A length: "for 30 min", "for 2h", "1 hour".
        var minutes = 60
        if let r = rest.range(of: #"\b(for\s+)?(\d+(\.\d+)?)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b"#,
                              options: [.regularExpression, .caseInsensitive]) {
            let phrase = String(rest[r]).lowercased().replacingOccurrences(of: "for", with: "")
            if let m = CommandParser.minutes(in: phrase), m > 0, m <= 24 * 60 { minutes = m; rest.removeSubrange(r) }
        }
        guard let found = detect(rest) else { return nil }
        var title = rest
        title.removeSubrange(found.range)
        let dangling: Set<String> = ["on", "at", "for", "this", "next", "from", "-", "–", ","]
        var words = title.split(separator: " ").map(String.init)
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, dangling.contains(first.lowercased()) { words.removeFirst() }
        title = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !title.isEmpty else { return nil }
        title = title.prefix(1).uppercased() + title.dropFirst()
        if found.hasTime {
            return EventDraft(title: title, start: found.date, end: found.date.addingTimeInterval(Double(minutes * 60)))
        }
        let day = Calendar.current.startOfDay(for: found.date)
        return EventDraft(title: title, start: day, end: Calendar.current.date(byAdding: .day, value: 1, to: day)!, allDay: true)
    }
}
