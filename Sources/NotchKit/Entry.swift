import Foundation

/// A word as a dictionary has it, read from the one line macOS gives: "serendipity ser·en·dip·i·ty |
/// ˌserənˈdipədē | noun the occurrence of … ORIGIN 1754 …".
public struct Entry: Equatable, Sendable, Codable {
    /// With its syllables, when they're given.
    public var word: String
    public var sound: String
    public var parts: [Part]

    public struct Part: Equatable, Sendable, Codable {
        /// "noun", "verb".
        public var kind: String, senses: [String]
    }

    private static let kinds = ["noun", "verb", "adjective", "adverb", "exclamation", "preposition", "conjunction", "pronoun", "determiner", "abbreviation", "plural noun", "combining form", "prefix", "suffix", "modal verb", "cardinal number"]

    /// Nil when the entry is another word's: asked for "colour", macOS answers with "unicolor".
    public init?(_ text: String, for asked: String) {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        func fold(_ s: some StringProtocol) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        let bars = flat.components(separatedBy: "|")
        guard bars.count >= 3 else { return nil }
        // "set 1": the first of several words spelt alike.
        let head = bars[0].split(separator: " ").filter { Int($0) == nil }
        guard let first = head.first else { return nil }
        // Its own entry, or one that lists it among its forms ("run … ran").
        let forms = flat.prefix(260).split { !$0.isLetter && !"-'’·".contains($0) }
        guard fold(bars[0]).hasPrefix(fold(asked)) || forms.contains(where: { fold($0) == fold(asked) }) else { return nil }
        word = head.last.map { $0.contains("·") ? String($0) : head.joined(separator: " ") } ?? String(first)
        sound = bars[1].trimmingCharacters(in: .whitespaces)
        var body = bars[2...].joined(separator: "|")
        for end in [" ORIGIN", " DERIVATIVES", " PHRASES", " PHRASAL VERBS", " USAGE"] { if let r = body.range(of: end) { body = String(body[..<r.lowerBound]) } }
        parts = Self.read(body)
        guard !parts.isEmpty else { return nil }
    }

