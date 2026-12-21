import Foundation

/// Whether something typed into Search is about one of the person's own things (a calendar event,
/// a note, a file) or only shares a word with one. A calendar event "Berlin wall fall" should come
/// up for "when is berlin wall fall" and, beside the answer, for "when did the Berlin Wall fall",
/// but never for "berlin wall", "history of berlin" or "fall foliage near me".
///
/// Words are compared after folding (case, accents, plurals and "-ing", a typo in a long word), with
/// question and filler words left out, so "What day did the Berlin Wall fall?", "Day of Berlin Wall
/// fall" and "when did teh berlin wall fall" all read as {berlin, wall, fall}.
public enum PersonalMatch {
    public enum Kind: String, Sendable { case calendar, notes, files }

    public enum Strength: Int, Comparable, Sendable {
        case none, related, strong
        public static func < (a: Strength, b: Strength) -> Bool { a.rawValue < b.rawValue }
    }

    /// How a thing of the person's fits what was typed.
    public struct Fit: Equatable, Sendable {
        /// Words of the thing's name found in the query.
        public let matched: Int
        /// Share of the thing's name the query covers.
        public let titleCoverage: Double
        /// Share of the query's words the thing's name covers.
        public let queryCoverage: Double
        public let strength: Strength
    }

    // MARK: Words

    /// Question, filler and schedule-question words: they say how something is asked, not what about.
    static let stopwords: Set<String> = [
        "a", "an", "the", "of", "on", "in", "at", "for", "to", "from", "with", "and", "or", "by", "about", "into",
        "when", "whens", "what", "whats", "which", "who", "whos", "where", "wheres", "why", "how", "hows",
        "is", "isnt", "are", "was", "were", "be", "been", "do", "does", "did", "will", "would", "can", "could", "should",
        "it", "its", "this", "that", "these", "those", "there", "thing", "things", "stuff",
        "i", "im", "me", "my", "mine", "we", "our", "us", "you", "your",
        "day", "date", "time", "year", "happen", "happened", "exactly",
        "find", "show", "open", "get", "tell", "info", "information", "please", "s", "pdf", "jpg", "jpeg", "png",
        "doc", "docx", "xlsx", "pptx", "key", "txt", "mov", "mp4", "heic",
    ]

