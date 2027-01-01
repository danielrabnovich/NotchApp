import Foundation

/// Numbers written other ways: "255 in binary", "0o755", "ff in octal", "1201 base 3 to hex",
/// "0xff + 0b101 in hex", "2026 in roman numerals". The other common ways are on the line under it.
extension DrawnCards {
    private static let bases: [(name: String, base: Int)] = [("binary", 2), ("octal", 8), ("decimal", 10), ("denary", 10), ("hexadecimal", 16)]

    /// "hex", "oct", "base 7": also half typed, once there's enough to tell ("bina").
    private static func base(_ word: String) -> Int? {
        if let n = groups(#"^base ?(\d{1,2})$"#, word).flatMap({ Int($0[0]) }) { return (2...36).contains(n) ? n : nil }
        return word.count < 3 ? nil : bases.first { $0.name.hasPrefix(word) }?.base
    }

    static func based(_ raw: String, _ facts: LiveFacts) -> DrawnCard? {
        var q = raw.trimmingCharacters(in: .whitespaces)
        for start in ["convert ", "write ", "="] where q.hasPrefix(start) { q.removeFirst(start.count) }
        guard q.contains(where: { $0.isNumber || $0 == " " }) else { return nil }
        if let card = roman(q, facts) { return card }
        // On its own, a number that says what it's in.
        if let value = literal(q) ?? groups(#"^([0-9a-z]+) (base ?\d{1,2})$"#, q).flatMap({ m in base(m[1]).flatMap { number(m[0], $0) } })
            ?? groups(#"^([01]{4,}) binary$"#, q).flatMap({ number($0[0], 2) }) {
            return card(value, to: 10, from: source(q), facts)
        }
        // "0xff +": what there is so far.
        if let m = groups(#"^(0[xbo][0-9a-f]+) ?[+\-*/^×÷]$"#, q), let value = literal(m[0]) {
            var soFar = card(value, to: 10, from: source(m[0]), facts)
            soFar.copy = nil
            return soFar
        }
        guard let m = groups(#"^(.+?) (?:(?:in|to|as|into|=) )(base ?\d{1,2}|[a-z]+)$"#, q) else { return waiting(q, facts) }
        guard let to = base(m[1]) else { return waiting(q, facts) }
        let from = m[0].hasPrefix("from ") ? String(m[0].dropFirst(5)) : m[0]
        if let value = value(from, to: to) { return card(value.0, to: to, from: value.base, facts) }
        if from.hasPrefix("-"), to == 2 || to == 16, let size = UInt64(from.dropFirst()) { return negative(size, to: to, facts) }
        // A sum, in any of them: "0xff + 1 in binary".
        if let sum = Sum(typing: from, locale: facts.locale), sum.finished, let value = UInt64(sum.copy) { return card(value, to: to, from: 10, facts) }
        return nil
    }

    /// "22*300 in he": the sum stays up while its base is typed.
    private static func waiting(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(.*[+*/^×÷!)-].*?) (i|in|t|to|a|as|int|into)(?: ([a-z]*(?: \d{0,2})?))?$"#, q), m[2].isEmpty || "base ".hasPrefix(m[2]) || m[2].hasPrefix("base ") || bases.contains(where: { $0.name.hasPrefix(m[2]) }),
              let sum = Sum(typing: m[0], locale: facts.locale), sum.finished else { return nil }
        return DrawnCard(sum.title, sum.detail + " …", sum.picture, .teal, key: sum.key)
    }

    // MARK: - Reading

    private static func number(_ s: String, _ base: Int) -> UInt64? { s.isEmpty || s.hasPrefix("+") ? nil : UInt64(s, radix: base) }

    /// "0xff", "0b1010", "0o755".
    static func literal(_ s: String) -> UInt64? {
        let base = s.hasPrefix("0x") ? 16 : s.hasPrefix("0b") ? 2 : s.hasPrefix("0o") ? 8 : 0
        return base == 0 ? nil : number(String(s.dropFirst(2)), base)
    }

    private static func source(_ s: String) -> Int {
        if let m = groups(#" (base ?\d{1,2})$"#, s) { return base(m[0]) ?? 10 }
        return s.hasPrefix("0x") ? 16 : s.hasPrefix("0o") ? 8 : 2
    }

    /// The number, and what it was written in.
    private static func value(_ s: String, to: Int) -> (UInt64, base: Int)? {
        if let value = literal(s) { return (value, source(s)) }
        // "777 octal", "octal 777", "1010 from binary", "1201 base 3".
        if let m = groups(#"^([0-9a-z ]+?) (?:from |in )?(base ?\d{1,2}|[a-z]{3,})$"#, s), let base = base(m[1]) {
            return number(m[0].filter { $0 != " " }, base).map { ($0, base) }
        }
        if let m = groups(#"^([a-z]{3,}) ([0-9a-z]+)$"#, s), let base = base(m[0]) { return number(m[1], base).map { ($0, base) } }
        let plain = s.replacingOccurrences(of: #"(?<=\d),(?=\d{3}(\D|$))"#, with: "", options: .regularExpression)
        let bits = s.filter { $0 != " " }
        let inBits = bits.allSatisfy { "01".contains($0) }
        // Noughts and ones are binary when they're on their way to decimal, or written in fours.
        if inBits, bits.count >= 2, to == 10 || s.contains(" ") && s.split(separator: " ").allSatisfy({ $0.count == 4 || $0.count == 8 }) { return number(bits, 2).map { ($0, 2) } }
        if plain.allSatisfy({ $0.isASCII && $0.isNumber }) { return to == 10 ? nil : number(plain, 10).map { ($0, 10) } }
        // "ff", "dead".
        return plain.count >= 2 && plain.allSatisfy(\.isHexDigit) ? number(plain, 16).map { ($0, 16) } : nil
    }

    // MARK: - Showing

    private static func digits(_ value: UInt64, _ base: Int) -> [Int] { String(value, radix: base).compactMap { $0.hexDigitValue ?? Int(String($0), radix: 36) } }

    private static func bits(_ value: UInt64) -> (all: [Bool], fours: String) {
        let binary = String(value, radix: 2), width = max(8, (binary.count + 7) / 8 * 8)
        let padded = Array(String(repeating: "0", count: width - binary.count) + binary)
        return (padded.map { $0 == "1" }, stride(from: 0, to: width, by: 4).map { String(padded[$0..<$0 + 4]) }.joined(separator: " "))
    }

    /// Both ends of something long; the whole of it is what's copied, and its bits are all drawn.
    private static func ends(_ fours: String) -> String { fours.count <= 29 ? fours : fours.prefix(9) + "… " + fours.suffix(9) }

    private static func card(_ value: UInt64, to: Int, from: Int, _ facts: LiveFacts) -> DrawnCard {
        let (all, fours) = bits(value), hex = "0x" + String(value, radix: 16, uppercase: true), octal = "0o" + String(value, radix: 8)
        let written = String(value, radix: to, uppercase: true)
        let title = to == 2 ? ends(fours) : to == 16 ? hex : to == 8 ? octal : written
        var others = [to == 10 ? nil : "\(value)", to == 16 ? nil : hex, to == 8 ? nil : octal, to == 2 || all.count > 16 ? nil : fours].compactMap { $0 }
        // Where it comes from: "7×64 + 5×8 + 5".
        let typed = digits(value, from)
        if to == 10, from != 2, from != 16, typed.count <= 4 {
            let places = typed.indices.map { i in Int(pow(Double(from), Double(typed.count - 1 - i))) }
            others = [zip(typed, places).filter { $0.0 > 0 }.map { $0.1 == 1 ? "\($0.0)" : "\($0.0)×\($0.1)" }.joined(separator: " + "), hex]
            if value == 0 { others = [hex] }
        }
        if ![2, 8, 10, 16].contains(to) { others.insert("base \(to)", at: 0) }
        // In binary, lit bulbs; in the others, a column of dots for each digit.
        let shown = to == 10 ? from : to
        let picture: DotField.Picture = shown == 2 || shown == 10 ? .bits(all) : .digits(digits(value, shown), base: shown)
        return DrawnCard(title, others.joined(separator: " · "), picture, .slate, copy: to == 2 ? written : title)
    }

    /// As a computer keeps it, in the fewest bytes it fits.
    private static func negative(_ size: UInt64, to: Int, _ facts: LiveFacts) -> DrawnCard? {
        guard size > 0, let width = [8, 16, 32, 64].first(where: { size <= UInt64(1) << UInt64($0 - 1) }) else { return nil }
        let value = width == 64 ? 0 &- size : (UInt64(1) << UInt64(width)) - size
        var kept = card(value, to: to, from: 10, facts)
        kept.detail = "−\(size) in \(width) bits, two’s complement" + (to == 2 ? " · 0x" + String(value, radix: 16, uppercase: true) : width <= 16 ? " · " + bits(value).fours : "")
        kept.picture = .bits(bits(value).all)
        return kept
    }

    // MARK: - Roman numerals

    private static let numerals: [(String, Int)] = [("M", 1000), ("CM", 900), ("D", 500), ("CD", 400), ("C", 100), ("XC", 90), ("L", 50), ("XL", 40), ("X", 10), ("IX", 9), ("V", 5), ("IV", 4), ("I", 1)]

    static func roman(_ n: Int) -> String {
        var left = n, out = ""
        for (letters, worth) in numerals { while left >= worth { out += letters; left -= worth } }
        return out
    }

    private static func roman(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        if let m = groups(#"^([\d,]{1,5}) (?:in|to|as|into) (?:roman|rom|roma)(?: n[a-z]*)?$"#, q) ?? groups(#"^roman numerals? (?:for|of) ([\d,]{1,5})$"#, q),
           let n = Int(m[0].filter { $0 != "," }), (1...3999).contains(n) {
            let written = roman(n)
            return DrawnCard(written, parts(n), Counting([Double(n)], locale: facts.locale)?.picture ?? .line(Double(n)), .slate, copy: written, key: Counting([Double(n)], locale: facts.locale)?.key)
        }
        guard let m = groups(#"^([ivxlcdm]{1,15}) (?:in|to|as|into|from roman(?: numerals)? to) (?:numbers?|digits|arabic|decimal)$"#, q) else { return nil }
        // Only as the Romans would: what it comes to, written out again, is what was typed.
        let worth: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000], each = m[0].compactMap { worth[$0] }
        let n = each.indices.reduce(0) { $0 + ($1 + 1 < each.count && each[$1] < each[$1 + 1] ? -each[$1] : each[$1]) }
        guard n > 0, roman(n).lowercased() == m[0], !(q.hasSuffix("decimal") && m[0].allSatisfy(\.isHexDigit)) else { return nil }
        let counted = Counting([Double(n)], locale: facts.locale)
        return DrawnCard("\(n)", parts(n), counted?.picture ?? .line(Double(n)), .slate, copy: "\(n)", key: counted?.key)
    }

    /// "MM 2,000 · XX 20 · VI 6".
    private static func parts(_ n: Int) -> String {
        [1000, 100, 10, 1].compactMap { place in
            let part = n / place % 10 * place
            return part == 0 ? nil : "\(roman(part)) \(part)"
        }.joined(separator: " · ")
    }
}
