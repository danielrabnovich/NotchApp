import Foundation

/// What the app knows that a card may need. Each is asked for only when a question is about it.
public struct LiveFacts {
    public struct Battery: Equatable, Sendable {
        public var level: Int, charging: Bool, minutes: Int?
        public init(level: Int, charging: Bool, minutes: Int?) { (self.level, self.charging, self.minutes) = (level, charging, minutes) }
    }
    public struct Weather: Equatable, Sendable {
        public enum Kind: Equatable, Sendable, Codable { case clear, partly, cloud, rain, snow, storm, fog }
        public var place: String, temperature: String, detail: String, kind: Kind, night: Bool
        public init(place: String, temperature: String, detail: String, kind: Kind, night: Bool) {
            (self.place, self.temperature, self.detail, self.kind, self.night) = (place, temperature, detail, kind, night)
        }
    }

    public var places: Places?
    /// The city set in Settings.
    public var here: Place?
    /// That, or the time zone's: near enough for the sun and the sky, and named on the card.
    public var near: Place?
    public var now = Date()
    public var locale = Locale.current
    public var home = TimeZone.current
    public var zoneNamed: (String) -> TimeZone? = { _ in nil }
    public var battery: () -> Battery? = { nil }
    /// Bytes free, and in all.
    public var storage: () -> (free: Int64, total: Int64)? = { nil }
    public var memory: () -> (free: Int64, total: Int64)? = { nil }
    /// The times taken on a day; nil when the calendar can't be read.
    public var busy: (Date) -> [DateInterval]? = { _ in nil }
    /// A place (nil: here) and how many days ahead; nil until it's known.
    public var weather: (Place?, Int) -> Weather? = { _, _ in nil }
    /// Text on the clipboard, for "json" or "jwt" on its own; nil when it's marked private.
    public var clipboard: () -> String? = { nil }
    /// The last two texts copied, older first.
    public var copies: () -> (String, String)? = { nil }
    /// What the Mac's dictionary says of a word.
    public var define: (String) -> String? = { _ in nil }
    /// 64 random bytes, the same ones for as long as the card that used them is up.
    public var random: [UInt8] = Array(0..<64)
    /// Changes when a coin is to be flipped again.
    public var luck: UInt64 = 1

    public init() {}

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = home
        c.locale = locale
        return c
    }

    func time(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone ?? home))
    }
}

/// A card that's ready to show: its words, its picture and its colour.
public struct DrawnCard: Equatable, Sendable, Codable {
    public enum Hue: Equatable, Sendable, Codable { case blue, night, amber, green, violet, teal, plum, slate, red, sky, neutral }

    public var title: String
    public var detail: String
    public var picture: DotField.Picture
    public var hue: Hue
    /// What Return copies; nil for a card that's only to look at, or still waiting for the rest.
    public var copy: String?
    /// Return does it over (a coin) rather than copying.
    public var again = false
    /// What a dot's worth in this picture, when it isn't one.
    public var key: Counting.Key?
    /// All there is to say, though there's nothing to copy (the battery, a plot): a whole reply in a chat.
    public var told = false
    /// Drawn in place of the dots.
    public var face: Face?
    public var values: [CardValue]?
    /// Made from `LiveFacts.random`: it's kept while it's up, and a new one's made next time.
    public var made: Bool?
    /// Not for keeping: a password, or what a token says.
    public var secret: Bool?

    /// One with a face of its own.
    init(_ title: String, _ detail: String, _ face: Face, _ hue: Hue, copy: String? = nil, values: [CardValue]? = nil) {
        self.init(title, detail, .bits([]), hue, copy: copy)
        (self.face, self.values) = (face, values)
    }

    public init(_ title: String, _ detail: String, _ picture: DotField.Picture, _ hue: Hue, copy: String? = nil, again: Bool = false, key: Counting.Key? = nil) {
        (self.title, self.detail, self.picture, self.hue, self.copy, self.again, self.key) = (title, detail, picture, hue, copy, again, key)
    }
}