    /// Folded words of a name or query, in order, without stopwords. Numbers stay (callers decide).
    public static func words(_ text: String) -> [String] {
        var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        for (pattern, word) in synonyms {
            folded = folded.replacingOccurrences(of: pattern, with: word, options: .regularExpression)
        }
        return folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !stopwords.contains($0) }
            .map(stem)
            .filter { !$0.isEmpty && !stopwords.contains($0) }
    }

    /// Other ways of saying a word an event or note is likely to use: "come down" for "fall",
    /// "bday" for "birthday". Word matching can't see meaning, so the common ones are spelled out.
    static let synonyms: [(String, String)] = [
        (#"\b(came|come|coming|torn|tore|tear|tearing|taken|took|brought|knocked) down\b"#, "fall"),
        (#"\b(fell|collapsed?|collapse)\b"#, "fall"),
        (#"\bb-?days?\b"#, "birthday"),
        (#"\bappts?\b"#, "appointment"),
        (#"\bmtgs?\b"#, "meeting"),
        (#"\bxmas\b"#, "christmas"),
        (#"\bbday party\b"#, "birthday party"),
        (#"\bdoc\b"#, "doctor"),
        (#"\bdr\b"#, "doctor"),
        (#"\bconf\b"#, "conference"),
        (#"\bwkshp\b"#, "workshop"),
    ]

    /// Plurals and "-ing" off, so "packing" meets "pack" and "walls" meets "wall".
    static func stem(_ w: String) -> String {
        var w = w
        if w.count > 5, w.hasSuffix("ing") { w.removeLast(3) }
        else if w.count > 4, w.hasSuffix("ies") { w.removeLast(3); w += "y" }
        else if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") { w.removeLast() }
        return w
    }

    /// The same word, allowing one slip in a word of five letters or more ("berln", "teh" no: too short).
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1 else { return false }
        return distance(Array(a), Array(b)) <= 1
    }

    // MARK: Fit

    /// How `title` (an event, a note line, a file name) fits `query`.
    ///
    /// Strong: the query names the thing (most of its name, numbers aside) and is mostly about it.
    /// Related: as much of it as a date question needs ("when is the super bowl" and "Super Bowl
    /// party"). Anything less is no fit at all: one shared word ("berlin") never is.
    public static func fit(query: String, title: String, kind: Kind) -> Fit {
        let q = words(query)
        // Years and numbers in a name ("Resume 2026") needn't be typed.
        var t = words(title).filter { w in !w.allSatisfy(\.isNumber) || q.contains(w) }
        // A note is a line of text, not a name: only its first dozen words count, and how much of the
        // query it covers is what matters ("what's the door code" in "Door code is 4471").
        if kind == .notes { t = Array(t.prefix(12)) }
        let qSet = Array(Set(q)), tSet = Array(Set(t))
        guard !qSet.isEmpty, !tSet.isEmpty else { return Fit(matched: 0, titleCoverage: 0, queryCoverage: 0, strength: .none) }
        let matchedTitle = tSet.filter { tw in qSet.contains { same($0, tw) } }.count
        let matchedQuery = qSet.filter { qw in tSet.contains { same(qw, $0) } }.count
        let tc = Double(matchedTitle) / Double(tSet.count)
        let qc = Double(matchedQuery) / Double(qSet.count)

        let strength: Strength
        let enough = matchedQuery >= 2 || (qSet.count == 1 && tSet.count == 1) || (kind == .notes && qSet.count == 1 && matchedQuery == 1 && qSet[0].count >= 5)
        if kind == .notes {
            strength = enough && qc >= 0.99 ? .strong : .none
        } else if enough && tc >= 0.75 && qc >= 0.6 {
            strength = .strong
        } else if matchedQuery >= 2 && tc >= 0.6 && qc >= 0.6 && asksWhen(query) {
            strength = .related
        } else {
            strength = .none
        }
        return Fit(matched: matchedQuery, titleCoverage: tc, queryCoverage: qc, strength: strength)
    }

    // MARK: How it's asked

    private static func has(_ pattern: String, _ text: String) -> Bool {
        text.lowercased().replacingOccurrences(of: "’", with: "'").range(of: pattern, options: .regularExpression) != nil
    }

    /// Asks for a date or time: "when…", "what day…", "day of…", "date of…".
    public static func asksWhen(_ q: String) -> Bool {
        has(#"\b(when|whens|wen)\b|^(what|which) (day|date|time|year)\b|^(day|date|time|year) of\b|\b(what time|what year|which year|how long ago)\b"#, q)
    }

    /// Asks when something coming up is, in the present tense: "when is…", "what time is…", "is … on".
    /// "Day of …" and "date of …" read as history ("day of the moon landing"), so they're not this.
    public static func asksUpcoming(_ q: String) -> Bool {
        has(#"\b(when is|when's|whens|when are|what time is|what day is|what date is|next|upcoming|is when)\b|^is\b"#, q)
    }

    /// About the past or general history: "when did…", "was built", "how long ago".
    public static func asksPast(_ q: String) -> Bool {
        has(#"\b(did|was|were|happened|history|ago|founded|invented|built|created|released|born|died|fell|sank|began)\b"#, q)
    }

    /// Points at the person's own life: "my", "I", "we", "on my calendar", "today", "next meeting".
    public static func asksPersonal(_ q: String) -> Bool {
        has(#"\b(my|mine|i|i'm|im|we|we're|our|us)\b|\b(today|tonight|tomorrow|this (week|weekend|month)|next (week|month)|agenda|schedule|calendar|free|busy|meeting|appointment)\b"#, q)
    }

    /// About places, opening times or prices out in the world: "near me", "open now", "opening hours".
    public static func asksLocalOrLive(_ q: String) -> Bool {
        has(#"\b(near me|nearby|near here|open now|opening hours|hours|tickets|price|prices|cost|reviews?|directions)\b"#, q)
    }

    /// Asks a question at all (rather than naming something): "when…", "what…", "how…", a "?".
    public static func asksQuestion(_ q: String) -> Bool {
        has(#"\?|^(when|whens|what|whats|what's|which|who|whos|where|why|how|is|are|do|does|did|can|should)\b"#, q)
    }

    /// Asks what something is in general: "what is a door code", "what does idempotent mean".
    public static func asksDefinition(_ q: String) -> Bool {
        has(#"^(what is|what's|whats) (a|an)\b|\bwhat does .+ mean\b|^define\b|\bmeaning of\b"#, q)
    }

    // MARK: Decision

    /// One of the person's things that fits.
    public struct Hit: Equatable, Sendable {
        public let kind: Kind
        public let title: String
        public let fit: Fit
        public init(kind: Kind, title: String, fit: Fit) { self.kind = kind; self.title = title; self.fit = fit }
    }

    public struct Decision: Equatable, Sendable {
        /// The thing to answer from instead of the router's choice, if the person clearly means it.
        public var primary: Kind?
        /// Shown beside the answer: the person's thing the query might mean.
        public var also: Hit?
        /// The classifier's guess shouldn't be trusted (a schedule or notes guess with nothing of the
        /// person's behind it and nothing personal in the wording): the model should route.
        public var distrustGuess: Bool
    }

    /// `guessed`: the on-device classifier's route ("calendar", "notes", "files", "web"…).
    public static func decide(query: String, hits: [Hit], guessed: String?) -> Decision {
        let personal = asksPersonal(query), past = asksPast(query), definition = asksDefinition(query)
        let best = hits.filter { $0.fit.strength > .none }
            .max { ($0.fit.strength, $0.fit.titleCoverage + $0.fit.queryCoverage) < ($1.fit.strength, $1.fit.titleCoverage + $1.fit.queryCoverage) }
        var decision = Decision(primary: nil, also: nil, distrustGuess: false)

        // "python workshop near me", "eiffel tower opening hours": out in the world, whatever's saved.
        let local = asksLocalOrLive(query)
        if local, !personal {
            // Nothing of the person's takes over or sits beside it.
        } else if let best, best.fit.strength == .strong, !definition {
            // Its own thing, asked about as one: "when is berlin wall fall", "my packing list",
            // "what's the door code" (the classifier already reads it as notes).
            // Typing just its name ("berlin wall fall", "packing list") means it too.
            let named = !asksQuestion(query) && !asksWhen(query) && best.fit.queryCoverage >= 0.99 && (best.fit.titleCoverage >= 0.99 || best.kind == .notes)
            let meant = personal || named || guessed == best.kind.rawValue || (best.kind == .calendar && asksUpcoming(query))
            // "What's on today" is the schedule, though a file is called "Today".
            let schedule = guessed == "calendar" && best.kind != .calendar
                && query.lowercased().range(of: #"\b(today|tonight|tomorrow|this (week|weekend|morning|afternoon|evening)|next week|on (monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b"#,
                                            options: .regularExpression) != nil
            if meant && !schedule && !(past && !personal) {
                decision.primary = best.kind
            } else {
                decision.also = best
            }
        } else if let best, best.fit.strength == .related, !definition {
            decision.also = best
        }

        // "when is thanksgiving", "when did teh berlin wall fall": a schedule or notes guess with no
        // event or note behind it and nothing personal in the wording is the word "when" talking.
        if decision.primary == nil, let guessed, guessed == "calendar" || guessed == "notes", !personal {
            decision.distrustGuess = true
        }
        return decision
    }

    // MARK: Helpers

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var prev = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(b.count, 1) where !b.isEmpty {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
