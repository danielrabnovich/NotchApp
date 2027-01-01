import Foundation

/// "22*30+15", "(2+3)(4+5)", "$45 x 3", "240 + 15%", "half of 90", "sin 30 degrees": a sum, worked out while
/// it's typed. Plus, minus, times and over are exact (0.1 + 0.2 is 0.3); roots and the like aren't.
public struct Sum: Equatable, Sendable {
    /// The answer as shown: "6,600", "$135", "1.0715 × 10³⁰¹".
    public let title: String
    /// The sum as it was read: "22 × 30 + 15", with what else is worth knowing.
    public let detail: String
    public let copy: String
    public let picture: DotField.Picture
    /// What a dot of it is worth, when that isn't one.
    public let key: Counting.Key?
    /// False while it ends in the middle ("22*30+" is 660 so far).
    public let finished: Bool

    public init?(typing raw: String, locale: Locale = .current) {
        guard raw.count <= 2000, let text = Self.question(raw), !Self.isSomethingElse(text, asked: Self.isAsked(raw)) else { return nil }
        if let whole = Self.read(text, finished: true, locale: locale) { self = whole; return }
        // The part before what's still being typed, its brackets closed.
        var rest = text
        for _ in 0..<3 {
            rest = rest.replacingOccurrences(of: #"([+\-*/^(.×÷ ]|(?<![a-z])[a-z]+ ?)$"#, with: "", options: .regularExpression)
            let dropped = text.dropFirst(rest.count).trimmingCharacters(in: CharacterSet(charactersIn: " +-*/^(.×÷"))
            guard dropped.isEmpty || Self.words.contains(where: { $0.hasPrefix(dropped) }) else { return nil }
            let open = rest.filter { $0 == "(" }.count - rest.filter { $0 == ")" }.count
            guard open >= 0, open < 50 else { return nil }
            if let part = Self.read(rest + String(repeating: ")", count: open), finished: false, locale: locale) { self = part; return }
        }
        return nil
    }

    private init(title: String, detail: String, copy: String, picture: DotField.Picture, key: Counting.Key?, finished: Bool) {
        (self.title, self.detail, self.copy, self.picture, self.key, self.finished) = (title, detail, copy, picture, key, finished)
    }

    // MARK: - What's a sum

    private static let words = ["plus", "minus", "times", "multiplied by", "divided by", "over", "to the power of", "squared", "cubed", "mod",
                                "x", "sqrt", "cbrt", "sin", "cos", "tan", "asin", "acos", "atan", "log", "ln", "abs", "exp", "round", "pi", "square root of", "cube root of", "degrees",
                                "choose", "permute", "factorial", "natural log of", "sinh", "cosh", "tanh", "floor", "ceil", "gcd", "lcm", "max", "min", "sec", "csc", "cot"]

    private static func question(_ raw: String) -> String? {
        var s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
        for start in ["what is ", "what's ", "whats ", "calculate ", "calc ", "how much is ", "solve ", "the ", "="] where s.hasPrefix(start) { s.removeFirst(start.count) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ?="))
        // "=5C2": asked for, as on its own it's as likely a seat.
        if isAsked(raw) { s = s.replacingOccurrences(of: #"(?<=\d)c(?=\d)"#, with: " choose ", options: .regularExpression).replacingOccurrences(of: #"(?<=\d)p(?=\d)"#, with: " permute ", options: .regularExpression) }
        return s.contains(where: \.isNumber) ? s : nil
    }

    /// "=24/7", "24/7=", "calculate 24/7": a sum, whatever else it looks like.
    private static func isAsked(_ raw: String) -> Bool {
        let s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return s.hasPrefix("=") || s.hasSuffix("=") || s.hasPrefix("calc ") || s.hasPrefix("calculate ")
    }

    /// Numbers with a sign between them that nobody's adding up: dates, years, phone numbers, screens, sayings.
    private static func isSomethingElse(_ s: String, asked: Bool) -> Bool {
        if asked { return DrawnCards.literal(s) != nil }
        if ["24/7", "9/11", "50/50", "7-11", "9-5", "4x4"].contains(s) { return true }
        let shapes = [#"^(\d{1,2}/\d{1,2}/\d{2,4}|\d{4}/\d{1,2}/\d{1,2})$"#, #"^(1[0-9]|20)\d\d-(1[0-9]|20)\d\d$"#, #"^\+?[\d() -]*\d{3}-\d{4}$"#, #"^\+\d[\d ()-]{6,}$"#, #"^\d+(-\d+){2,}$"#,
                      #"^\d{3,5}x\d{3,5}$"#, #"^(640|800|1024|1280|1366|1440|1536|1600|1680|1920|2048|2560|2880|3024|3440|3456|3840|5120) x \d{3,4}$"#, #"^0[xbo][0-9a-f]*$"#]
        return shapes.contains { s.range(of: $0, options: .regularExpression) != nil }
    }

    // MARK: - Reading

    private static func read(_ text: String, finished: Bool, locale: Locale) -> Sum? {
        if let list = list(text, finished: finished, locale: locale) { return list }
        guard let tokens = tokens(text) else { return nil }
        // Something has to be done to a number.
        guard tokens.contains(where: { if case .number = $0 { true } else { false } }) else { return nil }
        let signs = tokens.dropFirst(tokens.first == .sign("-") || tokens.first == .sign("+") ? 1 : 0)
        guard zip(signs, signs.dropFirst()).contains(where: Self.works) || signs.contains(where: { switch $0 { case .call, .bang, .choose: true; default: false } }) else { return nil }
        var reader = Reader(tokens)
        guard let value = reader.all(), value.x.isFinite else { return nil }
        let number = Number(value, locale: locale)
        var detail = pretty(tokens, locale)
        if let note = note(tokens, reader, value, locale) { detail += " · " + note }
        let (picture, key) = picture(reader, value, locale)
        return Sum(title: number.shown, detail: detail + (finished ? "" : " …"), copy: number.plain, picture: picture, key: key, finished: finished)
    }

    /// Two things side by side with something to do between them.
    private static func works(_ a: Token, _ b: Token) -> Bool {
        switch (a, b) {
        case (.sign, _), (_, .sign), (.modulo, _), (.percent, .number), (.close, .open), (.close, .number), (.number, .open), (.number, .call), (.number, .constant), (.close, .call): true
        default: false
        }
    }

    /// "average of 4, 8 and 15".
    private static func list(_ text: String, finished: Bool, locale: Locale) -> Sum? {
        guard let m = DrawnCards.groups(#"^(average|avg|mean|median|sum|total|max|min|biggest|smallest)(?: of)?:? ([\d.,$€£ and-]+)$"#, text) else { return nil }
        let pattern = try? NSRegularExpression(pattern: #"([$€£]?)(-?\d{1,3}(?:,\d{3})+(?:\.\d+)?|-?\d+(?:\.\d+)?)"#)
        let found = pattern?.matches(in: m[1], range: NSRange(m[1].startIndex..., in: m[1])) ?? []
        let values = found.compactMap { Range($0.range(at: 2), in: m[1]).flatMap { Decimal(string: m[1][$0].replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) } }
        let symbol = found.first.flatMap { Range($0.range(at: 1), in: m[1]) }.map { String(m[1][$0]) } ?? ""
        guard (2...100).contains(values.count), values.count == found.count else { return nil }
        let total = values.reduce(Decimal(0), +), sorted = values.sorted()
        let middle = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let answer: Decimal = switch m[0] {
        case "average", "avg", "mean": total / Decimal(values.count)
        case "median": middle
        case "max", "biggest": sorted[sorted.count - 1]
        case "min", "smallest": sorted[0]
        default: total
        }
        func shown(_ v: Decimal) -> String { Number(Value(v, money: symbol.isEmpty ? nil : symbol), locale: locale).shown }
        let name = ["avg": "Average", "mean": "Average", "total": "Sum", "biggest": "Biggest", "max": "Biggest", "min": "Smallest"][m[0]] ?? m[0].prefix(1).uppercased() + m[0].dropFirst()
        let isSum = m[0] == "sum" || m[0] == "total"
        let parts = values.map { NSDecimalNumber(decimal: $0).doubleValue }
        let counted = parts.allSatisfy { $0 >= 0 } && parts.count <= 12 ? Counting(parts, locale: locale) : nil
        return Sum(title: shown(answer), detail: "\(name) of \(values.count) numbers" + (isSum ? "" : " · they add up to \(shown(total))"),
                   copy: Number(Value(answer, money: nil), locale: locale).plain,
                   picture: counted?.picture ?? .line(NSDecimalNumber(decimal: answer).doubleValue), key: counted?.key, finished: finished)
    }

    // MARK: - Tokens

    fileprivate enum Token: Equatable {
        case number(Decimal, money: String?, typed: String), sign(Character), open, close, call(String), constant(String)
        case percent, modulo, bang, degrees, comma
        /// "5 choose 2", or with the order counting, "5 permute 2".
        case choose(ordered: Bool)
    }

    private static let calls: [String: String] = ["sqrt": "sqrt", "√": "sqrt", "cbrt": "cbrt", "∛": "cbrt", "sin": "sin", "cos": "cos", "tan": "tan", "asin": "asin", "acos": "acos",
                                                  "atan": "atan", "arcsin": "asin", "arccos": "acos", "arctan": "atan", "log": "log", "log10": "log", "log2": "log2", "ln": "ln",
                                                  "abs": "abs", "exp": "exp", "round": "round", "sinh": "sinh", "cosh": "cosh", "tanh": "tanh", "factorial": "factorial"]
    /// Words with other meanings ("floor 5", "30 sec", "max 3"): functions when a bracket comes straight after.
    private static let bracketed: [String: String] = ["floor": "floor", "ceil": "ceil", "ceiling": "ceil", "sec": "sec", "csc": "csc", "cot": "cot", "max": "max", "min": "min",
                                                      "gcd": "gcd", "gcf": "gcd", "hcf": "gcd", "lcm": "lcm", "ncr": "ncr", "npr": "npr", "choose": "ncr", "comb": "ncr", "perm": "npr"]
    /// Said at more length, in the order they're put right. What's in a function's brackets is a list, so
    /// its commas are never thousands'.
    private static let longer: [(String, String)] = [
        (#"\bgreatest common (divisor|factor)\b|\bhighest common factor\b|\b(gcf|hcf)\b"#, "gcd"), (#"\b(least|lowest) common multiple\b"#, "lcm"),
        (#"\b(gcd|lcm)(?: of)? (\d+)(?:,? and |, ?| )(\d+)\b"#, "$1($2;$3)"),
        (#"\bnatural log(arithm)?\b"#, "ln"), (#"\blogarithm\b"#, "log"), (#"\bsine\b"#, "sin"), (#"\bcosine\b"#, "cos"), (#"\btangent\b"#, "tan"),
        (#"\babsolute value\b"#, "abs"), (#"(?<=[\d)]) ?factorial\b"#, "!"), (#"\blog(?:[ _]?base[ _]?|_)(\d+)(?: of)?\b"#, "logbase$1 "),
        (#"(?<=[\d)]) ?(ncr|choose) ?(?=[\d(])"#, " choosing "), (#"(?<=[\d)]) ?(npr|permute) ?(?=[\d(])"#, " permuting "),
        (#"\b(log|log2|log10|ln|sin|cos|tan|asin|acos|atan|arcsin|arccos|arctan|sinh|cosh|tanh|abs|exp|factorial) of\b"#, "$1"),
    ]

    private static func tokens(_ text: String) -> [Token]? {
        var s = text
        for (phrase, sign) in longer { s = s.replacingOccurrences(of: phrase, with: sign, options: .regularExpression) }
        while let r = s.range(of: #"\b(gcd|lcm|max|min|log|ncr|npr|choose|comb|perm)\([^();]*,[^()]*\)"#, options: .regularExpression) {
            s.replaceSubrange(r, with: s[r].replacingOccurrences(of: ",", with: ";"))
        }
        for (phrase, sign) in [(#"(?<=\d),(?=\d{3}(\D|$))"#, ""), (#"\*\*"#, "^"), (#"\b(the )?square root( of)?\b"#, "sqrt"), (#"\b(the )?cube root( of)?\b"#, "cbrt"),
                               (#"\bmultiplied by\b"#, "*"), (#"\bdivided by\b"#, "/"), (#"\b(raised )?to the power( of)?\b"#, "^"), (#"\bsquared\b"#, "^2"), (#"\bcubed\b"#, "^3"),
                               (#"\b(a )?half of\b"#, "0.5*"), (#"\b(a |one )?third of\b"#, "(1/3)*"), (#"\b(a |one )?quarter of\b"#, "0.25*"), (#"\b(double|twice)\b"#, "2*"), (#"\btriple\b"#, "3*"),
                               (#"\bplus\b"#, "+"), (#"\bminus\b"#, "-"), (#"\btimes\b"#, "*"), (#"\bover\b"#, "/"), (#"\bpercent\b"#, "%")] {
            s = s.replacingOccurrences(of: phrase, with: sign, options: .regularExpression)
        }
        let c = Array(s)
        var i = 0, out: [Token] = []
        while i < c.count {
            let ch = c[i]
            if ch == " " { i += 1; continue }
            // "0xff", "0b101".
            if ch == "0", i + 2 < c.count, "xbo".contains(c[i + 1]), out.last.map({ !$0.isValue }) ?? true {
                let digits = c[(i + 2)...].prefix { $0.isHexDigit }, typed = "0" + String(c[i + 1]) + String(digits).uppercased()
                if let value = DrawnCards.literal(typed.lowercased()) {
                    out.append(.number(Decimal(value), money: nil, typed: typed))
                    i += 2 + digits.count
                    continue
                }
            }
            if ch.isASCII, ch.isNumber || ch == "." {
                var j = i, dot = false
                while j < c.count, c[j].isASCII, c[j].isNumber || (c[j] == "." && !dot) { dot = dot || c[j] == "."; j += 1 }
                // 1e6, but not "2e".
                if j < c.count, c[j] == "e" {
                    var k = j + 1
                    if k < c.count, c[k] == "-" || c[k] == "+" { k += 1 }
                    let digits = k
                    while k < c.count, c[k].isNumber { k += 1 }
                    if k > digits { j = k }
                }
                let typed = String(c[i..<j])
                guard var value = Decimal(string: typed, locale: Locale(identifier: "en_US_POSIX")), !value.isNaN, typed != "." else { return nil }
                // "300k", "1.5m", "2bn".
                let letters = String(c[j...].prefix { $0.isLetter })
                var size = ""
                if let times = ["k": Decimal(1000), "m": 1_000_000, "mm": 1_000_000, "b": 1_000_000_000, "bn": 1_000_000_000][letters] { value *= times; size = letters; j += letters.count }
                let money: String? = i > 0 && "$€£¥".contains(c[i - 1]) ? String(c[i - 1]) : nil
                out.append(.number(value, money: money, typed: typed + size))
                i = j
                continue
            }
            if "$€£¥".contains(ch) { guard i + 1 < c.count, c[i + 1].isNumber || c[i + 1] == "." else { return nil }; i += 1; continue }
            if ch == "√" || ch == "∛" { out.append(.call(calls[String(ch)]!)); i += 1; continue }
            if ch.isLetter {
                var j = i
                while j < c.count, c[j].isLetter || (c[j].isNumber && calls.keys.contains(where: { $0.hasPrefix(String(c[i...j])) })) { j += 1 }
                var word = String(c[i..<j])
                // "22x300", "3xsin…" no; an x between two numbers is times.
                if word == "x", let last = out.last, last.isValue { out.append(.sign("*")); i = j; continue }
                if word == "logbase" {
                    let digits = String(c[j...].prefix { $0.isASCII && $0.isNumber })
                    guard !digits.isEmpty, digits.count <= 9 else { return nil }
                    out.append(.call("log_" + digits))
                    i = j + digits.count
                    continue
                }
                if let call = calls[word] { out.append(.call(call)) }
                else if let call = bracketed[word], j < c.count, c[j] == "(" { out.append(.call(call)) }
                else if word == "choosing" || word == "permuting" { out.append(.choose(ordered: word == "permuting")) }
                else if word == "mod" { out.append(.modulo) }
                else if ["deg", "degree", "degrees"].contains(word) { out.append(.degrees) }
                else if ["pi", "π", "e"].contains(word) { if word == "π" { word = "pi" }; out.append(.constant(word)) }
                else { return nil }
                i = j
                continue
            }
            switch ch {
            case "+", "-", "*", "/", "^": out.append(.sign(ch))
            case "−", "–": out.append(.sign("-"))
            case "×", "·", "⋅": out.append(.sign("*"))
            case "÷": out.append(.sign("/"))
            case "(", "[": out.append(.open)
            case ")", "]": out.append(.close)
            case "!": out.append(.bang)
            case ",", ";": out.append(.comma)
            case "°": out.append(.degrees)
            case "²": out += [.sign("^"), .number(2, money: nil, typed: "2")]
            case "³": out += [.sign("^"), .number(3, money: nil, typed: "3")]
            case "%":
                // "17 % 5" and "17%5" are what's left over; "15% of" and "240 + 15%" aren't.
                let next = c[(i + 1)...].first { $0 != " " }
                let spaced = i > 0 && c[i - 1] == " ", tight = i + 1 < c.count && c[i + 1] != " "
                out.append(next.map { $0.isNumber || $0 == "(" } == true && (spaced || tight) ? .modulo : .percent)
            default: return nil
            }
            i += 1
        }
        return out.isEmpty || out.count > 1500 ? nil : out
    }

    /// "22 × 30 + 15".
    private static func pretty(_ tokens: [Token], _ locale: Locale) -> String {
        var s = ""
        for (i, t) in tokens.enumerated() {
            let before = i > 0 ? tokens[i - 1] : nil
            switch t {
            case let .number(v, money, typed):
                let whole = v == v.whole && typed.allSatisfy(\.isNumber)
                s += (money ?? "") + (whole ? NSDecimalNumber(decimal: v).doubleValue.formatted(.number.locale(locale).precision(.fractionLength(0))) : typed)
            case .sign("^"): s += "^"
            case .sign(let c):
                let sign = c == "*" ? "×" : c == "/" ? "÷" : c == "-" ? "−" : "+"
                s += before?.isValue == true ? " \(sign) " : sign
            case .open: s += before?.isValue == true ? " × (" : "("
            case .close: s += ")"
            case .call(let name):
                let root = name == "sqrt" ? "√" : name == "cbrt" ? "∛" : nil
                let log = name.hasPrefix("log_") ? "log" + name.dropFirst(4).map { c in c.wholeNumberValue.map { String(Array("₀₁₂₃₄₅₆₇₈₉")[$0]) } ?? "" }.joined() : nil
                let said = log ?? (name == "ncr" ? "choose" : name == "npr" ? "permute" : name)
                s += (before?.isValue == true ? " × " : "") + (root ?? said) + (i + 1 < tokens.count && tokens[i + 1] == .open || root != nil ? "" : " ")
            case .constant(let name): s += (before?.isValue == true ? " × " : "") + (name == "pi" ? "π" : name)
            case .percent: s += "%"
            case .modulo: s += " mod "
            case .bang: s += "!"
            case .comma: s += ", "
            case .choose(let ordered): s += ordered ? " permute " : " choose "
            case .degrees: s += "°"
            }
        }
        // 2¹⁰, when it's a plain whole number up there.
        while let r = s.range(of: #"\^−?\d[\d,]*(?![\d.,%!°])"#, options: .regularExpression) {
            s.replaceSubrange(r, with: raised(s[r].dropFirst().filter { $0 != "," }))
        }
        return s
    }

    static func raised(_ s: String) -> String { s.map { c in c.wholeNumberValue.map { String(Array("⁰¹²³⁴⁵⁶⁷⁸⁹")[$0]) } ?? "⁻" }.joined() }

    /// What else there is to say.
    private static func note(_ tokens: [Token], _ r: Reader, _ value: Value, _ locale: Locale) -> String? {
        if let p = r.percentPart { return "the \(Number(Value(p.rate * 100, money: nil), locale: locale).shown)% is \(Number(p.part.x < 0 ? p.part.negative : p.part, locale: locale).shown)" }
        let whole = r.factors.allSatisfy { $0.value.d.map { $0 == $0.whole && $0 > 0 } == true && $0.value.money == nil }
        if r.terms.count == 1, r.factors.count == 2, r.factors[1].sign == "/", whole, let a = r.factors[0].value.d, let b = r.factors[1].value.d, a > b, a / b != (a / b).whole {
            let times = (a / b).whole
            return "\(Number(Value(times, money: nil), locale: locale).shown) remainder \(Number(Value(a - times * b, money: nil), locale: locale).shown)"
        }
        let turns = tokens.contains { [.call("sin"), .call("cos"), .call("tan"), .call("sec"), .call("csc"), .call("cot")].contains($0) }
        if turns, !tokens.contains(.degrees), !tokens.contains(.constant("pi")) {
            var again = Reader(tokens)
            again.inDegrees = true
            guard let v = again.all(), v.x.isFinite else { return "in radians" }
            return abs(v.x - value.x) < 1e-9 ? nil : "in radians; \(Number(v, locale: locale).shown) in degrees"
        }
        // The answer the way the numbers were written.
        if let d = value.d, d == d.whole, d >= 0, value.x < 1.8e19, let first = tokens.lazy.compactMap({ if case let .number(_, _, typed) = $0, typed.count > 2, "xbo".contains(typed.dropFirst().first ?? " ") { String(typed.prefix(2)) } else { nil } }).first {
            return first + String(NSDecimalNumber(decimal: d).uint64Value, radix: first == "0x" ? 16 : first == "0b" ? 2 : 8, uppercase: true)
        }
        // Some write it for the natural one.
        if tokens.contains(.call("log")), !tokens.contains(.comma) { return "log is base 10" }
        return nil
    }

    /// The sum in dots, and what a dot's worth when it isn't one.
    private static func picture(_ r: Reader, _ value: Value, _ locale: Locale) -> (DotField.Picture, key: Counting.Key?) {
        func int(_ v: Value, _ range: ClosedRange<Int>) -> Int? { v.x == v.x.rounded() && v.x >= Double(range.lowerBound) && v.x <= Double(range.upperBound) ? Int(v.x) : nil }
        func counted(_ parts: [Double], taken: Double = 0) -> (DotField.Picture, key: Counting.Key?)? {
            Counting(parts, taken: taken, locale: locale).map { ($0.picture, $0.key) }
        }
        if let p = r.percentPart, value.x >= 0 {
            if let found = p.part.x > 0 ? counted([value.x - p.part.x, p.part.x]) : counted([value.x - p.part.x], taken: -p.part.x) { return found }
        }
        if r.terms.count == 1, r.factors.count == 2 {
            let (a, b) = (r.factors[0].value, r.factors[1].value)
            if r.factors[1].sign == "*", let rows = int(a, 1...50), let columns = int(b, 1...50) { return (.array(rows: rows, columns: columns), nil) }
            if r.factors[1].sign == "/", let all = int(a, 2...Counting.most), let n = int(b, 2...24), all >= n { return (.piles(n, each: all / n, left: all % n), nil) }
        }
        if (2...12).contains(r.terms.count), value.x >= 0 {
            let parts = r.terms.filter { $0.x > 0 }.map(\.x), taken = -r.terms.filter { $0.x < 0 }.reduce(0) { $0 + $1.x }
            if let found = counted(parts, taken: taken) { return found }
        }
        return Counting([abs(value.x)], below: value.x < 0, locale: locale).map { ($0.picture, $0.key) } ?? (.line(value.x), nil)
    }

    // MARK: - Numbers

    /// Exact where it can be (`d`), and near enough everywhere (`x`).
    fileprivate struct Value: Equatable {
        var d: Decimal?
        var x: Double
        var money: String?
        /// Typed with a % sign: "+ 15%" is of what came before.
        var isPercent = false

        init(_ d: Decimal, money: String?) { (self.d, x, self.money) = (d, NSDecimalNumber(decimal: d).doubleValue, money) }
        init(_ x: Double, money: String? = nil) { (self.x, self.money) = (abs(x) < 1e-15 ? 0 : x, money) }
        init(_ d: Decimal?, _ x: Double, money: String?) {
            if let d, !d.isNaN { self.init(d, money: money) } else { self.init(x, money: money) }
        }
        var negative: Value { Value(d.map { -$0 }, -x, money: money) }
    }

    fileprivate struct Number {
        let shown: String, plain: String
        init(_ v: Value, locale: Locale) {
            let size = abs(v.x), sign = v.money ?? ""
            let posix = Locale(identifier: "en_US_POSIX")
            if size >= 1e18 || (size > 0 && size < 1e-9) {
                let power = Int(log10(size).rounded(.down)), head = v.x / pow(10, Double(power))
                shown = (head < 0 ? "−" : "") + sign + abs(head).formatted(.number.locale(locale).precision(.fractionLength(0...4))) + " × 10" + Sum.raised(String(power))
                plain = String(v.x)
                return
            }
            // Four places, or the first four figures of something small. Money has two or none.
            let places = v.money != nil && size >= 0.01 ? 2 : size >= 1 || size == 0 ? 4 : min(12, 3 - Int(log10(size).rounded(.down)))
            var exact = v.d ?? Decimal(v.x), rounded = Decimal()
            NSDecimalRound(&rounded, &exact, places, .plain)
            let least = v.money != nil && rounded != rounded.whole && size >= 0.01 ? 2 : 0
            let absolute = rounded < 0 ? -rounded : rounded
            shown = (rounded < 0 ? "−" : "") + sign + absolute.formatted(.number.locale(locale).precision(.fractionLength(least...places)))
            plain = rounded.formatted(.number.locale(posix).grouping(.never).precision(.fractionLength(0...places)))
        }
    }

    // MARK: - Working it out

    fileprivate struct Reader {
        let t: [Token]
        var i = 0, depth = 0
        /// Deeper than anyone writes, and shallow enough for a background thread's small stack ("sqrt sqrt sqrt …" pasted in).
        static let deepest = 32
        var inDegrees = false
        /// The outermost sum's parts, and the outermost product's when there's only one part.
        var terms: [Value] = [], factors: [(sign: Character, value: Value)] = []
        var percentPart: (rate: Decimal, part: Value)?

        init(_ tokens: [Token]) { t = tokens }

        mutating func all() -> Value? {
            guard let v = sum(), i == t.count else { return nil }
            return v
        }

        private func at(_ token: Token) -> Bool { i < t.count && t[i] == token }

        private mutating func sum() -> Value? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= Self.deepest, var v = product() else { return nil }
            let outer = depth == 1
            if outer { terms = [v] }
            while at(.sign("+")) || at(.sign("-")) {
                let plus = at(.sign("+"))
                i += 1
                guard let next = product() else { return nil }
                var r = next
                if r.isPercent, let rate = r.d {
                    r = Value(v.d.map { $0 * rate }, v.x * r.x, money: v.money)
                    if outer { percentPart = terms.count == 1 && i == t.count ? (rate, plus ? r : r.negative) : nil }
                }
                v = Value(v.d.flatMap { a in r.d.map { plus ? a + $0 : a - $0 } }, plus ? v.x + r.x : v.x - r.x, money: v.money ?? r.money)
                if outer { terms.append(plus ? r : r.negative) }
            }
            return v
        }

        private mutating func product() -> Value? {
            guard var v = signed() else { return nil }
            let outer = depth == 1
            if outer { factors = [("*", v)] }
            while i < t.count {
                var sign: Character = "*"
                switch t[i] {
                case .sign("*"): i += 1
                case .sign("/"): sign = "/"; i += 1
                case .modulo: sign = "%"; i += 1
                case .open, .call, .constant: break // side by side: 2(3+4), 2pi
                case .number: guard t[i - 1] == .close else { return nil }
                default: return v
                }
                guard let r = signed() else { return nil }
                if outer { factors.append((sign, r)) }
                switch sign {
                case "/":
                    guard r.x != 0 else { return nil }
                    v = Value(v.d.flatMap { a in r.d.map { a / $0 } }, v.x / r.x, money: r.money == nil ? v.money : nil)
                case "%":
                    guard r.x != 0, let a = v.d, let b = r.d else { return nil }
                    v = Value(a - (a / b).whole * b, money: nil)
                default:
                    v = Value(v.d.flatMap { a in r.d.map { a * $0 } }, v.x * r.x, money: v.money ?? r.money)
                }
            }
            return v
        }

        /// A sign binds looser than ^, as on paper: -2^2 is -4.
        private mutating func signed() -> Value? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= Self.deepest else { return nil }
            if at(.sign("-")) { i += 1; return signed()?.negative }
            if at(.sign("+")) { i += 1; return signed() }
            return power()
        }

        /// From the right (2^3^2 is 2^9), and it may carry a sign (2^-1).
        private mutating func power() -> Value? {
            guard let base = after() else { return nil }
            guard at(.sign("^")) else { return base }
            i += 1
            guard let up = signed() else { return nil }
            let x = pow(base.x, up.x)
            guard x.isFinite else { return nil }
            // Exact when it's a whole number that fits.
            if let d = base.d, let n = up.d, n == n.whole, abs(up.x) <= 200, abs(x) < 1e36, abs(x) > 1e-20 || x == 0 {
                var out = Decimal(1)
                for _ in 0..<Int(abs(up.x)) { out *= d }
                return Value(up.x < 0 ? 1 / out : out, x, money: base.money)
            }
            return Value(x, money: base.money)
        }

        private mutating func after() -> Value? {
            guard var v = single() else { return nil }
            while i < t.count {
                if at(.percent) {
                    v = Value(v.d.map { $0 / 100 }, v.x / 100, money: nil)
                    v.isPercent = true
                } else if at(.degrees) {
                    v = Value(v.x * .pi / 180)
                } else if at(.bang) {
                    guard let all = Self.ways(v, v, ordered: true) else { return nil }
                    v = all
                } else if i < t.count, case .choose(let ordered) = t[i] {
                    i += 1
                    guard let k = single(), let ways = Self.ways(v, k, ordered: ordered) else { return nil }
                    v = ways
                    continue
                } else { break }
                i += 1
            }
            return v
        }

        /// How many ways to take `k` of `n`. All of them, with the order counting, is n!.
        private static func ways(_ n: Value, _ k: Value, ordered: Bool) -> Value? {
            guard let a = n.d, let b = k.d, a == a.whole, b == b.whole, a >= 0, b >= 0, n.x < 1e15 else { return nil }
            guard b <= a else { return Value(Decimal(0), money: nil) }
            let few = ordered ? b : min(b, a - b)
            guard few <= 10_000 else { return nil }
            var d: Decimal = 1, x = 1.0, exact = true
            for i in stride(from: 1, through: NSDecimalNumber(decimal: few).intValue, by: 1) {
                let next = a - few + Decimal(i), top = x * NSDecimalNumber(decimal: next).doubleValue
                exact = exact && top < 1e37
                if exact { d = ordered ? d * next : d * next / Decimal(i) }
                x = ordered ? top : top / Double(i)
                guard x.isFinite else { return nil }
            }
            return exact ? Value(d, money: nil) : Value(x)
        }

        /// "gcd(12, 18)", "max(3, 7, 5)", "log(8, 2)": nil when it's a function of one thing.
        private mutating func several(_ name: String) -> Value?? {
            guard ["gcd", "lcm", "max", "min", "ncr", "npr", "log"].contains(name), at(.open) else { return nil }
            let start = i
            i += 1
            var values: [Value] = []
            while let v = sum() {
                values.append(v)
                if at(.comma) { i += 1 } else { break }
            }
            if name == "log", values.count == 1 { i = start; return nil }
            guard values.count >= 2, at(.close) else { return .some(nil) }
            i += 1
            let (a, b) = (values[0], values[1])
            switch name {
            case "max": return values.max { $0.x < $1.x }
            case "min": return values.min { $0.x < $1.x }
            case "ncr", "npr": return .some(values.count == 2 ? Self.ways(a, b, ordered: name == "npr") : nil)
            case "log": return .some(values.count == 2 && a.x > 0 && b.x > 0 && b.x != 1 ? Self.near(Foundation.log(a.x) / Foundation.log(b.x)) : nil)
            default:
                let whole = values.compactMap { v in v.x == v.x.rounded() && v.x >= 1 && v.x < 1e15 ? Int(v.x) : nil }
                guard whole.count == values.count else { return .some(nil) }
                func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
                var out = whole[0]
                for n in whole.dropFirst() {
                    if name == "gcd" { out = gcd(out, n); continue }
                    let (product, over) = (out / gcd(out, n)).multipliedReportingOverflow(by: n)
                    guard !over else { return .some(nil) }
                    out = product
                }
                return .some(Value(Decimal(out), money: nil))
            }
        }

        /// Roots of squares, and logs of powers, come out whole.
        private static func near(_ x: Double, money: String? = nil) -> Value {
            let whole = x.rounded()
            return abs(x - whole) < 1e-12 && abs(whole) < 1e15 ? Value(Decimal(whole), money: money) : Value(x)
        }

        private mutating func single() -> Value? {
            guard i < t.count else { return nil }
            switch t[i] {
            case let .number(v, money, _): i += 1; return Value(v, money: money)
            case .constant(let name): i += 1; return Value(name == "pi" ? .pi : M_E)
            case .open:
                i += 1
                guard let v = sum(), at(.close) else { return nil }
                i += 1
                return v
            case .call(let name):
                i += 1
                depth += 1
                defer { depth -= 1 }
                guard depth <= Self.deepest else { return nil }
                if let listed = several(name) { return listed }
                // "sqrt 144", "sin 30 degrees"; "sqrt 2^4" is the root of it all.
                guard let a = at(.sign("-")) ? signed() : at(.open) || name.hasSuffix("sin") || name.hasSuffix("cos") || name.hasSuffix("tan") ? after() : power() else { return nil }
                if name == "factorial" { return Self.ways(a, a, ordered: true) }
                if name == "floor" || name == "ceil", let d = a.d {
                    return Value(d == d.whole ? d : name == "floor" ? (d < 0 ? d.whole - 1 : d.whole) : (d < 0 ? d.whole : d.whole + 1), money: a.money)
                }
                let turn = inDegrees && !name.hasPrefix("a") ? a.x * .pi / 180 : a.x
                let x: Double = switch name {
                case "sqrt": a.x.squareRoot()
                case "cbrt": cbrt(a.x)
                case "sin": sin(turn)
                case "cos": cos(turn)
                case "tan": abs(cos(turn)) < 1e-12 ? .nan : tan(turn)
                case "sec": abs(cos(turn)) < 1e-12 ? .nan : 1 / cos(turn)
                case "csc": abs(sin(turn)) < 1e-12 ? .nan : 1 / sin(turn)
                case "cot": abs(sin(turn)) < 1e-12 ? .nan : cos(turn) / sin(turn)
                case "sinh": sinh(a.x)
                case "cosh": cosh(a.x)
                case "tanh": tanh(a.x)
                case "floor": a.x.rounded(.down)
                case "ceil": a.x.rounded(.up)
                case "gcd", "lcm", "max", "min", "ncr", "npr": .nan
                case "asin": asin(a.x)
                case "acos": acos(a.x)
                case "atan": atan(a.x)
                case "log": a.x > 0 ? log10(a.x) : .nan
                case "log2": a.x > 0 ? Foundation.log2(a.x) : .nan
                case "ln": a.x > 0 ? Foundation.log(a.x) : .nan
                case "abs": abs(a.x)
                case "round": a.x.rounded()
                case let log where log.hasPrefix("log_"):
                    Double(log.dropFirst(4)).map { $0 > 1 && a.x > 0 ? Foundation.log(a.x) / Foundation.log($0) : .nan } ?? .nan
                default: exp(a.x)
                }
                guard x.isFinite else { return nil }
                return Self.near(x, money: name == "abs" || name == "round" ? a.money : nil)
            default: return nil
            }
        }
    }
}

private extension Sum.Token {
    /// Something a sign can come after.
    var isValue: Bool {
        switch self {
        case .number, .close, .constant, .percent, .bang, .degrees: true
        default: false
        }
    }
}

private extension Decimal {
    /// Without its fraction (towards nought).
    var whole: Decimal {
        var v = self, out = Decimal()
        NSDecimalRound(&out, &v, 0, self < 0 ? .up : .down)
        return out
    }
}
