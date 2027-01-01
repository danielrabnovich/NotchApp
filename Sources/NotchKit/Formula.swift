import Foundation

/// "x^2 - 3", "2 sin(x)", "x e^-x": a formula of x, for drawing. Made for half-typed ones too.
public struct Formula: Equatable, Sendable {
    public let text: String
    private let root: Node

    private indirect enum Node: Equatable, Sendable {
        case x, number(Double)
        case add(Node, Node), subtract(Node, Node), times(Node, Node), over(Node, Node), power(Node, Node)
        case negative(Node), call(String, Node)
    }

    private static let functions: [String: @Sendable (Double) -> Double] = [
        "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) }, "sqrt": { $0.squareRoot() }, "abs": { abs($0) },
        "ln": { log($0) }, "log": { log10($0) }, "exp": { exp($0) }, "asin": { asin($0) }, "acos": { acos($0) }, "atan": { atan($0) },
    ]

    /// A whole formula, or the part of one that reads as a formula so far ("x^2 + s" is x^2).
    public init?(typing raw: String) {
        let s = raw.lowercased().filter { $0 != " " }
        guard s.count <= 60 else { return nil }
        for drop in 0...min(5, s.count) {
            let tail = String(s.suffix(drop))
            let unfinished = tail.allSatisfy { "+-*/^(.".contains($0) || $0.isLetter }
            let letters = tail.drop { !$0.isLetter }.prefix { $0.isLetter }
            guard unfinished else { return nil }
            guard letters.isEmpty || Self.functions.keys.contains(where: { $0.hasPrefix(letters) }) else { continue }
            var head = String(s.dropLast(drop))
            head += String(repeating: ")", count: max(0, head.filter { $0 == "(" }.count - head.filter { $0 == ")" }.count))
            var parser = Parser(head)
            if let node = parser.parse(), head.contains("x") {
                (text, root) = (head, node)
                return
            }
        }
        return nil
    }

    public static func == (a: Formula, b: Formula) -> Bool { a.root == b.root }

    public func callAsFunction(_ x: Double) -> Double { Self.value(root, x) }

    public var isPeriodic: Bool { ["sin", "cos", "tan"].contains { text.contains($0) } }

    private static func value(_ n: Node, _ x: Double) -> Double {
        switch n {
        case .x: x
        case .number(let v): v
        case let .add(a, b): value(a, x) + value(b, x)
        case let .subtract(a, b): value(a, x) - value(b, x)
        case let .times(a, b): value(a, x) * value(b, x)
        case let .over(a, b): value(a, x) / value(b, x)
        case let .power(a, b): pow(value(a, x), value(b, x))
        case .negative(let a): -value(a, x)
        case let .call(name, a): functions[name]?(value(a, x)) ?? .nan
        }
    }

    private struct Parser {
        let c: [Character]
        var i = 0
        var depth = 0
        init(_ s: String) { c = Array(s) }

        mutating func parse() -> Node? {
            guard let n = sum(), i == c.count else { return nil }
            return n
        }

        private func at(_ set: String) -> Bool { i < c.count && set.contains(c[i]) }

        private mutating func sum() -> Node? {
            guard var v = product() else { return nil }
            while at("+-") {
                let plus = c[i] == "+"
                i += 1
                guard let r = product() else { return nil }
                v = plus ? .add(v, r) : .subtract(v, r)
            }
            return v
        }

        private mutating func product() -> Node? {
            guard var v = sign() else { return nil }
            while i < c.count, !at("+-)") {
                let divide = at("/")
                if at("*/") { i += 1 } // otherwise side by side: "2x", "x sin x"
                guard let r = sign() else { return nil }
                v = divide ? .over(v, r) : .times(v, r)
            }
            return v
        }

        private mutating func sign() -> Node? {
            if at("-") { i += 1; return sign().map { .negative($0) } }
            guard let base = atom() else { return nil }
            guard at("^") else { return base }
            i += 1
            guard let exponent = sign() else { return nil }
            return .power(base, exponent)
        }

        private mutating func atom() -> Node? {
            guard i < c.count else { return nil }
            if c[i] == "(" {
                depth += 1
                guard depth < 20 else { return nil }
                i += 1
                guard let v = sum(), at(")") else { return nil }
                i += 1
                return v
            }
            if c[i].isNumber || c[i] == "." {
                let from = i
                while i < c.count, c[i].isNumber || c[i] == "." { i += 1 }
                return Double(String(c[from..<i])).map { .number($0) }
            }
            for name in Formula.functions.keys.sorted(by: { $0.count > $1.count }) where c[i...].starts(with: name) {
                i += name.count
                return atom().map { .call(name, $0) }
            }
            if c[i...].starts(with: "pi") { i += 2; return .number(.pi) }
            if c[i] == "π" { i += 1; return .number(.pi) }
            if c[i] == "x" { i += 1; return .x }
            if c[i] == "e" { i += 1; return .number(M_E) }
            return nil
        }
    }
}
