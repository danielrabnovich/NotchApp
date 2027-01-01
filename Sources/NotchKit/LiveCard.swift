import Foundation

/// An answer that can be drawn while it's still being typed: how far, what time, what each of you
/// owes. Read by plain rules on every key, on this Mac. "how far is" is a globe, "how far is tokyo"
/// turns it to Japan, and "from paris" finishes it. Anything these words turn out not to be about
/// ("how far along is the project") has no card, and is an ordinary search.
public enum LiveCard: Equatable, Sendable {
    case globe(from: Place?, to: Place?, miles: Bool)
    /// `place`: nil for here. `waiting`: more words are on their way ("what time is it in").
    case clock(place: String?, zone: TimeZone, waiting: Bool = false)
    /// `tip` in percent.
    case bill(total: Double, symbol: String, people: Int, tip: Double)
    /// A countdown: `ends` while it runs, `left` (seconds) when it's paused or yet to start.
    case timer(total: Double, ends: Date?, left: Double, started: Bool)
    /// The others, which don't change while they're up.
    case drawn(DrawnCard)

    /// - Parameters:
    ///   - here: where this Mac is, for "how far is Tokyo", if that's known.
    ///   - zoneNamed: other names for a time zone ("pst", "uk"), tried before the cities.
    public static func read(_ text: String, places: Places?, here: Place? = nil, locale: Locale = .current,
                            zoneNamed: @escaping (String) -> TimeZone? = { _ in nil }) -> LiveCard? {
        var facts = LiveFacts()
        (facts.places, facts.here, facts.near, facts.locale, facts.zoneNamed) = (places, here, here, locale, zoneNamed)
        return read(text, facts)
    }

    public static func read(_ text: String, _ facts: LiveFacts) -> LiveCard? {
        let locale = facts.locale
        // Pasted code can be long, and its capitals and line breaks are part of it.
        if let card = DevCards.read(text, facts) { return .drawn(card) }
        guard text.count <= 120, !text.contains(where: \.isNewline) else { return nil }
        if let bill = bill(text, locale: locale) { return bill }
        if let places = facts.places {
            let words = Places.fold(text)
            if let card = clock(words, places: places, zoneNamed: facts.zoneNamed)
                ?? globe(words, places: places, here: facts.here, miles: locale.measurementSystem != .metric) { return card }
        }
        return DrawnCards.read(text, facts).map { .drawn($0) }
    }

    // MARK: - What it says

