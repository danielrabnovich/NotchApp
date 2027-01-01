import Foundation

/// A card's picture when it isn't dots: each kind of thing drawn as what it is (a colour fills the
/// card, a permission is a row of keys, a token is its three parts).
public enum Face: Equatable, Sendable, Codable {
    /// The card is the colour, with its tints and shades down the right, lightest first.
    case colour(UInt32, shades: [UInt32])
    case contrast(UInt32, on: UInt32)
    case gradient([UInt32], angle: Int)
    /// When something runs: the days it does (Sunday first), and the minutes of the day.
    /// `dates`: the days of the month instead, when it goes by those.
    case schedule(days: [Bool], dates: [Int], minutes: [Int], now: Int)
    /// A clock's digits on flaps.
    case flaps(String)
    /// An identifier, in the groups it's written in.
    case plate([String])
    case barcode([UInt8])
    /// A signed token: how long each of its three parts is, and how much of its life is gone.
    case token([Int], spent: Double?, claims: [CodeLine])
    case code([CodeLine], more: Int)
    /// Text, and where in it something was found.
    case marked([Span])
    case status(Int)
    /// An IPv4 address's 32 bits, and how many of them are the network's.
    case network(UInt32, prefix: Int)
    /// Nine permissions: owner, group, everyone; read, write, run.
    case keys(Int)
    /// What each bit of the text turned into.
    case turned([Pair])
    case frame(width: Int, height: Int)
    /// A timing curve's two handles.
    case curve(Double, Double, Double, Double)
    case glyph(String)
    case qr(String)
    /// A password, and how many bits of guessing it's worth.
    case secret(String, bits: Int)
    case page(String)
    /// Shares of the longest, each with a name and what it comes to.
    case bars([Bar])
    /// A word, in the dictionary; nil while it isn't one.
    case entry(Entry?)
    /// A month's page: the empty places before the 1st, and which weekday the week starts on (0 is Sunday).
    case month(blanks: Int, days: Int, today: Int?, first: Int)
    /// Nothing but its values.
    case list

    public struct Span: Equatable, Sendable, Codable {
        public var text: String, hit: Int?
        public init(_ text: String, hit: Int? = nil) { (self.text, self.hit) = (text, hit) }
    }
    public struct Pair: Equatable, Sendable, Codable {
        public var from: String, to: String
        public init(_ from: String, _ to: String) { (self.from, self.to) = (from, to) }
    }
    public struct Bar: Equatable, Sendable, Codable {
        public var name: String, value: String, share: Double, asked: Bool
        public init(_ name: String, _ value: String, _ share: Double, asked: Bool = false) { (self.name, self.value, self.share, self.asked) = (name, value, share, asked) }
    }

    /// Needs more than a line or two's height.
    var isTall: Bool {
        switch self {
        case .token, .code, .qr, .page, .entry, .month: true
        default: false
        }
    }
}

/// Something else the card knows, copied with a click.
public struct CardValue: Equatable, Sendable, Codable {
    public var name: String, text: String
    public init(_ name: String, _ text: String) { (self.name, self.text) = (name, text) }
}

/// A line of code, in pieces to colour.
public struct CodeLine: Equatable, Sendable, Codable {
    public enum Kind: Equatable, Sendable, Codable { case plain, key, text, number, word, mark }
    public enum Change: Equatable, Sendable, Codable { case added, removed }
    public struct Piece: Equatable, Sendable, Codable {
        public var text: String, kind: Kind
        public init(_ text: String, _ kind: Kind) { (self.text, self.kind) = (text, kind) }
    }
    public var number: Int?, pieces: [Piece], change: Change?
    public init(_ number: Int?, _ pieces: [Piece], change: Change? = nil) { (self.number, self.pieces, self.change) = (number, pieces, change) }

    /// JSON as it's laid out, coloured. Each line is its own: no string in it runs over the end.
    static func json(_ pretty: String, limit: Int) -> [CodeLine] {
        pretty.split(separator: "\n", omittingEmptySubsequences: false).prefix(limit).enumerated().map { i, line in
            CodeLine(i + 1, pieces(Array(line.prefix(160))))
        }
    }

    private static func pieces(_ c: [Character]) -> [Piece] {
        var out: [Piece] = [], i = 0
        while i < c.count {
            let start = i
            if c[i] == "\"" {
                i += 1
                while i < c.count, c[i] != "\"" { i += c[i] == "\\" ? 2 : 1 }
                i = min(i + 1, c.count)
                var next = i
                while next < c.count, c[next] == " " { next += 1 }
                out.append(Piece(String(c[start..<i]), next < c.count && c[next] == ":" ? .key : .text))
            } else if c[i].isNumber || c[i] == "-" {
                while i < c.count, c[i].isNumber || "+-.eE".contains(c[i]) { i += 1 }
                out.append(Piece(String(c[start..<i]), .number))
            } else if c[i].isLetter {
                while i < c.count, c[i].isLetter { i += 1 }
                out.append(Piece(String(c[start..<i]), .word))
            } else {
                while i < c.count, c[i] != "\"", c[i] != "-", !c[i].isNumber, !c[i].isLetter { i += 1 }
                out.append(Piece(String(c[start..<i]), .mark))
            }
        }
        return out
    }
}
