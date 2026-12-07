import Foundation

/// Due dates in free text, the same on the Mac and on iPhone: "Send deck by Friday 3pm" →
/// ("Send deck", Fri 15:00).
public enum DueDates {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    public static func extract(from text: String) -> (title: String, due: Date?) {
        guard let detector,
              let match = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              var date = match.date,
              let range = Range(match.range, in: text) else { return (text, nil) }

        // "due Friday" / "by tomorrow" come back as a span from now until then: the deadline is
        // its end, not its start (which is earlier today, so it was dropped as past).
        let deadlineWords = ["due", "by", "until", "till", "before"]
        if match.duration > 0, let first = text[range].split(separator: " ").first,
           deadlineWords.contains(first.lowercased()) {
            date = date.addingTimeInterval(match.duration)
        }

        // "by Friday" has no time: treat it as end of the working day instead of noon.
        if !mentionsTime(String(text[range])) {
            date = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: date) ?? date
        }
        // Ignore dates in the past (e.g. "the Oct 2 report").
        guard date > Date().addingTimeInterval(-60) else { return (text, nil) }

        var title = text
        title.removeSubrange(range)
        // Drop the connecting word left dangling before the date ("send deck by" → "send deck").
        let dangling = ["by", "on", "due", "before", "at", "until", "for", "this", "next", "-", "–", ","]
        var words = title.split(separator: " ").map(String.init)
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        title = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if title.isEmpty { title = text }
        return (title.prefix(1).uppercased() + title.dropFirst(), date)
    }

    public static func mentionsTime(_ phrase: String) -> Bool {
        let p = phrase.lowercased()
        return p.contains(where: \.isNumber) && (p.contains(":") || p.contains("am") || p.contains("pm"))
            || ["noon", "morning", "afternoon", "evening", "tonight", "midnight"].contains { p.contains($0) }
    }

    /// The first date in some text, and whether it included a time of day.
    public static func detect(_ text: String) -> (date: Date, hasTime: Bool, range: Range<String.Index>)? {
        guard let detector,
              let match = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).first,
              let date = match.date, let range = Range(match.range, in: text) else { return nil }
        return (date, mentionsTime(String(text[range])), range)
    }
}