    /// The big line.
    public func title(at now: Date = Date(), locale: Locale = .current) -> String {
        switch self {
        case let .globe(from?, to?, miles): Self.length(from.distance(to: to), miles: miles, locale: locale)
        case let .globe(from, to, _): (to ?? from)?.name ?? "How far?"
        case let .clock(_, zone, _): now.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone))
        case let .bill(total, symbol, people, tip): Self.money((total * (1 + tip / 100)) / Double(people), symbol, locale: locale)
        case .timer: Self.countdown(secondsLeft(at: now))
        case .drawn(let card): card.title
        }
    }

    /// An 8%, an 11%, an 18%, an 85%.
    private static func article(_ n: Double) -> String { [8, 11, 18].contains(Int(n)) || (80..<90).contains(Int(n)) ? "an" : "a" }

    /// Whole seconds left on a timer.
    public func secondsLeft(at now: Date) -> Int {
        guard case let .timer(_, ends, left, _) = self else { return 0 }
        return max(0, Int((ends.map { $0.timeIntervalSince(now) } ?? left).rounded(.up)))
    }

    private static func countdown(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// What its dots are worth, when that isn't one each.
    public var key: Counting.Key? { if case .drawn(let card) = self { card.key } else { nil } }

    /// Return does it over (a coin flip) rather than copying it.
    public var again: Bool { if case .drawn(let card) = self { card.again } else { false } }

    /// What Return copies.
    public var copy: String? { if case .drawn(let card) = self { card.copy } else { isAnswer ? title() : nil } }

    /// The small line under it.
    public func detail(at now: Date = Date(), locale: Locale = .current, home: TimeZone = .current, keyed: Bool = true) -> String {
        switch self {
        case let .globe(from?, to?, miles):
            return "\(from.name) to \(to.name) · \(Self.length(from.distance(to: to), miles: !miles, locale: locale)) in a straight line"
        case let .globe(from, to, _):
            guard let place = to ?? from else { return "From one city to another" }
            return place.country == place.name ? "From where?" : "\(place.country) · from where?"
        case let .clock(place, zone, _):
            guard let place else { return "Where you are" }
            var there = Calendar(identifier: .gregorian), here = there
            there.timeZone = zone
            here.timeZone = home
            let days = Self.dayNumber(now, there) - Self.dayNumber(now, here)
            let ahead = (zone.secondsFromGMT(for: now) - home.secondsFromGMT(for: now)) / 60
            let h = abs(ahead) / 60, m = abs(ahead) % 60
            let amount = m == 0 ? "\(h) hour\(h == 1 ? "" : "s")" : h == 0 ? "\(m) minutes" : "\(h)h \(m)m"
            return [place, days == 1 ? "tomorrow" : days == -1 ? "yesterday" : nil,
                    ahead == 0 ? "same time as you" : "\(amount) \(ahead > 0 ? "ahead" : "behind")"].compactMap { $0 }.joined(separator: " · ")
        case let .bill(total, symbol, people, tip):
            let all = Self.money(total * (1 + tip / 100), symbol, locale: locale), percent = "\(tip.formatted(.number.locale(locale)))%"
            if people > 1 { return tip > 0 ? "Each, with \(Self.article(tip)) \(percent) tip · \(all) for \(people)" : "Each · \(all) for \(people)" }
            return tip > 0 ? "With \(Self.article(tip)) \(percent) tip of \(Self.money(total * tip / 100, symbol, locale: locale))" : "Add “4 people” or “20% tip”"
        case let .timer(_, ends, left, started):
            let done = (ends ?? now.addingTimeInterval(left)).formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: home))
            return secondsLeft(at: now) == 0 ? "Time’s up" : started && ends == nil ? "Paused" : started ? "Until \(done)" : "Would end at \(done)"
        case .drawn(let card): return card.detail + (card.key.map { keyed ? " · " + $0.words : "" } ?? "")
        }
    }

    /// Drawn taller, for code and the like.
    public var isTall: Bool { if case .drawn(let card) = self { card.face?.isTall == true } else { false } }

    /// A word's entry in the dictionary.
    public var isEntry: Bool {
        guard case .drawn(let card) = self, case .entry? = card.face else { return false }
        return true
    }

    /// Pasted material (JSON), which in a conversation is for talking about.
    public var isMaterial: Bool {
        guard case .drawn(let card) = self, case .code? = card.face else { return false }
        return true
    }

    /// There's no more to come: an answer, or all there is to say.
    public var isWhole: Bool { if case .drawn(let card) = self, card.told { true } else { isAnswer } }

    /// Words that could as well be the reply to a question ("3 weeks ago", "battery").
    public var couldBeReply: Bool {
        guard case .drawn(let card) = self else { return false }
        if case .days = card.picture { return true }
        return card.told && card.hue != .slate || card.told && card.detail.hasSuffix("used")
    }

    /// It stands for the first row below it, which Return then does: an answer, or a timer to start.
    public var leads: Bool { if case .timer(_, _, _, let started) = self { !started } else { isAnswer } }

    /// Whether there's an answer yet, rather than a card waiting for the rest.
    public var isAnswer: Bool {
        switch self {
        case let .globe(from, to, _): from != nil && to != nil
        case let .clock(_, _, waiting): !waiting
        case let .bill(_, _, people, tip): people > 1 || tip > 0
        // Return starts it: that's the command's to say.
        case .timer: false
        case .drawn(let card): card.copy != nil
        }
    }

    private static func dayNumber(_ date: Date, _ calendar: Calendar) -> Int {
        // The same calendar day counted the same way in both places.
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return Int(((utc.date(from: d) ?? date).timeIntervalSince1970 / 86_400).rounded(.down))
    }

    private static func length(_ km: Double, miles: Bool, locale: Locale) -> String {
        let value = miles ? km / 1.609344 : km
        return value.formatted(.number.locale(locale).precision(.fractionLength(value < 10 ? 1 : 0))) + (miles ? " miles" : " km")
    }

    private static func money(_ value: Double, _ symbol: String, locale: Locale) -> String {
        let places = symbol == "¥" ? 0 : 2
        return symbol + value.formatted(.number.locale(locale).precision(.fractionLength(places)))
    }

    // MARK: - How far

    private static let farStarts = ["how far away is it", "how far away is", "how far away", "how far is it", "how far is", "how far",
                                    "whats the distance", "what is the distance", "distance", "how many miles is it", "how many miles is", "how many miles",
                                    "how many km is it", "how many km is", "how many km", "how many kilometers is it", "how many kilometers is",
                                    "how many kilometers", "how many kilometres is it", "how many kilometres is", "how many kilometres"]
    private static let small: Set<String> = ["is", "it", "away", "the", "distance", "between"]

    private static func globe(_ q: String, places: Places, here: Place?, miles: Bool) -> LiveCard? {
        // "paris to london distance", said the other way round.
        let q = q.hasSuffix(" distance") && q.contains(" to ") ? "distance " + q.dropLast(9) : q
        guard let start = farStarts.first(where: { q == $0 || q.hasPrefix($0 + " ") }) else { return nil }
        var words = q.dropFirst(start.count).split(separator: " ").map(String.init)
        var miles = start.contains("miles") ? true : start.contains("km") || start.contains("kilomet") ? false : miles
        // "… in miles".
        if words.count >= 2, words[words.count - 2] == "in" {
            switch words.last {
            case "miles", "mi": miles = true; words.removeLast(2)
            case "km", "kilometers", "kilometres": miles = false; words.removeLast(2)
            default: break
            }
        }
        // On its way to that.
        if let i = words.lastIndex(where: { $0 == "in" || $0 == "i" }), i > 0, i >= words.count - 2,
           ["in miles", "in km", "in kilometers", "in kilometres"].contains(where: { $0.hasPrefix(words[i...].joined(separator: " ")) }),
           places.named(words[..<i].joined(separator: " ")) == nil || i == words.count - 1 {
            words.removeSubrange(i...)
        }
        while let first = words.first, small.contains(first) { words.removeFirst() }
        // Only "how far" is about places from the start; "distance learning" isn't.
        if words.isEmpty { return start.hasPrefix("how far") || q != start ? .globe(from: nil, to: nil, miles: miles) : nil }

        // "tokyo from paris", "from paris to tokyo", "paris and tokyo": names, and the word before each.
        var parts: [(joint: String?, name: [String])] = [(nil, [])]
        for word in words {
            if ["from", "to", "and"].contains(word) {
                if parts[parts.count - 1].name.isEmpty { parts[parts.count - 1].joint = word } else { parts.append((word, [])) }
            } else {
                parts[parts.count - 1].name.append(word)
            }
        }
        let trailing = parts.count > 1 && parts.last?.name.isEmpty == true ? parts.removeLast() : nil
        guard parts.count <= 2, trailing == nil || parts.count == 1 else { return nil }
        var found: [Place?] = []
        for (i, part) in parts.enumerated() {
            let name = part.name.joined(separator: " ")
            let last = i == parts.count - 1 && trailing == nil
            if name.isEmpty { found.append(nil); continue }
            if ["here", "me", "my location"].contains(name) {
                guard let here else { return nil }
                found.append(here)
            } else if let place = places.named(name) {
                found.append(place)
            } else if last, let likely = places.guess(name) {
                found.append(likely)
            } else if last, places.couldBe(name) || isStarting(name) {
                found.append(nil)
            } else if last, let word = part.name.last, isStarting(word), let place = places.named(part.name.dropLast().joined(separator: " ")) {
                found.append(place) // "tokyo f", on its way to "from"
            } else {
                return nil
            }
        }
        let first = found[0], second = found.count > 1 ? found[1] : nil
        if parts.count == 1 {
            // One city: from here, when that's known and nothing says another is coming.
            if let first, let here, trailing == nil, parts[0].joint != "from", first != here { return .globe(from: here, to: first, miles: miles) }
            return parts[0].joint == "from" ? .globe(from: first, to: nil, miles: miles) : .globe(from: nil, to: first, miles: miles)
        }
        guard first == nil || first != second else { return nil }
        return parts[1].joint == "from" ? .globe(from: second, to: first, miles: miles) : .globe(from: first, to: second, miles: miles)
    }

    /// The first letters of a small word: "how far i(s)".
    private static func isStarting(_ word: String) -> Bool {
        !word.contains(" ") && (small.contains { $0.hasPrefix(word) } || ["from", "to", "and"].contains { $0.hasPrefix(word) })
    }

    // MARK: - What time

    private static let timeStems = ["what time is it in", "what time is it now in", "what time is it right now in", "what is the time in",
                                    "whats the time in", "what time in", "current time in", "time in"]

    private static func clock(_ q: String, places: Places, zoneNamed: (String) -> TimeZone?) -> LiveCard? {
        for stem in timeStems where q.hasPrefix(stem + " ") {
            var name = String(q.dropFirst(stem.count + 1))
            // "right now", or the start of it.
            if places.named(name) == nil, zoneNamed(name) == nil {
                let words = name.split(separator: " ").map(String.init)
                for n in 1...2 where words.count > n && "right now".hasPrefix(words.suffix(n).joined(separator: " ")) { name = words.dropLast(n).joined(separator: " ") }
                if name.hasSuffix(" now") || name.hasSuffix(" n") || name.hasSuffix(" no") { name = name.split(separator: " ").dropLast().joined(separator: " ") }
            }
            if let zone = zoneNamed(name) { return .clock(place: places.named(name)?.name ?? title(name), zone: zone) }
            if let place = places.named(name) ?? places.guess(name), let zone = TimeZone(identifier: place.zone) { return .clock(place: place.name, zone: zone) }
            return places.couldBe(name) && stem.hasPrefix("what") ? .clock(place: nil, zone: .current, waiting: true) : nil
        }
        if ["what time is it", "what time is it now", "what time is it right now", "whats the time", "what is the time"].contains(q) {
            return .clock(place: nil, zone: .current)
        }
        // On the way there, the time here.
        let started = ["what time", "whats the time", "what is the time"].contains { q.hasPrefix($0) }
        if started, timeStems.contains(where: { $0.hasPrefix(q) }) { return .clock(place: nil, zone: .current, waiting: true) }
        // "tokyo time": only names of time zones ("nice time" and "bath time" aren't about cities).
        if q.hasSuffix(" time"), let zone = zoneNamed(String(q.dropLast(5))) {
            let name = String(q.dropLast(5))
            return .clock(place: places.named(name)?.name ?? title(name), zone: zone)
        }
        return nil
    }

    /// "pst" → "PST", "south korea" → "South Korea".
    private static func title(_ name: String) -> String {
        name.count <= 3 ? name.uppercased() : name.split(separator: " ").map(\.capitalized).joined(separator: " ")
    }

    // MARK: - The bill

    private static let occasions: Set<String> = ["dinner", "lunch", "breakfast", "brunch", "meal", "bill", "tab", "check", "restaurant", "drinks", "coffee",
                                                 "pizza", "sushi", "taxi", "cab", "uber", "groceries", "tip", "split", "gratuity"]
    private static let joining: Set<String> = ["a", "an", "the", "for", "our", "my", "with", "and", "at", "on", "each", "per", "person", "how", "much", "is",
                                               "what", "whats", "between", "among", "by", "us", "total", "plus", "including", "split", "it", "ways", "way"]
    /// Percentages of something else.
    private static let otherSums: Set<String> = ["off", "discount", "tax", "vat", "sale", "interest", "return", "raise", "of"]

    private static func bill(_ text: String, locale: Locale) -> LiveCard? {
        var rest = " " + text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "what's", with: "whats") + " "
        /// Takes the first match out, and gives its groups.
        func take(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), let whole = Range(m.range, in: rest) else { return nil }
            let groups = (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: rest).map { String(rest[$0]) } ?? "" }
            rest.replaceSubrange(whole, with: "  ")
            return groups
        }
        guard rest.contains(where: \.isNumber) else { return nil }
        let endsInSpace = text.last?.isWhitespace == true

        var tip: Double?
        if let m = take(#"(?<![\d.,])(\d{1,2}(?:\.\d{1,2})?)\s?%"#) { tip = Double(m[0]) }
        var symbol: String?, amount: Double?
        let number = #"(\d[\d,.]*)"#
        if let m = take(#"([$€£¥₹])\s?"# + number) {
            (symbol, amount) = (m[0], value(m[1]))
        } else if let m = take(#"(?<![\d.,])"# + number + #"\s?(€|£|dollars?|bucks|euros?|pounds|quid|usd|eur|gbp)(?![a-z])"#) {
            let named: [String: String] = ["dollar": "$", "bucks": "$", "usd": "$", "euro": "€", "eur": "€", "€": "€"]
            symbol = named[m[1]] ?? named[String(m[1].dropLast())] ?? "£"
            amount = value(m[0])
        }
        var people: Int?
        if let m = take(#"\bwith (?:my )?(\d{1,2}) (?:other |more )?(?:friends|others|people|guests)\b"#) {
            people = Int(m[0]).map { $0 + 1 } // and you
        } else if let m = take(#"(?<![\d.,$€£¥₹])(\d{1,2})\s?(?:people|persons|friends|guests|of us|ways|way|pax)\b"#)
                    ?? take(#"\b(?:between|among|by)\s(\d{1,2})(?![\d.,%])\b"#) {
            people = Int(m[0])
        } else if amount != nil, let m = take(#"(?<![\d.,])(\d{1,2})\s+(p|pe|peo|peop|peopl|w|wa|way|f|fr|fri|frie|frien|friend|o|of|of u)\s*$"#)
                    ?? (endsInSpace ? take(#"(?<![\d.,])(\d{1,2})\s*$"#) : nil) {
            people = Int(m[0]) // "4 peo", on its way to people
        }
        // A number still being typed could be people or a percentage: the card waits for the rest.
        if amount != nil, !endsInSpace { _ = take(#"(?<![\d.,])(\d{1,2})\s*$"#) }
        if amount == nil {
            // "split 90 by 3", "tip on 85": no currency said, so the Mac's own.
            let words = Set(rest.split { !$0.isLetter }.map(String.init))
            guard !words.isDisjoint(with: ["split", "tip", "bill"]), people != nil || tip != nil, let m = take(#"(?<![\d.,])"# + number) else { return nil }
            (symbol, amount) = (locale.currencySymbol.map { $0.count == 1 ? $0 : "$" } ?? "$", value(m[0]))
        }
        guard let amount, let symbol, amount > 0, amount < 10_000_000, (people ?? 1) >= 1 else { return nil }

        // What's left has to be about a bill: "$50 headphones" and "20% off $80" aren't.
        guard !rest.contains(where: { $0.isNumber || $0 == "%" }) else { return nil }
        let words = rest.split { !$0.isLetter }.map(String.init)
        guard Set(words).isDisjoint(with: otherSums) else { return nil }
        let about = words.contains(where: occasions.contains)
        let unknown = words.enumerated().filter { i, word in
            if occasions.contains(word) || joining.contains(word) { return false }
            // The word being typed: fine while it could still be one of those.
            return endsInSpace || i < words.count - 1 || !(occasions.union(joining).union(["people"]).contains { $0.hasPrefix(word) })
        }.count
        guard about || (people ?? 1) > 1, unknown <= ((people ?? 1) > 1 ? 1 : 0) else { return nil }
        return .bill(total: amount, symbol: symbol, people: people ?? 1, tip: tip ?? 0)
    }

    /// "1,200.50", "184,50" and "1.200,50".
    private static func value(_ raw: String) -> Double? {
        var s = raw
        while let last = s.last, last == "," || last == "." { s.removeLast() }
        let comma = s.lastIndex(of: ","), dot = s.lastIndex(of: ".")
        let cents = [comma, dot].compactMap { $0 }.max().map { s.distance(from: $0, to: s.endIndex) - 1 }
        let decimal: Character? = switch (comma, dot) {
        case let (c?, d?): c > d ? "," : "."
        case (_?, nil): cents == 3 ? nil : ","
        case (nil, _?): cents == 3 && s.filter { $0 == "." }.count > 1 ? nil : "."
        default: nil
        }
        return Double(s.compactMap { $0.isNumber ? String($0) : $0 == decimal ? "." : nil }.joined())
    }
}
