import Foundation

/// A number as dots that can be counted: up to 1,500 there's one for each. Past that (and for
/// fractions) big dots stand for the thousands, or the millions, and smaller ones for the next two
/// places, and the card says what they're worth.
public struct Counting: Equatable, Sendable {
    public let picture: DotField.Picture
    /// Nil when a dot is one.
    public let key: Key?

    /// What each size of dot is worth.
    public struct Key: Equatable, Sendable, Codable {
        public struct Dot: Equatable, Sendable, Codable {
            /// 0 for the biggest, then 1 and 2.
            public let size: Int
            /// As short as it goes: "1,000", "10K", "1M", "0.1".
            public let name: String
        }
        public let dots: [Dot]
        /// "dots of 1,000 and 100".
        public let words: String
    }

    public static let most = 1500

    /// What adds up to the answer, and what's taken off it at the end.
    public init?(_ parts: [Double], taken: Double = 0, below: Bool = false, locale: Locale = .current) {
        let all = parts.reduce(0, +)
        guard all > 0, all.isFinite, taken >= 0, taken <= all, parts.allSatisfy({ $0 >= 0 }) else { return nil }
        let whole = (parts + [taken]).allSatisfy { $0 == $0.rounded() }
        if whole, all <= Double(Self.most) {
            picture = .count(parts.map { Int($0) }, taken: Int(taken), below: below)
            key = nil
            return
        }
        // What's left, then what went.
        var shown = parts
        if taken > 0 { shown = [all - taken, taken] }
        // Three places, from the biggest part's first: rounding 999.6 up moves them all along one.
        let most = shown.max() ?? all
        var top = Int(log10(most).rounded(.down))
        func counts(_ top: Int) -> [Int] { shown.map { part in Int((part / pow(10, Double(top - 2))).rounded()) } }
        if (counts(top).max() ?? 0) >= 1000 { top += 1 }
        let found = counts(top)
        picture = .places(found, taken: taken > 0, below: below)
        let used = [(100, top), (10, top - 1), (1, top - 2)].filter { worth, _ in found.contains { worth == 100 ? $0 >= 100 : $0 / worth % 10 > 0 } }
        let names = used.map { Self.name($0.1, locale: locale) }
        guard let last = names.last else { return nil }
        key = Key(dots: used.map { worth, place in Key.Dot(size: worth == 100 ? 0 : worth == 10 ? 1 : 2, name: Self.short(place, locale: locale)) },
                  words: "dots of " + (names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last))
    }

    static func short(_ place: Int, locale: Locale) -> String {
        for (letter, zeros) in [("T", 12), ("B", 9), ("M", 6), ("K", 4)] where place >= zeros && place <= 14 {
            return "\(Int(pow(10, Double(place - (zeros == 4 ? 3 : zeros)))))\(letter)"
        }
        return name(place, locale: locale)
    }

    /// 1,000, 10 million, 0.1, 10³⁰.
    static func name(_ place: Int, locale: Locale) -> String {
        if place < -4 || place > 14 { return "10" + Sum.raised(String(place)) }
        if place < 0 { return pow(10, Double(place)).formatted(.number.locale(locale).precision(.fractionLength(-place))) }
        for (name, zeros) in [("trillion", 12), ("billion", 9), ("million", 6)] where place >= zeros {
            return "\(Int(pow(10, Double(place - zeros)))) \(name)"
        }
        return Int(pow(10, Double(place))).formatted(.number.locale(locale))
    }
}
