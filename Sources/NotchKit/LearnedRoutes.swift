import Foundation

/// Where the person sent a search after Search picked somewhere else (the row under an answer,
/// "Search the web instead"), and whether a new search is the same one, so it goes there at once.
///
/// "The same" means the same content words (PersonalMatch.words: case, plurals, a typo and question
/// words aside) asked the same way: "When did the Berlin Wall fall?" and "when did teh berlin wall
/// fall" are one search, while "berlin wall fall" (naming the event) is another, as is "is my berlin
/// wall fall thing on" (asking about their own).
public struct LearnedRoute: Codable, Equatable, Sendable {
    public var query: String
    /// The route it should go to ("web", "calendar", "files"…).
    public var route: String
    /// Where Search had sent it.
    public var from: String?
    public var count: Int
    public var last: Date

    public init(query: String, route: String, from: String?, count: Int = 1, last: Date = Date()) {
        self.query = query; self.route = route; self.from = from; self.count = count; self.last = last
    }
}

public enum LearnedRoutes {
    /// How a search is asked, beside its words: these must match too.
    struct Shape: Equatable {
        let question: Bool, when: Bool, past: Bool, personal: Bool, local: Bool
        init(_ q: String) {
            question = PersonalMatch.asksQuestion(q); when = PersonalMatch.asksWhen(q); past = PersonalMatch.asksPast(q)
            personal = PersonalMatch.asksPersonal(q); local = PersonalMatch.asksLocalOrLive(q)
        }
    }

    /// Whether two searches are the same one.
    public static func same(_ a: String, _ b: String) -> Bool {
        guard Shape(a) == Shape(b) else { return false }
        let wa = Array(Set(PersonalMatch.words(a))), wb = Array(Set(PersonalMatch.words(b)))
        guard !wa.isEmpty, !wb.isEmpty else { return a.lowercased() == b.lowercased() }
        let shared = wa.filter { x in wb.contains { PersonalMatch.same(x, $0) } }.count
        let union = wa.count + wb.count - shared
        // Every word the same; with three or more, one may differ ("when did the berlin wall fall
        // in 1989" still is).
        return shared == union || (shared >= 3 && Double(shared) / Double(union) >= 0.75)
    }

    /// The route learned for `query`, if any: the most recent matching correction.
    public static func route(for query: String, in learned: [LearnedRoute]) -> String? {
        learned.filter { same($0.query, query) }.max { $0.last < $1.last }?.route
    }

    /// `learned` with a correction added: one entry per search, the latest choice winning.
    public static func adding(_ query: String, route: String, from: String?, to learned: [LearnedRoute], now: Date = Date(),
                              limit: Int = 500) -> [LearnedRoute] {
        var out = learned
        if let i = out.firstIndex(where: { same($0.query, query) }) {
            let count = out[i].route == route ? out[i].count + 1 : 1
            out[i] = LearnedRoute(query: query, route: route, from: from, count: count, last: now)
        } else {
            out.append(LearnedRoute(query: query, route: route, from: from, last: now))
        }
        // Oldest go first when there are too many.
        if out.count > limit { out = Array(out.sorted { $0.last > $1.last }.prefix(limit)) }
        return out
    }
}
