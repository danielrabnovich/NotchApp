import Foundation

/// One entry of a long list (a chat message, a day's heading), as read while Guide scrolls through it.
public struct TranscriptItem: Equatable, Sendable {
    public var text: String
    /// When it's from, if it says.
    public var date: Date?
    /// The date came with a time of day.
    public var timed: Bool
    /// A heading between days ("December 14, 2026"), not an entry.
    public var isDay: Bool

    public init(text: String, date: Date? = nil, timed: Bool = false, isDay: Bool = false) {
        self.text = text
        self.date = date
        self.timed = timed
        self.isDay = isDay
    }
}

/// Puts together what a long list showed at each stop while scrolling, and picks out the days asked for.
public enum ListTranscript {
    /// How much of a list to read.
    public enum Span: Equatable, Sendable {
        /// From the start of one day to the end of another.
        case days(from: Date, to: Date)
        /// Everything above (or below) what's showing, as far as the limits go, and what's showing.
        case up, down

        /// "2026-12-14", "2026-12-10..2026-12-14", "up", "down".
        public init?(_ text: String, calendar: Calendar = .current) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch t {
            case "", "all", "up", "older": self = .up; return
            case "down", "newer": self = .down; return
            default: break
            }
            let days = t.matches(of: /(\d{4})-(\d{1,2})-(\d{1,2})/).compactMap { m -> Date? in
                guard let y = Int(m.output.1), let mo = Int(m.output.2), let d = Int(m.output.3), (1...12).contains(mo), (1...31).contains(d) else { return nil }
                return calendar.date(from: DateComponents(year: y, month: mo, day: d))
            }
            guard let first = days.first, let last = days.last, days.count <= 2 else { return nil }
            let from = min(first, last), to = max(first, last)
            guard let end = calendar.date(byAdding: .day, value: 1, to: to) else { return nil }
            self = .days(from: from, to: end.addingTimeInterval(-1))
        }
    }

    // MARK: Dates

    /// The date `text` is, when a date is all it is ("December 14, 2026", "12/14/26, 20:34",
    /// "Yesterday at 8:34 PM"). A time alone, or a date in the middle of a sentence, is nil.
    public static func date(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> (date: Date, timed: Bool)? {
        let t = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "—–-·•|[]()")))
        guard (5...60).contains(t.count) || t.lowercased() == "today", saysDay(t, calendar: calendar),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let whole = NSRange(t.startIndex..., in: t)
        guard let match = detector.firstMatch(in: t, range: whole), match.range.length >= whole.length - 1, var date = match.date else { return nil }
        // No year ("Dec 14") is read as the coming one: messages are from the past.
        if date > now.addingTimeInterval(2 * 86400), t.firstMatch(of: /\d{4}|\d[\/.]\d{1,2}[\/.]\d/) == nil,
           let earlier = calendar.date(byAdding: .year, value: -1, to: date) { date = earlier }
        return (date, t.contains(/\d{1,2}[:.]\d{2}(?!\d)/) && t.contains(/\d:\d{2}|\d{1,2}\.\d{2}\s*$/))
    }

    /// Whether `text` is just this time of day ("20:34", "8:34 PM").
    public static func isTime(_ text: String, hour: Int, minute: Int) -> Bool {
        guard let m = text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /(\d{1,2})[:.](\d{2})(?:\s*([AaPp])\.?[Mm]\.?)?/),
              var h = Int(m.output.1), let min = Int(m.output.2) else { return false }
        if let half = m.output.3?.lowercased() { h = h % 12 + (half == "p" ? 12 : 0) }
        return h == hour && min == minute
    }

    /// Names a day, not only a time.
    private static func saysDay(_ text: String, calendar: Calendar) -> Bool {
        let l = text.lowercased()
        if l.contains(/\d{1,4}[\/.\-]\d{1,2}[\/.\-]\d{1,4}/) { return true }
        let words = l.split { !$0.isLetter }.map(String.init)
        if words.contains("today") || words.contains("yesterday") { return true }
        guard l.contains(/\d/) else { return false }
        let months = Set((calendar.monthSymbols + calendar.shortMonthSymbols + calendar.standaloneMonthSymbols).map { $0.lowercased() }
            + ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
               "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"])
        return words.contains(where: months.contains)
    }

    // MARK: Putting stops together

    /// `have` with what `seen` shows above it. `gap` when the two don't touch (something in between was missed).
    public static func joinAbove(_ have: [TranscriptItem], _ seen: [TranscriptItem]) -> (items: [TranscriptItem], gap: Bool) {
        let r = joinBelow(have.reversed(), seen.reversed())
        return (r.items.reversed(), r.gap)
    }

    /// `have` with what `seen` shows below it.
    public static func joinBelow(_ have: [TranscriptItem], _ seen: [TranscriptItem]) -> (items: [TranscriptItem], gap: Bool) {
        guard !have.isEmpty else { return (seen, false) }
        guard !seen.isEmpty else { return (have, false) }
        // The end of what's kept, found again in what's showing: carry on after it. The very last entry may
        // have changed since (a reaction, an edit), so a few before it are tried too.
        for skip in 0..<min(8, have.count) {
            let end = have.count - skip
            let run = Array(have[max(0, end - 3)..<end])
            if let at = find(run, in: seen) { return (Array(have[..<end]) + seen[(at + run.count)...], false) }
        }
        // All of it is there already.
        let tail = Array(seen.suffix(3))
        if find(tail, in: have) != nil { return (have, false) }
        return (have + seen, true)
    }

    /// The last place `run` is in `list`.
    private static func find(_ run: [TranscriptItem], in list: [TranscriptItem]) -> Int? {
        guard !run.isEmpty, list.count >= run.count else { return nil }
        return stride(from: list.count - run.count, through: 0, by: -1).first { at in
            zip(run, list[at...]).allSatisfy { $0 == $1 }
        }
    }

    // MARK: Days

    /// Each entry's day: its own date, else the last one above it (a day's heading, the message before).
    public static func dates(_ items: [TranscriptItem]) -> [Date?] {
        var last: Date?
        var out = items.map { item -> Date? in
            if let d = item.date { last = d }
            return last
        }
        // Above the first date there is: that date, the closest known.
        if let first = out.firstIndex(where: { $0 != nil }) { for i in 0..<first { out[i] = out[first] } }
        return out
    }

    /// The entries from the days asked for, with their headings.
    public static func pick(_ items: [TranscriptItem], from: Date, to: Date) -> [TranscriptItem] {
        zip(items, dates(items)).filter { $1.map { (from...to).contains($0) } ?? false }.map(\.0)
    }

    /// Whether a newer entry is further down, as in a chat (a feed or an inbox is the other way round).
    public static func newestLast(_ items: [TranscriptItem]) -> Bool {
        let known = items.compactMap(\.date)
        guard let a = known.first, let b = known.last else { return true }
        return a <= b
    }

    /// The entries as text: day headings, then each entry after its time.
    public static func text(_ items: [TranscriptItem], calendar: Calendar = .current) -> String {
        let day = DateFormatter(), time = DateFormatter()
        day.calendar = calendar; day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_US"); day.dateFormat = "EEEE, MMMM d, yyyy"
        time.calendar = calendar; time.timeZone = calendar.timeZone
        time.locale = Locale(identifier: "en_US_POSIX"); time.dateFormat = "HH:mm"
        var lines: [String] = []
        var shown: Date?
        for item in items {
            if let d = item.date, shown.map({ !calendar.isDate($0, inSameDayAs: d) }) ?? true {
                lines.append("### \(day.string(from: d))")
                shown = d
            }
            if item.isDay { continue }
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            lines.append((item.timed ? item.date.map { "[\(time.string(from: $0))] " } ?? "" : "") + text)
        }
        return lines.joined(separator: "\n\n")
    }

    /// `text` in pieces of at most `limit` characters, cut between entries.
    public static func pieces(_ text: String, limit: Int) -> [String] {
        var out: [String] = [], current = ""
        for var part in text.components(separatedBy: "\n\n") {
            while part.count > limit { // One enormous entry.
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(part.prefix(limit)))
                part = String(part.dropFirst(limit))
            }
            if !current.isEmpty, current.count + part.count + 2 > limit { out.append(current); current = "" }
            current += (current.isEmpty ? "" : "\n\n") + part
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