/// The questions behind them, read by plain rules like the rest of `LiveCard`.
public enum DrawnCards {
    public static func read(_ text: String, _ facts: LiveFacts) -> DrawnCard? {
        let q = Places.fold(text)
        guard !q.isEmpty else { return nil }
        // Punctuation matters to these, and not to the rest.
        let raw = text.lowercased().trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "?"))
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "what's ", with: "").replacingOccurrences(of: "what is ", with: "")
        let worded = raw.replacingOccurrences(of: #" ?\bpercent(age)?\b"#, with: "%", options: .regularExpression)
        if let card = told(plot(raw)) ?? colour(raw, q) ?? percent(worded, facts) ?? share(worded, facts) ?? loan(raw, facts) { return card }
        if let card = chance(q, raw, facts) ?? based(raw, facts) ?? morse(raw) ?? year(q, facts) ?? told(mac(q, facts)) { return card }
        // "1:30" keeps its colon.
        let asked = text.lowercased().filter { !"'’?,.!".contains($0) }.split(separator: " ").joined(separator: " ")
        // (In short runs: the compiler gives up on a long one.)
        if let card = entry(raw, facts) ?? told(month(q, facts)) ?? day(asked, facts) { return card }
        if let card = sleep(raw, q, facts) ?? difference(q, facts) ?? cities(raw, facts) { return card }
        if let card = sun(q, facts) ?? told(moon(q, facts)) ?? weather(q, facts) { return card }
        return told(equation(raw)) ?? sum(worded, facts)
    }

    // MARK: - Helpers

    private static func told(_ card: DrawnCard?) -> DrawnCard? {
        var card = card
        card?.told = true
        return card
    }

    static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    static func plain(_ v: Double, _ facts: LiveFacts, places: Int = 2, grouping: Bool = true) -> String {
        let style = FloatingPointFormatStyle<Double>.number.locale(facts.locale).precision(.fractionLength(0...places))
        return v.formatted(grouping ? style : style.grouping(.never))
    }

    private static func count(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }

    /// "7", "7am", "7:30 pm", "noon", in minutes after midnight. `loose` also takes a bare hour.
    static func clockTime(_ s: String, loose: Bool) -> Int? {
        let s = s.trimmingCharacters(in: .whitespaces)
        if s == "noon" || s == "midday" { return 720 }
        if s == "midnight" { return 0 }
        // "7:" and "7:3" are on their way to 7:30.
        guard let m = groups(loose ? #"^(\d{1,2})(?:[:.](\d{0,2}))?\s*(am|pm|a|p)?$"# : #"^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a|p)?$"#, s),
              var hour = Int(m[0]) else { return nil }
        let minute = (Int(m[1]) ?? 0) * (m[1].count == 1 ? 10 : 1)
        guard minute < 60, hour < 24, loose || !m[1].isEmpty || !m[2].isEmpty else { return nil }
        if !m[2].isEmpty {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (m[2].hasPrefix("p") ? 12 : 0)
        }
        return hour * 60 + minute
    }

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// Days from today for "friday", "tomorrow" or the start of either; nil when it's neither.
    static func dayOffset(_ word: String, _ facts: LiveFacts) -> Int? {
        let word = word.trimmingCharacters(in: .whitespaces)
        if word.isEmpty || ["today", "now", "this", "on", "tonight", "right now", "for", "at"].contains(where: { $0.hasPrefix(word) }) { return 0 }
        if "tomorrow".hasPrefix(word) { return 1 }
        guard word.count >= 2 || "mwf".contains(word), let i = weekdays.firstIndex(where: { $0.hasPrefix(word) }) else { return nil }
        let today = facts.calendar.component(.weekday, from: facts.now) - 1
        return (i - today + 7) % 7
    }

    private static func dayName(_ offset: Int, _ facts: LiveFacts) -> String {
        if offset == 0 { return "Today" }
        if offset == 1 { return "Tomorrow" }
        let date = facts.calendar.date(byAdding: .day, value: offset, to: facts.now) ?? facts.now
        return date.formatted(Date.FormatStyle(locale: facts.locale, calendar: facts.calendar, timeZone: facts.home).weekday(.wide))
    }

    static func length(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m) min" : m == 0 ? count(h, "hour") : "\(h)h \(m)m"
    }

    // MARK: - Maths

    private static func percent(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:calculate |calc |how much is )?(\d[\d,]*(?:\.\d+)?)\s*%\s*(of|off)(?:\s+([$€£]?)\s?(\d[\d,]*(?:\.\d*)?)?)?$"#, q),
              let p = Double(m[0].replacingOccurrences(of: ",", with: "")) else { return nil }
        let off = m[1] == "off"
        let share = DotField.Picture.pie(min(1, p / 100), 0xFF6A3D, off ? 0x7FE3D4 : 0x3E8F87)
        guard let base = Double(m[3].replacingOccurrences(of: ",", with: "")) else {
            return DrawnCard(plain(p, facts) + "%", off ? "Off what?" : "Of what?", share, .teal)
        }
        let part = base * p / 100, value = off ? base - part : part
        func shown(_ v: Double) -> String {
            m[2].isEmpty ? plain(v, facts) : m[2] + v.formatted(.number.locale(facts.locale).precision(.fractionLength(v == v.rounded() ? 0 : 2)))
        }
        let detail = off ? "\(plain(p, facts))% off \(shown(base)) · you save \(shown(part))" : "\(plain(p, facts))% of \(shown(base))"
        return DrawnCard(shown(value), detail, share, .teal, copy: plain(value, facts, grouping: false))
    }

    /// Any other sum.
    private static func sum(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let sum = Sum(typing: q, locale: facts.locale) else { return nil }
        return DrawnCard(sum.title, sum.detail, sum.picture, .teal, copy: sum.finished ? sum.copy : nil, key: sum.key)
    }

    /// "80 is what percent of 240", "percent change from 50 to 75", "increase 50 by 10%".
    private static func share(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        let n = #"[$€£]?(\d[\d,]*(?:\.\d+)?)"#
        func value(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: "")) }
        if let m = groups("^\(n) is what ?% of \(n)$", q) ?? groups("^what ?% is \(n) of \(n)$", q) ?? groups("^what ?% of \(n) is \(n)$", q).map({ [$0[1], $0[0]] }),
           let part = value(m[0]), let all = value(m[1]), all > 0 {
            let p = part / all * 100
            return DrawnCard(plain(p, facts) + "%", "\(plain(part, facts)) of \(plain(all, facts))", .pie(min(1, p / 100), 0xFF6A3D, 0x3E8F87), .teal, copy: plain(p, facts, grouping: false) + "%")
        }
        if let m = groups("^(?:% |what(?:'s| is) the % )?(?:change|increase|decrease|difference) (?:from|between) \(n) (?:to|and) \(n)$", q), let from = value(m[0]), let to = value(m[1]), from > 0 {
            let p = (to - from) / from * 100
            let counted = p < 0 ? Counting([from], taken: from - to, locale: facts.locale) : Counting([from, to - from], locale: facts.locale)
            return DrawnCard((p > 0 ? "+" : p < 0 ? "−" : "") + plain(abs(p), facts) + "%", "\(plain(from, facts)) to \(plain(to, facts)) · \(plain(abs(to - from), facts)) \(p < 0 ? "less" : "more")",
                             counted?.picture ?? .line(to), .teal, copy: plain(p, facts, grouping: false) + "%", key: counted?.key)
        }
        if let m = groups("^(increase|raise|decrease|reduce|lower) ([$€£]?\\d[\\d,]*(?:\\.\\d+)?) by (\\d[\\d.]*) ?%$", q) {
            return sum("\(m[1]) \(["increase", "raise"].contains(m[0]) ? "+" : "-") \(m[2])%", facts)
        }
        return nil
    }

    /// "2x + 3 = 11", "solve x^2 - 4 = 0", and a formula of x by itself.
    private static func equation(_ q: String) -> DrawnCard? {
        var s = q, asked = false
        for start in ["solve for x ", "solve for x: ", "solve "] where s.hasPrefix(start) { s.removeFirst(start.count); asked = true; break }
        let sides = s.split(separator: "=", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        // By itself it has to look like one: "x^2 - 4", "2x + 1", "sin(x)", not "x-15" or "x men".
        let looks = sides[0].range(of: #"x ?\^|\dx ?[+*/-] ?\d|\d ?[+*/-] ?\d*x\b|(sin|cos|tan|log|ln|sqrt|abs|exp)\(.*x|\dx$"#, options: .regularExpression) != nil
        guard looks || asked, sides.count <= 2 else { return nil }
        if sides.count == 1 || sides[1].isEmpty {
            guard sides.count == 2 || sides[0].range(of: #"[\^+*/-]|\("#, options: .regularExpression) != nil else { return nil }
            return plot("y = " + sides[0])
        }
        guard let f = Formula(typing: "(\(sides[0]))-(\(sides[1]))") else { return nil }
        // A line or a parabola has its answers worked out; anything else is looked for near nought.
        let c = f(0), a = (f(1) + f(-1)) / 2 - c, b = (f(1) - f(-1)) / 2
        let isPolynomial = [2.7, -3.3, 7.1].allSatisfy { abs(a * $0 * $0 + b * $0 + c - f($0)) < 1e-6 * max(1, abs(f($0))) }
        var roots: [Double] = []
        if isPolynomial {
            if abs(a) < 1e-12 { if abs(b) > 1e-12 { roots = [-c / b] } } else {
                let d = b * b - 4 * a * c
                if abs(d) < 1e-12 { roots = [-b / (2 * a)] } else if d > 0 { roots = [(-b - d.squareRoot()) / (2 * a), (-b + d.squareRoot()) / (2 * a)].sorted() }
            }
        } else {
            let n = 4000
            func x(_ i: Int) -> Double { -20 + 40 * Double(i) / Double(n) }
            for i in 0..<n where roots.count < 7 {
                var (low, high) = (x(i), x(i + 1))
                if f(low) == 0 { roots.append(low); continue }
                guard f(low).isFinite, f(high).isFinite, f(low) * f(high) < 0 else { continue }
                for _ in 0..<50 { let mid = (low + high) / 2; if f(low) * f(mid) <= 0 { high = mid } else { low = mid } }
                if abs(f(low)) < 1e-3 { roots.append(low) }
            }
        }
        func short(_ v: Double) -> String { String(format: "%.4f", abs(v) < 5e-5 ? 0 : v).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression).replacingOccurrences(of: "-", with: "−") }
        let furthest = roots.map(abs).max() ?? 0
        guard let card = plot("y = (\(sides[0]))-(\(sides[1]))", wide: isPolynomial || !f.isPeriodic ? max(5, furthest * 1.4) : nil) else { return nil }
        let title = roots.isEmpty ? (isPolynomial ? "No real answer" : "None from −20 to 20") : roots.count > 3 ? "\(roots.count > 6 ? "Many" : "\(roots.count)") answers" : "x = " + roots.map(short).joined(separator: " or ")
        let detail = "\(pretty(sides[0])) = \(pretty(sides[1]))" + (roots.count > 3 ? " · x = \(roots.sorted { abs($0) < abs($1) }.prefix(3).sorted().map(short).joined(separator: ", ")) …" : "")
        return DrawnCard(title, detail, card.picture, .slate, copy: roots.isEmpty || roots.count > 3 ? nil : roots.map { short($0).replacingOccurrences(of: "−", with: "-") }.joined(separator: ", "))
    }

    private static func pretty(_ formula: String) -> String {
        formula.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "^2", with: "²").replacingOccurrences(of: "^3", with: "³").replacingOccurrences(of: "*", with: "·")
            .replacingOccurrences(of: "pi", with: "π").replacingOccurrences(of: "+", with: " + ").replacingOccurrences(of: "-", with: " − ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func plot(_ q: String, wide asked: Double? = nil) -> DrawnCard? {
        let starts = ["y = ", "y =", "y=", "f(x) = ", "f(x) =", "f(x)=", "plot y = ", "plot y=", "plot ", "graph y = ", "graph y=", "graph of ", "graph "]
        guard let start = starts.filter({ q.hasPrefix($0) }).max(by: { $0.count < $1.count }) else { return nil }
        guard let f = Formula(typing: String(q.dropFirst(start.count))) else { return nil }
        let wide = asked ?? (f.isPeriodic ? 2 * Double.pi : 5), n = 240
        let ys = (0...n).map { f(-wide + 2 * wide * Double($0) / Double(n)) }
        let real = ys.filter(\.isFinite).sorted()
        guard real.count > 8 else { return nil }
        // The middle of it: tan x and 1/x run off to infinity.
        var low = min(0, real[real.count / 50]), high = max(0, real[real.count - 1 - real.count / 50])
        if high - low < 1e-9 { (low, high) = (low - 1, high + 1) }
        let points: [Double?] = ys.map { $0.isFinite && $0 >= low - (high - low) * 0.1 && $0 <= high + (high - low) * 0.1 ? ($0 - low) / (high - low) : nil }
        func short(_ v: Double) -> String { String(format: "%.2f", v == 0 ? 0 : v).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }
        var zeros: [String] = []
        for i in 0...n where ys[i].isFinite {
            var at = 0.0
            if abs(ys[i]) > 1e-9 {
                // Or between this point and the next, unless it jumps there (1/x).
                guard i < n, ys[i + 1].isFinite, abs(ys[i + 1]) > 1e-9, ys[i] * ys[i + 1] < 0, abs(ys[i] - ys[i + 1]) < (high - low) / 2 else { continue }
                at = ys[i] / (ys[i] - ys[i + 1])
            }
            zeros.append(short(-wide + 2 * wide * (Double(i) + at) / Double(n)))
        }
        let range = f.isPeriodic ? "From −2π to 2π" : "From −5 to 5"
        let crossing = zeros.isEmpty ? "never zero" : zeros.count > 3 ? "zero \(zeros.count) times" : "zero at " + zeros.joined(separator: ", ").replacingOccurrences(of: "-", with: "−")
        return DrawnCard("y = " + pretty(f.text), "\(range) · \(crossing)", .plot(points, zero: -low / (high - low)), .slate)
    }

    private static func loan(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        var rest = " " + q + " "
        func take(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), let whole = Range(m.range, in: rest) else { return nil }
            let found = (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: rest).map { String(rest[$0]) } ?? "" }
            rest.replaceSubrange(whole, with: " ")
            return found
        }
        guard let y = take(#"\b(\d{1,2})[ -]?(?:years|year|yrs|yr|yea|ye|y)\b"#), let years = Int(y[0]), (1...60).contains(years) else { return nil }
        let rate = take(#"(?<![\d.])(\d{1,2}(?:\.\d{1,3})?)\s?%"#).flatMap { Double($0[0]) }
        guard let a = take(#"([$€£]?)\s?(\d[\d,]*(?:\.\d+)?)\s?(k|m|thousand|million)?\b"#),
              var amount = Double(a[1].replacingOccurrences(of: ",", with: "")) else { return nil }
        if a[2].hasPrefix("k") || a[2] == "thousand" { amount *= 1000 } else if a[2].hasPrefix("m") { amount *= 1_000_000 }
        _ = take(#"(?<![\d.])(\d{1,2}(?:\.\d{0,3})?)\s*$"#) // the rate, on its way
        let words = rest.split { !$0.isLetter }.map(String.init)
        let fits = ["loan", "mortgage", "borrow", "borrowing", "over", "at", "for", "a", "on", "interest", "rate", "of", "with", "payment", "payments", "monthly", "apr", "fixed"]
        let last = words.last
        guard !rest.contains(where: \.isNumber), words.dropLast().allSatisfy(fits.contains), last == nil || fits.contains(where: { $0.hasPrefix(last!) }),
              words.contains(where: ["loan", "mortgage", "borrow", "borrowing"].contains) || (words.contains("over") && amount >= 1000) else { return nil }
        let symbol = a[0].isEmpty ? facts.locale.currencySymbol.map { $0.count == 1 ? $0 : "$" } ?? "$" : a[0]
        func money(_ v: Double) -> String { symbol + v.formatted(.number.locale(facts.locale).precision(.fractionLength(0))) }
        guard let rate, amount > 0 else {
            return DrawnCard(money(amount), "Over \(count(years, "year")) · at what rate?", .pie(0, 0xFF6A3D, 0x9FF0C4), .green)
        }
        let r = rate / 1200, n = Double(years * 12)
        let monthly = r == 0 ? amount / n : amount * r / (1 - pow(1 + r, -n))
        let interest = max(0, monthly * n - amount)
        return DrawnCard("\(money(monthly)) a month", "\(money(interest)) of the \(money(amount + interest)) you pay is interest",
                         .pie(interest / (amount + interest), 0xFF6A3D, 0x9FF0C4), .green, copy: money(monthly))
    }

    // MARK: - Colour, bits, Morse

    static let named: [String: UInt32] = [
        "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF, "yellow": 0xFFFF00, "orange": 0xFFA500, "purple": 0x800080, "pink": 0xFFC0CB, "teal": 0x008080,
        "navy": 0x000080, "coral": 0xFF7F50, "tomato": 0xFF6347, "gold": 0xFFD700, "indigo": 0x4B0082, "violet": 0xEE82EE, "turquoise": 0x40E0D0,
        "salmon": 0xFA8072, "crimson": 0xDC143C, "lavender": 0xE6E6FA, "maroon": 0x800000, "olive": 0x808000, "lime": 0x00FF00, "cyan": 0x00FFFF,
        "magenta": 0xFF00FF, "khaki": 0xF0E68C, "plum": 0xDDA0DD, "orchid": 0xDA70D6, "beige": 0xF5F5DC, "ivory": 0xFFFFF0, "mint": 0x98FF98,
        "sky blue": 0x87CEEB, "royal blue": 0x4169E1, "hot pink": 0xFF69B4, "forest green": 0x228B22, "slate gray": 0x708090, "slate grey": 0x708090,
        "chocolate": 0xD2691E, "brown": 0xA52A2A, "black": 0x000000, "white": 0xFFFFFF, "gray": 0x808080, "grey": 0x808080, "silver": 0xC0C0C0,
    ]

    private static func colour(_ raw: String, _ q: String) -> DrawnCard? {
        var value: UInt32?, name: String?, typedHex = false
        if let m = groups(#"^#([0-9a-f]{6}|[0-9a-f]{3})$"#, raw) {
            // "#123" is an issue, "#1ae" a colour.
            guard m[0].count == 6 || m[0].contains(where: \.isLetter) else { return nil }
            let six = m[0].count == 6 ? m[0] : m[0].map { "\($0)\($0)" }.joined()
            (value, typedHex) = (UInt32(six, radix: 16), true)
        } else if let m = groups(#"^rgb\(?\s*(\d{1,3})[\s,]+(\d{1,3})[\s,]+(\d{1,3})\s*\)?$"#, raw) {
            let parts = m.compactMap { UInt32($0) }
            guard parts.count == 3, parts.allSatisfy({ $0 < 256 }) else { return nil }
            value = parts[0] << 16 | parts[1] << 8 | parts[2]
        } else {
            for ask in [" hex", " color", " colour", " hex code", " color code", " rgb"] where q.hasSuffix(ask) { name = String(q.dropLast(ask.count)) }
            for ask in ["color ", "colour ", "hex for ", "hex code for "] where q.hasPrefix(ask) { name = String(q.dropFirst(ask.count)) }
            value = name.flatMap { named[$0] }
        }
        guard let value else { return nil }
        let (r, g, b) = (Int(value >> 16 & 0xFF), Int(value >> 8 & 0xFF), Int(value & 0xFF))
        let hex = String(format: "#%06X", value), rgb = "rgb(\(r), \(g), \(b))"
        let top = Double(max(r, g, b)) / 255, low = Double(min(r, g, b)) / 255, light = (top + low) / 2, spread = top - low
        let strength = spread == 0 ? 0 : spread / (1 - abs(2 * light - 1))
        let (x, y, z) = (Double(r) / 255, Double(g) / 255, Double(b) / 255)
        var turn = 0.0
        if spread > 0 { turn = top == x ? (y - z) / spread : top == y ? (z - x) / spread + 2 : (x - y) / spread + 4 }
        let angle = (Int((turn * 60).rounded()) + 360) % 360
        let hsl = "hsl(\(angle), \(Int((strength * 100).rounded()))%, \(Int((light * 100).rounded()))%)"
        let known = name?.capitalized ?? named.first { $0.value == value }?.key.capitalized
        // The form that wasn't typed is the one wanted.
        let title = typedHex ? rgb : hex
        var card = DrawnCard(title, [known, typedHex ? hex : rgb, hsl].compactMap { $0 }.joined(separator: " · "), .swatch(value), .neutral, copy: title)
        card.face = .colour(value, shades: Shades.of(value))
        return card
    }

    private static let code: [Character: String] = [
        "a": ".-", "b": "-...", "c": "-.-.", "d": "-..", "e": ".", "f": "..-.", "g": "--.", "h": "....", "i": "..", "j": ".---", "k": "-.-", "l": ".-..",
        "m": "--", "n": "-.", "o": "---", "p": ".--.", "q": "--.-", "r": ".-.", "s": "...", "t": "-", "u": "..-", "v": "...-", "w": ".--", "x": "-..-",
        "y": "-.--", "z": "--..", "0": "-----", "1": ".----", "2": "..---", "3": "...--", "4": "....-", "5": ".....", "6": "-....", "7": "--...", "8": "---..", "9": "----.",
    ]

    private static func morse(_ q: String) -> DrawnCard? {
        guard let said = groups(#"^(.{1,16}) in morse(?: code)?$"#, q)?.first ?? groups(#"^morse(?: code)?(?: for)? (.{1,16})$"#, q)?.first else { return nil }
        guard !["code", "code for", "for"].contains(said) else { return nil }
        let words = said.split(separator: " ").map { $0.compactMap { code[$0] }.joined(separator: " ") }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let signal = words.joined(separator: " / ")
        return DrawnCard(signal.replacingOccurrences(of: ".", with: "·").replacingOccurrences(of: "-", with: "–"), "“\(said)” in Morse code", .morse(signal), .slate, copy: signal)
    }

    // MARK: - Chance

    private static func chance(_ q: String, _ raw: String, _ facts: LiveFacts) -> DrawnCard? {
        func pick(_ n: Int, _ i: Int = 0) -> Int {
            var x = facts.luck &+ UInt64(i + 1) &* 0x9E37_79B9_7F4A_7C15
            x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
            x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((x ^ (x >> 31)) % UInt64(max(1, n)))
        }
        if ["flip a coin", "flip coin", "coin flip", "toss a coin", "coin toss", "heads or tails"].contains(q) {
            let heads = pick(2) == 0
            return DrawnCard(heads ? "Heads" : "Tails", "A fair flip, just now", .coin(heads: heads, roll: facts.luck), .plum, copy: heads ? "Heads" : "Tails", again: true)
        }
        if let m = groups(#"^(?:roll )?(?:(\d{1,2}) ?)?d(4|6|8|10|12|20|100)$"#, q), q != "d4", !(m[0].isEmpty && !q.hasPrefix("roll")) || q == "d20" {
            return dice(Int(m[0]) ?? 1, sides: Int(m[1]) ?? 6, pick, facts)
        }
        if let m = groups(#"^(?:roll|throw) (?:(a|an|one|two|three|four|five|six|\d{1,2}) )?(?:die|dice)$"#, q) {
            let words = ["two": 2, "three": 3, "four": 4, "five": 5, "six": 6]
            return dice(words[m[0]] ?? Int(m[0]) ?? (q.hasSuffix("dice") && m[0].isEmpty ? 2 : 1), sides: 6, pick, facts)
        }
        let q = ["random number", "a random number", "pick a number", "pick a random number", "give me a random number"].contains(q)
            || groups(#"^random number (b|be|bet|betw|betwe|betwee|between)(?: \d{1,6}(?: (?:a|an|and))?)?$"#, q) != nil ? "random number between 1 and 100" : q
        if let m = groups(#"^(?:pick |give me |choose )?(?:a |an )?(?:random )?number (?:between |from )?(\d{1,6})(?: and | to | )(\d{1,6})$"#, q),
           let a = Int(m[0]), let b = Int(m[1]), a < b {
            let i = pick(b - a + 1)
            return DrawnCard(plain(Double(a + i), facts), "Between \(plain(Double(a), facts)) and \(plain(Double(b), facts))",
                             .picked(i, of: b - a + 1, roll: facts.luck), .plum, copy: "\(a + i)", again: true)
        }
        if let m = groups(#"^(?:pick|choose|decide)(?: one of| between| one| from)?:? (.+,.+|.+ or .+|between .+ and .+)$"#, raw) {
            let list = m[0].hasPrefix("between ") ? String(m[0].dropFirst(8)) : m[0]
            let joined = list.replacingOccurrences(of: " or ", with: ",").replacingOccurrences(of: " and ", with: ",")
            let options = joined.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard (2...12).contains(options.count), options.allSatisfy({ $0.count <= 24 }) else { return nil }
            let i = pick(options.count), chosen = options[i].prefix(1).uppercased() + options[i].dropFirst()
            return DrawnCard(chosen, "Picked from \(options.count)", .picked(i, of: options.count, roll: facts.luck), .plum, copy: options[i], again: true)
        }
        return nil
    }

    private static func dice(_ n: Int, sides: Int, _ pick: (Int, Int) -> Int, _ facts: LiveFacts) -> DrawnCard? {
        guard (1...10).contains(n) else { return nil }
        let rolls = (0..<n).map { pick(sides, $0) + 1 }, total = rolls.reduce(0, +)
        let what = sides == 6 ? (n == 1 ? "One die" : "\(n) dice") : "\(n == 1 ? "" : "\(n)")d\(sides)"
        let picture = sides == 6 ? DotField.Picture.dice(rolls, roll: facts.luck) : .picked(rolls[0] - 1, of: sides, roll: facts.luck)
        return DrawnCard("\(total)", n == 1 ? what : "\(what) · \(rolls.map(String.init).joined(separator: " + "))", picture, .plum, copy: "\(total)", again: true)
    }

    // MARK: - The Mac

    private static func mac(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(facts.locale)) }
        if ["battery", "battery level", "battery life", "battery left", "how much battery", "how much battery is left", "how much battery do i have", "how much battery do i have left", "battery percentage", "battery status"].contains(q) {
            guard let b = facts.battery() else { return nil }
            let left = b.minutes.map { b.charging ? "full in \(length($0))" : "about \(length($0)) left" }
            let detail = b.charging ? ["Charging", left].compactMap { $0 }.joined(separator: " · ") : b.level >= 100 && left == nil ? "Full" : left.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "On battery"
            return DrawnCard("\(b.level)%", detail, .cell(Double(b.level) / 100, charging: b.charging), b.level <= 20 && !b.charging ? .red : .green)
        }
        if groups(#"^(?:how much )?(?:free |disk |storage |drive |mac )*(storage|disk space|free space|space)(?: (?:do i have|is|left|free|available|remaining|on my mac|on this mac))*$"#, q) != nil, q != "space", q != "how much space" {
            guard let s = facts.storage(), s.total > 0 else { return nil }
            let used = Double(s.total - s.free) / Double(s.total)
            return DrawnCard("\(size(s.free)) free", "\(size(s.total - s.free)) of \(size(s.total)) used", .pie(1 - used, 0x4E628C, 0xBFD0FF), used > 0.9 ? .red : .slate)
        }
        if ["ram", "memory usage", "ram usage", "free memory", "how much ram", "how much memory is free"].contains(q) {
            guard let s = facts.memory(), s.total > 0 else { return nil }
            func ram(_ v: Int64) -> String { v.formatted(.byteCount(style: .memory).locale(facts.locale)) }
            let used = Double(s.total - s.free) / Double(s.total)
            return DrawnCard("\(ram(s.free)) free", "\(ram(s.total - s.free)) of \(ram(s.total)) memory used", .pie(1 - used, 0x4E628C, 0xBFD0FF), .slate)
        }
        return nil
    }

    // MARK: - Days

    private static func year(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        let asks = ["year progress", "how much of the year is left", "how much of the year is over", "how far through the year", "how far through the year are we",
                    "day of the year", "what day of the year is it", "what week is it", "week number", "how many days left in the year", "days left in the year"]
        guard asks.contains(q) else { return nil }
        let cal = facts.calendar
        guard let today = cal.ordinality(of: .day, in: .year, for: facts.now), let days = cal.range(of: .day, in: .year, for: facts.now)?.count else { return nil }
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = facts.home
        let week = iso.component(.weekOfYear, from: facts.now), left = days - today
        let picture = DotField.Picture.days(days, done: today - 1)
        let rest = left == 0 ? "the last day of the year" : "\(count(left, "day")) left"
        if q.contains("week") { return DrawnCard("Week \(week)", "Day \(today) of \(days) · \(rest)", picture, .plum, copy: "\(week)") }
        if q.contains("day") && !q.contains("left") { return DrawnCard("Day \(today)", "Of \(days) · \(rest)", picture, .plum, copy: "\(today)") }
        let share = Int((Double(today - 1) / Double(days) * 100).rounded(.down))
        return DrawnCard(q.contains("left") ? count(left, "day") : "\(share)%", q.contains("left") ? "\(share)% of the year gone" : "Of the year gone · \(rest)", picture, .plum, copy: q.contains("left") ? "\(left)" : "\(share)%")
    }

    /// "days until Christmas", once the app has worked out the date.
    public static func countdown(days: Int, to date: Date, _ facts: LiveFacts) -> DrawnCard {
        let when = date.formatted(Date.FormatStyle(locale: facts.locale, calendar: facts.calendar, timeZone: facts.home).weekday(.wide).day().month(.wide).year())
        let title = days == 0 ? "Today" : count(abs(days), "day") + (days < 0 ? " ago" : "")
        let weeks = abs(days) >= 14 ? " · \(abs(days) / 7) weeks\(abs(days) % 7 == 0 ? "" : " and \(count(abs(days) % 7, "day"))")" : ""
        return DrawnCard(title, when + weeks, .days(max(1, min(1500, abs(days))), done: 0), .plum, copy: "\(days)")
    }

    private static func day(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        let patterns = [#"^(?:am i|are we) (?:free|busy|available)(?: (?:on|this))?(?: ([a-z]+))?(?: at (.+)| at?)?$"#, #"^(?:when am i free|free time|my free time)(?: on)?(?: ([a-z]+))?$"#,
                        #"^my (?:day|schedule|calendar|agenda)(?: on| for)?(?: ([a-z]+))?$"#, #"^(?:whats on(?: my (?:calendar|schedule|agenda))?(?: for)?|what do i have|what have i got|hows my day|how busy am i)(?: on)?(?: ([a-z]+))?$"#,
                        #"^(today|tomorrow)s (?:schedule|calendar|agenda|meetings)$"#]
        guard let m = patterns.lazy.compactMap({ groups($0, q) }).first else { return nil }
        // "what's on netflix" isn't a day, and "what's on" alone isn't a question yet.
        if m[0].isEmpty, q == "whats on" || q == "what do i have" || q == "what have i got" { return nil }
        guard let offset = dayOffset(m[0], facts) else { return nil }
        let cal = facts.calendar, start = cal.startOfDay(for: cal.date(byAdding: .day, value: offset, to: facts.now) ?? facts.now)
        guard let found = facts.busy(start) else { return nil }
        func at(_ hour: Int) -> Date { cal.date(bySettingHour: hour, minute: 0, second: 0, of: start) ?? start }
        func hours(_ d: Date) -> Double { d.timeIntervalSince(start) / 3600 }
        // Joined up where they overlap.
        var busy: [DateInterval] = []
        for b in found.sorted(by: { $0.start < $1.start }) where b.duration > 0 {
            if let last = busy.last, b.start <= last.end { busy[busy.count - 1] = DateInterval(start: last.start, end: max(last.end, b.end)) } else { busy.append(b) }
        }
        let from = max(0, min(8, busy.first.map { hours($0.start).rounded(.down) } ?? 8))
        let to = min(24, max(20, busy.last.map { hours($0.end).rounded(.up) } ?? 20))
        let now: Double? = offset == 0 && hours(facts.now) > from && hours(facts.now) < to ? hours(facts.now) : nil
        let blocks = busy.map { SIMD2(max(from, hours($0.start)), min(to, hours($0.end))) }
        let picture = DotField.Picture.band(blocks, from: from, to: to, now: now)
        let name = dayName(offset, facts), events = found.isEmpty ? "nothing on your calendar" : count(found.count, "event")

        if m.count > 1, let typed = clockTime(m[1], loose: true) {
            let bare = !m[1].contains("m") && !m[1].contains(":") && typed < 8 * 60 && typed >= 60
            let moment = start.addingTimeInterval(Double(typed + (bare ? 720 : 0)) * 60)
            let taken = busy.first { $0.start <= moment && $0.end > moment }
            let next = busy.first { $0.start > moment }
            let detail = taken.map { "Until \(facts.time($0.end))" } ?? next.map { "Until \(facts.time($0.start))" } ?? "For the rest of the day"
            return DrawnCard("\(taken == nil ? "Free" : "Busy") at \(facts.time(moment))", "\(name) · \(detail.prefix(1).lowercased() + detail.dropFirst())", picture, .violet)
        }
        // The longest stretch between nine and six, from now on.
        let open = max(at(9), offset == 0 ? facts.now : .distantPast), close = at(18)
        if open >= close {
            let later = busy.filter { $0.end > facts.now }.count
            return DrawnCard(later == 0 ? "All done" : "\(later) to go", "\(name) · \(later == 0 ? "nothing more on your calendar" : events)", picture, .violet)
        }
        if !busy.contains(where: { $0.end > open && $0.start < close }) {
            return DrawnCard(offset == 0 && open > at(9) ? "Free from now" : "Free all day", "\(name) · \(events)", picture, .violet)
        }
        var best = DateInterval(start: open, duration: 0), cursor = open
        for b in busy + [DateInterval(start: close, duration: 0)] {
            let end = min(close, b.start)
            if end.timeIntervalSince(cursor) > best.duration { best = DateInterval(start: cursor, end: end) }
            cursor = max(cursor, b.end)
        }
        guard best.duration >= 15 * 60 else { return DrawnCard("Full day", "\(name) · \(events), no gap between 9 and 6", picture, .violet) }
        return DrawnCard("\(length(Int(best.duration / 60))) free", "\(name), \(facts.time(best.start)) to \(facts.time(best.end)) · \(events)", picture, .violet)
    }

    // MARK: - Sleep

    private static func sleep(_ raw: String, _ q: String, _ facts: LiveFacts) -> DrawnCard? {
        if ["what time should i go to bed", "when should i go to bed", "what time should i sleep", "when should i sleep", "what time should i go to sleep", "when should i go to sleep"].contains(q) {
            return DrawnCard("When do you get up?", "Add “to wake up at 7”", .moons(5), .night)
        }
        let cal = facts.calendar, midnight = cal.startOfDay(for: facts.now)
        func time(_ minutes: Int) -> String { facts.time(midnight.addingTimeInterval(Double((minutes % 1440 + 1440) % 1440) * 60)) }
        let waking = #"^(?:(?:if|when) i (?:have to |need to |want to )?(?:wake|get) up at|if i wake at|wake up at|wake at|bedtime for|bedtime if i wake(?: up)? at|(?:when|what time) should i (?:go to )?(?:sleep|bed) (?:to|if i|for) (?:wake|get)(?: up)?(?: at)?) (.+)$"#
        if let typed = groups(waking, raw)?.first, let wake = clockTime(typed, loose: true) {
            // Six, five and four rounds of an hour and a half, and a quarter of an hour to drop off.
            let beds = [6, 5, 4].map { time(wake - $0 * 90 - 15) }
            return DrawnCard(beds[1], "To bed for 5 sleep cycles by \(time(wake)) · or \(beds[0]), \(beds[2])", .moons(5), .night, copy: beds[1])
        }
        var bed: Int?
        if ["if i sleep now", "if i go to sleep now", "if i go to bed now", "when should i wake up"].contains(q) {
            bed = Int(facts.now.timeIntervalSince(midnight) / 60)
        } else if let typed = groups(#"^if i (?:go to )?(?:sleep|bed) at (.+)$"#, raw)?.first, let t = clockTime(typed, loose: true) {
            bed = t < 12 * 60 && t >= 6 * 60 && !typed.contains("a") ? t + 720 : t
        }
        guard let bed else { return nil }
        let ups = [4, 5, 6].map { time(bed + 15 + $0 * 90) }
        return DrawnCard(ups[1], "Wake after 5 sleep cycles · or \(ups[0]), \(ups[2])", .moons(5), .night, copy: ups[1])
    }

    // MARK: - Meeting across cities

    private static func zone(_ name: String, _ facts: LiveFacts) -> (name: String, zone: TimeZone)? {
        let name = Places.fold(name)
        if let place = facts.places?.named(name), let zone = facts.zoneNamed(name) ?? TimeZone(identifier: place.zone) { return (place.name, zone) }
        return facts.zoneNamed(name).map { (name.count <= 4 ? name.uppercased() : name.capitalized, $0) }
    }

    /// "time difference tokyo london", "… between tokyo and london", "… with tokyo".
    private static func difference(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let said = groups(#"^(?:whats the |what is the )?time(?: zone)? difference (?:between |from |with |to |in |of )?(.+)$"#, q)?.first else { return nil }
        let words = said.split(separator: " ").map(String.init).filter { !["and", "to", "vs", "here", "from"].contains($0) }
        var ends: [(name: String, zone: TimeZone)] = []
        if let one = zone(words.joined(separator: " "), facts) { ends = [one, ("here", facts.home)] }
        for i in 1..<max(1, words.count) where ends.isEmpty {
            if let a = zone(words[..<i].joined(separator: " "), facts), let b = zone(words[i...].joined(separator: " "), facts) { ends = [a, b] }
        }
        guard ends.count == 2 else { return nil }
        func offset(_ z: TimeZone) -> Int { z.secondsFromGMT(for: facts.now) }
        let gap = (offset(ends[0].zone) - offset(ends[1].zone)) / 60
        let faces = ends.map { ((Int(facts.now.timeIntervalSince1970) + offset($0.zone)) % 86_400 + 86_400) % 86_400 }
        let title = gap == 0 ? "No difference" : length(abs(gap))
        let times = "\(facts.time(facts.now, in: ends[0].zone)) and \(facts.time(facts.now, in: ends[1].zone)) now"
        return DrawnCard(title, gap == 0 ? times : "\(ends[0].name) is \(gap > 0 ? "ahead of" : "behind") \(ends[1].name) · \(times)", .clocks(faces), .night, copy: title)
    }

    private static func cities(_ raw: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let places = facts.places else { return nil }
        let time = #"(\d{1,2}(?::\d{2})?\s?(?:am|pm)|\d{1,2}:\d{2}|noon|midday|midnight)"#
        func zone(_ name: String) -> (name: String, zone: TimeZone)? { Self.zone(name, facts) }
        let raw = raw.replacingOccurrences(of: "( in?|(?<! in) to?)$", with: "", options: .regularExpression)
        var minutes: Int?, from = ("here", facts.home), list = ""
        if let m = groups("^(?:meeting at |call at |at )?\(time)(?: here| my time)? in (.+)$", raw) {
            (minutes, list) = (clockTime(m[0], loose: false), m[1])
        } else if let m = groups("^(?:meeting at |call at |at )?\(time) (.+?)(?: time)?(?: (?:in|to) (.+))?$", raw), let there = zone(m[1]) {
            (minutes, from, list) = (clockTime(m[0], loose: false), there, m[2])
        }
        guard let minutes else { return nil }
        var targets: [(name: String, zone: TimeZone)] = []
        let names = list.replacingOccurrences(of: " and ", with: ",").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for (i, name) in names.enumerated() {
            if let found = zone(name) { targets.append(found); continue }
            // The one being typed: the others are enough until it's whole.
            let word = name.split(separator: " ").last.map(String.init) ?? "", before = name.dropLast(word.count).trimmingCharacters(in: .whitespaces)
            if i == names.count - 1, i > 0 || from.0 != "here" || "and".hasPrefix(word) {
                if "and".hasPrefix(word), let found = zone(before) { targets.append(found); continue }
                if places.couldBe(name) || "and".hasPrefix(name) { continue }
            }
            return nil
        }
        if targets.isEmpty { targets = from.0 == "here" ? [] : [("Here", facts.home)] }
        guard (1...4).contains(targets.count) else { return nil }
        // That time today, where it was said.
        var there = Calendar(identifier: .gregorian)
        there.timeZone = from.1
        guard let moment = there.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: facts.now) else { return nil }
        func dayNumber(_ zone: TimeZone) -> Int { Int((Double(Int(moment.timeIntervalSince1970) + zone.secondsFromGMT(for: moment)) / 86_400).rounded(.down)) }
        var faces: [Int] = [], lines: [String] = [], times: [String] = []
        for (name, zone) in targets {
            let seconds = Int(moment.timeIntervalSince1970) + zone.secondsFromGMT(for: moment)
            let local = (seconds % 86_400 + 86_400) % 86_400, hour = local / 3600, gap = dayNumber(zone) - dayNumber(from.1)
            faces.append(local)
            times.append(facts.time(moment, in: zone))
            lines.append(name + (gap > 0 ? ", next day" : gap < 0 ? ", day before" : "") + (targets.count < 3 && (hour < 6 || hour >= 23) ? ", asleep" : ""))
        }
        let when = "\(facts.time(moment, in: from.1)) \(from.0 == "here" ? "here" : "in " + from.0)"
        return DrawnCard(times.joined(separator: "  "), lines.joined(separator: " · ") + (lines.count > 2 ? "" : " · when it’s \(when)"), .clocks(faces), .night, copy: times.count == 1 ? times[0] :
            zip(targets, times).map { "\($0.name) \($1)" }.joined(separator: ", "))
    }

    // MARK: - The sky

    private static func sun(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:when is |when does |what time is |what time does )?(?:the )?(sunset|sunrise|sun set|sun rise|daylight|golden hour)(?: (today|tomorrow|tonight))?(?: i| in(?: (.+))?)?$"#, q) else { return nil }
        var place = facts.near, waiting = false
        if !m[2].isEmpty {
            guard let found = facts.places?.named(m[2]) ?? facts.places?.guess(m[2]) else {
                guard facts.places?.couldBe(m[2]) == true else { return nil }
                waiting = true
                return near(facts.near, m, waiting, facts)
            }
            place = found
        }
        return near(place, m, waiting, facts)
    }

    private static func near(_ place: Place?, _ m: [String], _ waiting: Bool, _ facts: LiveFacts) -> DrawnCard? {
        guard let place else { return nil }
        let zone = TimeZone(identifier: place.zone) ?? facts.home
        let day = facts.now.addingTimeInterval(m[1] == "tomorrow" ? 86_400 : 0)
        switch Sky.sun(on: day, latitude: place.latitude, longitude: place.longitude, zone: zone) {
        case .upAllDay: return DrawnCard("Up all day", "\(place.name) · the sun doesn’t set", .arc(0.5), .amber)
        case .downAllDay: return DrawnCard("Dark all day", "\(place.name) · the sun doesn’t rise", .arc(nil), .night)
        case let .times(rise, set):
            let light = Int(set.timeIntervalSince(rise) / 60)
            let through = facts.now.timeIntervalSince(rise) / set.timeIntervalSince(rise)
            let isToday = m[1] != "tomorrow", up = isToday && through > 0 && through < 1
            let wanted = m[0].hasSuffix("rise") ? facts.time(rise, in: zone) : m[0] == "daylight" ? length(light)
                : facts.time(m[0] == "golden hour" ? set.addingTimeInterval(-3600) : set, in: zone)
            let still = up ? "\(length(max(1, Int(set.timeIntervalSince(facts.now) / 60)))) of light left" : "\(length(light)) of daylight"
            let other = m[0].hasSuffix("rise") ? "sets \(facts.time(set, in: zone))" : m[0] == "daylight" ? "\(facts.time(rise, in: zone)) to \(facts.time(set, in: zone))" : "rises \(facts.time(rise, in: zone))"
            return DrawnCard(wanted, "\(place.name)\(isToday ? "" : ", tomorrow") · \(other) · \(still)", .arc(up ? through : nil), up || !isToday ? .amber : .night, copy: waiting ? nil : wanted)
        }
    }

    private static func moon(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        let now = ["moon", "moon phase", "the moon", "moon tonight", "moon phase tonight", "phase of the moon", "what phase is the moon"].contains(q)
        let full = ["full moon", "next full moon", "when is the full moon", "when is the next full moon", "when is full moon"].contains(q)
        let new = ["new moon", "next new moon", "when is the new moon", "when is the next new moon"].contains(q)
        guard now || full || new else { return nil }
        func date(_ d: Date) -> String {
            d.formatted(Date.FormatStyle(locale: facts.locale, calendar: facts.calendar, timeZone: facts.home).weekday(.wide).day().month(.wide))
        }
        if now {
            let phase = Sky.moon(at: facts.now), lit = Int(((1 - cos(phase * 2 * .pi)) / 2 * 100).rounded())
            return DrawnCard(Sky.name(phase), "\(lit)% lit · full on \(date(Sky.next(0.5, after: facts.now)))", .moon(phase), .night)
        }
        let next = Sky.next(full ? 0.5 : 0, after: facts.now)
        let gap = facts.calendar.dateComponents([.day], from: facts.calendar.startOfDay(for: facts.now), to: facts.calendar.startOfDay(for: next)).day ?? 0
        let short = next.formatted(Date.FormatStyle(locale: facts.locale, calendar: facts.calendar, timeZone: facts.home).day().month(.wide))
        return DrawnCard(short, "\(full ? "Full" : "New") moon · \(gap == 0 ? "today" : gap == 1 ? "tomorrow" : "in \(gap) days")", .moon(full ? 0.5 : 0.02), .night, copy: short)
    }

    private static func weather(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:whats the |hows the |what is the |how is the )?(?:weather|forecast)(?: (.+))?$"#, q) else { return nil }
        var words = m[0].split(separator: " ").map(String.init)
        var offset = 0
        // The weekend is its Saturday, or today once it's here.
        if words.last == "weekend" {
            words.removeLast()
            if words.last == "the" || words.last == "this" { words.removeLast() }
            if words.last == "for" || words.last == "on" { words.removeLast() }
            words.append([1, 7].contains(facts.calendar.component(.weekday, from: facts.now)) ? "today" : "saturday")
        }
        if words.count != 1 || words[0] != "in", let last = words.last, last != "in", let found = dayOffset(last, facts),
           words.count == 1 || last.count > 2 || facts.places?.named(words.drop { $0 == "in" || $0 == "for" }.joined(separator: " ")) == nil {
            (offset, words) = (found, words.dropLast())
            if ["on", "this", "for"].contains(words.last) { words.removeLast() }
        }
        if let first = words.first, ["in", "for", "at"].contains(first) { words.removeFirst() }
        func drawn(_ w: LiveFacts.Weather) -> DrawnCard {
            let dull = [.rain, .snow, .storm, .fog, .cloud].contains(w.kind)
            return DrawnCard(w.temperature, "\(w.place) · \(w.detail)", .sky(w.kind, night: w.night), w.night ? .night : dull ? .slate : .sky)
        }
        guard !words.isEmpty else { return facts.weather(nil, offset).map(drawn) }
        let name = words.joined(separator: " ")
        // Only a whole name is looked up; the start of one turns the globe there.
        if let place = facts.places?.named(name) {
            if let known = facts.weather(place, offset) { return drawn(known) }
            return DrawnCard(place.name, "\(place.country) · looking at the sky…", .globe(from: nil, to: [place.latitude, place.longitude]), .blue)
        }
        if let likely = facts.places?.guess(name) {
            return DrawnCard(likely.name, likely.country, .globe(from: nil, to: [likely.latitude, likely.longitude]), .blue)
        }
        return facts.places?.couldBe(name) == true ? DrawnCard("Where?", "The weather in a city", .globe(from: nil, to: nil), .blue) : nil
    }
}