    /// Each part of speech and its numbered senses, without the forms, the examples and the finer points.
    private static func read(_ body: String) -> [Part] {
        let names = kinds.sorted { $0.count > $1.count }.joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: #"(?:^|[.)”] |\) )\s*("# + names + #")(?= [\(\[a-z0-9])"#) else { return [] }
        let body = body.trimmingCharacters(in: .whitespaces), ns = body as NSString
        let found = re.matches(in: body, range: NSRange(location: 0, length: ns.length))
        return found.enumerated().compactMap { i, m in
            let from = NSMaxRange(m.range), to = i + 1 < found.count ? found[i + 1].range.location + 1 : ns.length
            var rest = ns.substring(with: NSRange(location: from, length: max(0, to - from)))
            // "(runs) (, running | ˈrəniNG |) (past; ran | ran |)": its forms.
            while let r = rest.range(of: #"^\s*[\(\[][^)\]]*[\)\]]"#, options: .regularExpression), rest[r].contains("|") || rest[r].contains("s)") || rest[r].contains(";") { rest.removeSubrange(r) }
            let numbered = rest.components(separatedBy: " •").first.map { _ in split(rest) } ?? []
            let senses = numbered.compactMap(sense).prefix(4)
            return senses.isEmpty ? nil : Part(kind: ns.substring(with: m.range(at: 1)), senses: Array(senses))
        }
    }

    /// At " 1 ", " 2 " and so on, in order: a 7 in the middle of a sense isn't one of them.
    private static func split(_ s: String) -> [String] {
        var out: [String] = [], rest = " " + s.trimmingCharacters(in: .whitespaces), n = 1
        guard rest.hasPrefix(" 1 ") else { return [rest] }
        rest = String(rest.dropFirst(3))
        while let r = rest.range(of: " \(n + 1) ") {
            out.append(String(rest[..<r.lowerBound]))
            rest = String(rest[r.upperBound...])
            n += 1
        }
        return out + [rest]
    }

    private static func sense(_ s: String) -> String? {
        var s = s
        if let r = s.range(of: " •") { s = String(s[..<r.lowerBound]) }
        // "lasting for a very short time: fashions are ephemeral.": the example isn't the meaning.
        if let r = s.range(of: ": ") { s = String(s[..<r.lowerBound]) }
        s = s.replacingOccurrences(of: #"^\s*[\(\[](?:no object|with [^\])]*|also [^\])]*|mass noun|count noun|often [^\])]*|usually [^\])]*)[\)\]]\s*"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " .;,|"))
        return s.count > 2 ? s : nil
    }
}

extension DrawnCards {
    /// "define serendipity", "serendipity meaning", "what does ephemeral mean".
    static func entry(_ raw: String, _ facts: LiveFacts) -> DrawnCard? {
        let asked = groups(#"^(?:define|definition of|meaning of|dict) (?:the word )?([\p{L}'’-]{2,30})$"#, raw) ?? groups(#"^([\p{L}'’-]{3,30}) (?:definition|meaning)$"#, raw)
            ?? groups(#"^what does (?:the word )?([\p{L}'’-]{2,30}) mean$"#, raw)
        guard let word = asked?[0] else { return nil }
        guard let text = facts.define(word), let entry = Entry(text, for: word), let part = entry.parts.first else {
            // On its way to being a word, or not one the dictionary has.
            return raw.hasPrefix("define ") && facts.define("word") != nil ? DrawnCard(word, "Not in this Mac’s dictionary, so far", .entry(nil), .red) : nil
        }
        return DrawnCard(entry.word, entry.sound, .entry(entry), .red, copy: "\(word) (\(part.kind)): \(part.senses[0])")
    }

    private static let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// "march 2027", "calendar june", "next month": its page.
    static func month(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        let cal = facts.calendar, now = cal.dateComponents([.year, .month, .day], from: facts.now)
        guard let thisYear = now.year, let thisMonth = now.month, let today = now.day else { return nil }
        var year = thisYear, month = thisMonth
        func number(_ s: String) -> Int? { s.count < 3 ? nil : monthNames.firstIndex { $0 == s || $0.prefix(3) == s || s == "sept" && $0 == "september" }.map { $0 + 1 } }
        if let m = groups(#"^(this|next|last) month(?: calendar)?$"#, q) ?? groups(#"^calendar (this|next|last) month$"#, q) { month += m[0] == "next" ? 1 : m[0] == "last" ? -1 : 0 }
        else if let m = groups(#"^(?:calendar |cal )([a-z]+)(?: (\d{4}))?$"#, q) ?? groups(#"^([a-z]+) (\d{4})(?: calendar)?$"#, q) ?? groups(#"^([a-z]+) calendar()$"#, q), let n = number(m[0]) {
            month = n
            if let y = Int(m[1]) { year = y }
        } else { return nil }
        guard (1583...9999).contains(year), let first = cal.date(from: DateComponents(year: year, month: month, day: 1)), let days = cal.range(of: .day, in: .month, for: first)?.count else { return nil }
        let page = cal.dateComponents([.year, .month], from: first), here = page.year == thisYear && page.month == thisMonth
        let style = Date.FormatStyle(locale: facts.locale, timeZone: facts.home)
        let title = first.formatted(style.month(.wide).year()), starts = first.formatted(style.weekday(.wide))
        let blanks = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        return DrawnCard(title, here ? "Today’s \(facts.now.formatted(style.weekday(.wide))) the \(ordinal(today))" : "\(days) days, from a \(starts)", .month(blanks: blanks, days: days, today: here ? today : nil, first: cal.firstWeekday - 1), .neutral)
    }

    private static func ordinal(_ n: Int) -> String {
        let end = (11...13).contains(n % 100) ? "th" : ["th", "st", "nd", "rd"][safe: n % 10] ?? "th"
        return "\(n)\(end)"
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
