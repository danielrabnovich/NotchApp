import CryptoKit
import Foundation

/// What developers look up all day, worked out as it's typed or pasted: tokens, hashes, schedules,
/// permissions, colours. All of it on this Mac, by plain rules. Each says what it is before it's
/// read as one ("chmod 755", "sha256 hello"), or can't be anything else (a UUID, a JWT).
public enum DevCards {
    public static func read(_ text: String, _ facts: LiveFacts) -> DrawnCard? {
        guard text.utf8.count <= 200_000 else { return nil }
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = raw.first else { return nil }
        if let card = token(raw, facts) ?? json(raw, first, facts) { return card }
        guard raw.count <= 2000 else { return nil }
        let q = raw.lowercased()
        if let card = hash(raw, q, facts) ?? encoded(raw, q) ?? pattern(raw, q, facts) { return card }
        if let card = cases(raw, q) ?? qr(raw, q) { return card }
        guard raw.count <= 120, !raw.contains(where: \.isNewline) else { return nil }
        if let card = uuid(q, facts) ?? time(raw, q, facts) ?? schedule(q, facts) { return card }
        if let card = status(q) ?? network(q, facts) ?? modes(q) { return card }
        if let card = contrast(q) ?? gradient(q) ?? transfer(raw, q, facts) { return card }
        if let card = frame(q, facts) ?? curve(q) ?? glyph(raw, q) { return card }
        return password(q, facts) ?? words(q, facts) ?? difference(q, facts)
    }

    private static func groups(_ pattern: String, _ s: String) -> [String]? { DrawnCards.groups(pattern, s) }
    private static func count(_ n: Int, _ one: String, _ facts: LiveFacts) -> String { "\(n.formatted(.number.locale(facts.locale))) \(one)\(n == 1 ? "" : "s")" }
    private static func short(_ s: String, _ n: Int = 28) -> String { s.count > n ? s.prefix(n - 1) + "…" : s }

    // MARK: - Tokens

    /// A JWT, pasted or on the clipboard: what it says and whether it's run out. Its signature can't
    /// be checked without the key, and the card says so.
    private static func token(_ raw: String, _ facts: LiveFacts) -> DrawnCard? {
        let q = raw.count < 40 ? raw.lowercased() : ""
        var said = raw
        if ["jwt", "decode jwt", "jwt decode", "read jwt"].contains(q) {
            guard let copied = facts.clipboard(), copied.utf8.count < 20_000, parts(copied) != nil else {
                return DrawnCard("Paste a token", "Or copy one and type “jwt”", .token([20, 60, 25], spent: nil, claims: []), .violet)
            }
            said = copied
        }
        guard let (head, body, sizes) = parts(said) else { return nil }
        func date(_ key: String) -> Date? { (body[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } }
        let ends = date("exp"), began = date("iat") ?? date("nbf")
        let title: String = if let ends {
            ends > facts.now ? "Good for \(span(ends.timeIntervalSince(facts.now)))" : "Expired \(span(facts.now.timeIntervalSince(ends))) ago"
        } else { "Never expires" }
        let spent = ends.flatMap { end in began.map { min(1, max(0, facts.now.timeIntervalSince($0) / max(1, end.timeIntervalSince($0)))) } }
        let pretty = pretty(body) ?? "{}"
        var card = DrawnCard(title, "\(head["alg"] as? String ?? "No algorithm") · signature not checked",
                             .token(sizes, spent: spent, claims: CodeLine.json(pretty, limit: 24)), ends.map { $0 > facts.now } == false ? .red : .violet, copy: pretty)
        card.secret = true
        return card
    }

    private static func parts(_ s: String) -> ([String: Any], [String: Any], [Int])? {
        guard s.contains("eyJ"), let m = groups(#"^\s*(?:[Bb]earer )?(eyJ[\w-]+)\.([\w-]+)\.([\w-]*)\s*$"#, s) else { return nil }
        func object(_ part: String) -> [String: Any]? { data(part).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        guard let head = object(m[0]), let body = object(m[1]) else { return nil }
        return (head, body, m.map(\.count))
    }

    /// Base64, in either alphabet, with or without its equals signs.
    private static func data(_ s: String) -> Data? {
        var s = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").filter { !$0.isWhitespace && $0 != "=" }
        guard s.count % 4 != 1 else { return nil }
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        return Data(base64Encoded: s)
    }

    /// "3 days", "2 h 10 min".
    static func span(_ seconds: Double) -> String {
        let s = Int(min(seconds, 1e11))
        func some(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
        switch s {
        case ..<60: return "\(s) s"
        case ..<3600: return s % 60 == 0 || s >= 600 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s"
        case ..<86_400: return s / 60 % 60 == 0 ? "\(s / 3600) h" : "\(s / 3600) h \(s / 60 % 60) min"
        case ..<(86_400 * 60): return some(s / 86_400, "day")
        case ..<(86_400 * 730): return some(s / (86_400 * 30), "month")
        default: return some(s / 31_557_600, "year")
        }
    }

    // MARK: - JSON

    private static func json(_ raw: String, _ first: Character, _ facts: LiveFacts) -> DrawnCard? {
        var said = raw
        if raw.count < 20, ["json", "check json", "json viewer", "view json", "validate json"].contains(raw.lowercased()) {
            guard let copied = facts.clipboard()?.trimmingCharacters(in: .whitespacesAndNewlines), copied.utf8.count <= 200_000, copied.first == "{" || copied.first == "[" else {
                return DrawnCard("Paste some JSON", "Or copy it and type “json”", .code(CodeLine.json("{\n  \"like\": [\"this\", 1, true]\n}", limit: 3), more: 0), .slate)
            }
            said = copied
        } else if first != "{" && first != "[" { return nil }
        do {
            let value = try JSONSerialization.jsonObject(with: Data(said.utf8))
            guard let pretty = pretty(value), said.count > 4 else { return nil }
            let lines = pretty.utf8.reduce(1) { $0 + ($1 == 10 ? 1 : 0) }
            let (keys, depth) = shape(value)
            let title = (value as? [Any]).map { count($0.count, "item", facts) } ?? count((value as? [String: Any])?.count ?? 0, "key", facts)
            let detail = [keys > ((value as? [String: Any])?.count ?? 0) ? "\(count(keys, "key", facts)) in all" : nil, depth > 1 ? "\(depth) deep" : nil, size(said.utf8.count)]
            return DrawnCard(title, detail.compactMap { $0 }.joined(separator: " · "), .code(CodeLine.json(pretty, limit: 40), more: max(0, lines - 40)), .slate, copy: pretty)
        } catch {
            // Only once it's plainly meant to be: a brace on its own is somebody starting to type.
            guard said.count > 8, said.contains("\""), said.contains(":") || first == "[" else { return nil }
            let why = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
            let at = groups(#"around line (\d+), column (\d+)"#, why)
            let line = at.flatMap { Int($0[0]) } ?? 1
            let what = why.replacingOccurrences(of: #" ?around line.*$"#, with: "", options: .regularExpression)
            let typed = said.split(separator: "\n", omittingEmptySubsequences: false)
            let from = max(0, min(line - 3, typed.count - 5))
            let shown = typed.dropFirst(from).prefix(24).enumerated().map { i, text in
                CodeLine(from + i + 1, [.init(String(text.prefix(160)), .plain)], change: from + i + 1 == line ? .removed : nil)
            }
            return DrawnCard("Not quite JSON", "\(what.isEmpty ? "Something’s missing" : short(what, 60)) · line \(line)", .code(shown, more: 0), .red)
        }
    }

    private static func pretty(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        // Foundation writes `"a" : 1`. Only outside strings: a key's closing quote is the one before " : ".
        return String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard let m = groups(#"^(\s*"(?:[^"\\]|\\.)*") : (.*)$"#, String(line)) else { return String(line) }
            return m[0] + ": " + m[1]
        }.joined(separator: "\n")
    }

    private static func shape(_ value: Any) -> (keys: Int, depth: Int) {
        let inside: [Any]
        var keys = 0
        if let d = value as? [String: Any] { (inside, keys) = (Array(d.values), d.count) } else if let a = value as? [Any] { inside = a } else { return (0, 0) }
        var deepest = 0
        for v in inside {
            let (k, d) = shape(v)
            keys += k
            deepest = max(deepest, d)
        }
        return (keys, deepest + 1)
    }

    private static func size(_ bytes: Int) -> String {
        bytes < 1000 ? "\(bytes) bytes" : bytes < 1_000_000 ? String(format: "%.1f KB", Double(bytes) / 1000) : String(format: "%.1f MB", Double(bytes) / 1e6)
    }

    // MARK: - Hashes

    private static func hash(_ raw: String, _ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(md5|sha-?1|sha-?256|sha-?384|sha-?512|hash)(?:( hash)?(?: of)?(?:\s+([\s\S]+))?)$"#, q) else { return nil }
        let kind = m[0] == "hash" ? "sha256" : m[0].replacingOccurrences(of: "-", with: "")
        let name = kind == "md5" ? "MD5" : "SHA-" + kind.dropFirst(3)
        var said = m[2].isEmpty ? "" : String(raw.suffix(m[2].count)), whose = "“\(short(said))”"
        if said.isEmpty {
            guard m[0] != "hash" else { return nil }
            guard let copied = facts.clipboard(), !copied.isEmpty else { return DrawnCard(name, "Of what?", .barcode([]), .teal) }
            (said, whose) = (copied, "what’s copied")
        }
        let data = Data(said.utf8)
        func bytes(_ kind: String) -> [UInt8] {
            switch kind {
            case "md5": Array(Insecure.MD5.hash(data: data))
            case "sha1": Array(Insecure.SHA1.hash(data: data))
            case "sha384": Array(SHA384.hash(data: data))
            case "sha512": Array(SHA512.hash(data: data))
            default: Array(SHA256.hash(data: data))
            }
        }
        func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
        let all = bytes(kind), text = hex(all)
        return DrawnCard(text.prefix(8) + "…" + text.suffix(8), "\(name) of \(whose)", .barcode(all), .teal, copy: text)
    }

    // MARK: - Encodings

    private static func encoded(_ raw: String, _ q: String) -> DrawnCard? {
        // "base64", "url encode" on their own are commands, for the clipboard.
        if let m = groups(#"^(?:base64|b64)(?: (encode|decode))?(?: of)?\s+([\s\S]+)$"#, q) ?? groups(#"^(encode|decode|un)(?: as| from)? ?base64\s+([\s\S]+)$"#, q) {
            guard !["encode", "decode", "encode ", "to", "of"].contains(m[1]) else { return nil }
            let said = String(raw.suffix(m[1].count))
            let undo = m[0] == "decode" || m[0] == "un" || m[0].isEmpty && said.hasSuffix("=") && said.count % 4 == 0
            return undo ? unbase64(said) : base64(said)
        }
        if let m = groups(#"^([\s\S]+?) (?:in|to|as) base64$"#, q) { return base64(String(raw.prefix(m[0].count))) }
        if let m = groups(#"^(?:url|percent)[ -]?(encode|decode)\s+([\s\S]+)$"#, q) {
            let said = String(raw.suffix(m[1].count))
            if m[0] == "decode" {
                guard let out = said.removingPercentEncoding else { return DrawnCard("Not a URL’s encoding", "“\(short(said))”", .turned([]), .red) }
                return DrawnCard(out, "From \(short(said, 60))", .turned(escapes(out, url)), .sky, copy: out)
            }
            let out = said.map(url).joined()
            return DrawnCard(out, "“\(short(said, 60))”, safe in a URL", .turned(escapes(said, url)), .sky, copy: out)
        }
        if let m = groups(#"^(?:html|xml)[ -]?(?:encode|escape)\s+([\s\S]+)$"#, q) {
            let said = String(raw.suffix(m[0].count)), out = said.map(html).joined()
            return DrawnCard(out, "“\(short(said, 60))”, safe in HTML", .turned(escapes(said, html)), .sky, copy: out)
        }
        return nil
    }

    private static func base64(_ said: String) -> DrawnCard {
        let out = Data(said.utf8).base64EncodedString()
        return DrawnCard(out, "Base64 of “\(short(said))”", .turned(threes(Array(said.utf8), out)), .sky, copy: out)
    }

    private static func unbase64(_ said: String) -> DrawnCard? {
        guard let data = data(said), !data.isEmpty else { return DrawnCard("Not Base64", "“\(short(said))”", .turned([]), .red) }
        guard let out = String(data: data, encoding: .utf8) else {
            return DrawnCard(count(data.count, "byte", LiveFacts()), "Not text: \(data.prefix(12).map { String(format: "%02x", $0) }.joined(separator: " "))\(data.count > 12 ? "…" : "")", .barcode(Array(data.prefix(32))), .sky)
        }
        return DrawnCard(out, "From Base64", .turned(threes(Array(data), data.base64EncodedString()).map { .init($0.to, $0.from) }), .sky, copy: out)
    }

    /// Each three bytes become four letters: the first few, side by side.
    private static func threes(_ bytes: [UInt8], _ out: String) -> [Face.Pair] {
        let out = Array(out)
        return stride(from: 0, to: min(bytes.count, 15), by: 3).map { i in
            // Half of an é isn't a letter.
            let some = bytes[i..<min(i + 3, bytes.count)], from = String(bytes: some, encoding: .utf8) ?? some.map { String(format: "%02x", $0) }.joined(separator: " ")
            return Face.Pair(from.replacingOccurrences(of: " ", with: "␣").replacingOccurrences(of: "\n", with: "⏎"), String(out[(i / 3 * 4)..<min(i / 3 * 4 + 4, out.count)]))
        }
    }

    private static func escapes(_ said: String, _ turn: (Character) -> String) -> [Face.Pair] {
        var seen = Set<Character>()
        return said.filter { turn($0) != String($0) && seen.insert($0).inserted }.prefix(5).map { .init($0 == " " ? "␣" : $0 == "\n" ? "⏎" : String($0), turn($0)) }
    }

    private static func url(_ c: Character) -> String {
        c.isASCII && (c.isLetter || c.isNumber || "-._~".contains(c)) ? String(c) : String(c).utf8.map { String(format: "%%%02X", $0) }.joined()
    }

    private static func html(_ c: Character) -> String { ["&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"][c] ?? String(c) }

    // MARK: - Patterns

    /// "regex \d+ in order 66", or the pattern alone against what's copied.
    private static func pattern(_ raw: String, _ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:regex|regexp) +([\s\S]+)$"#, q), !["tester", "test", "for", "to", "that", "help", "cheat"].contains(where: { m[0] == $0 || m[0].hasPrefix($0 + " ") }) else { return nil }
        let rest = String(raw.suffix(m[0].count))
        var find = rest, text: String?
        if let r = rest.range(of: " in ") ?? rest.range(of: " on ") { (find, text) = (String(rest[..<r.lowerBound]), String(rest[r.upperBound...])) }
        var options: NSRegularExpression.Options = []
        if let slashed = groups(#"^/([\s\S]+)/([gimsuy]*)$"#, find) {
            find = slashed[0]
            if slashed[1].contains("i") { options.insert(.caseInsensitive) }
            if slashed[1].contains("m") { options.insert(.anchorsMatchLines) }
            if slashed[1].contains("s") { options.insert(.dotMatchesLineSeparators) }
        }
        guard let re = try? NSRegularExpression(pattern: find, options: options) else {
            return DrawnCard("Not finished", "\(short(find, 50)) isn’t a pattern yet", .marked([.init(text ?? "")]), .plum)
        }
        let copied = text == nil
        guard let text = (text ?? facts.clipboard()).map({ String($0.prefix(5000)) }), !text.isEmpty else {
            return DrawnCard("In what?", "“regex \(short(find, 24)) in some text”, or copy the text", .marked([]), .plum)
        }
        var hits: [NSRange] = [], captured = re.numberOfCaptureGroups, slow = false
        // A pattern can take for ever on the wrong text ("(a+)+b"): it gets a moment, then it's said.
        let until = Date().addingTimeInterval(0.03)
        re.enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            if let match, match.range.length > 0 { hits.append(match.range) }
            if Date() > until || hits.count >= 500 { slow = hits.count < 500; stop.pointee = true }
        }
        if slow, hits.isEmpty { return DrawnCard("Too slow", "This pattern goes back over the text again and again", .marked([.init(text)]), .red) }
        var spans: [Face.Span] = [], at = text.startIndex
        for (i, range) in hits.enumerated() {
            guard let r = Range(range, in: text), r.lowerBound >= at else { continue }
            if r.lowerBound > at { spans.append(.init(String(text[at..<r.lowerBound]))) }
            spans.append(.init(String(text[r]), hit: i))
            at = r.upperBound
        }
        if at < text.endIndex { spans.append(.init(String(text[at...]))) }
        captured = hits.isEmpty ? 0 : captured
        let found = hits.compactMap { Range($0, in: text).map { String(text[$0]) } }
        let detail = [found.first.map { "First: \(short($0, 24))" } ?? "Nothing in \(copied ? "what’s copied" : "that") fits", captured > 0 ? count(captured, "group", facts) : nil, copied && !found.isEmpty ? "in what’s copied" : nil]
        return DrawnCard(found.isEmpty ? "No matches" : count(found.count, "match", facts).replacingOccurrences(of: "matchs", with: "matches"), detail.compactMap { $0 }.joined(separator: " · "),
                         .marked(shown(spans)), .plum, copy: found.isEmpty ? nil : found.joined(separator: "\n"))
    }

    /// As much as the card has room for, from a little before the first find.
    private static func shown(_ spans: [Face.Span]) -> [Face.Span] {
        var spans = spans, left = 220
        if spans.count > 1, spans[0].hit == nil, spans[0].text.count > 40 { spans[0].text = "…" + spans[0].text.suffix(30) }
        var out: [Face.Span] = []
        for s in spans where left > 0 {
            out.append(.init(String(s.text.prefix(left)).replacingOccurrences(of: "\n", with: "⏎"), hit: s.hit))
            left -= s.text.count
        }
        return out
    }

    // MARK: - Names

    private static let styles: [(key: String, name: String)] = [("camel", "camelCase"), ("pascal", "PascalCase"), ("snake", "snake_case"), ("kebab", "kebab-case"), ("constant", "CONSTANT_CASE"), ("title", "Title Case")]

    private static func cases(_ raw: String, _ q: String) -> DrawnCard? {
        let named = "(camel|pascal|snake|kebab|constant|title)[ _-]?case"
        var key = "", said = ""
        if let m = groups("^\(named)(?: of| for)? ([\\s\\S]+)$", q) { (key, said) = (m[0], String(raw.suffix(m[1].count))) }
        else if let m = groups("^([\\s\\S]+?) (?:in|to|as|into) \(named)$", q) { (key, said) = (m[1], String(raw.prefix(m[0].count))) }
        guard !key.isEmpty, said.count <= 120 else { return nil }
        // "userID2 name": a capital after a small letter starts a word, and so does one before a small letter.
        let spaced = said.replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"([A-Z]+)([A-Z][a-z])"#, with: "$1 $2", options: .regularExpression)
        let words = spaced.split { !$0.isLetter && !$0.isNumber }.map { $0.lowercased() }
        guard !words.isEmpty else { return nil }
        func made(_ key: String) -> String {
            switch key {
            case "camel": words[0] + words.dropFirst().map(\.capitalized).joined()
            case "pascal": words.map(\.capitalized).joined()
            case "snake": words.joined(separator: "_")
            case "kebab": words.joined(separator: "-")
            case "constant": words.joined(separator: "_").uppercased()
            default: words.map(\.capitalized).joined(separator: " ")
            }
        }
        let style = styles.first { $0.key == key }?.name ?? ""
        return DrawnCard(made(key), style, .list, .neutral, copy: made(key), values: styles.filter { $0.key != key }.map { CardValue($0.name, made($0.key)) })
    }

    // MARK: - QR codes

    private static func qr(_ raw: String, _ q: String) -> DrawnCard? {
        guard let m = groups(#"^(?:make a |make |create a |create )?qr(?: ?code)?( for| of| with)?[: ]+([\s\S]+)$"#, q) else { return nil }
        let said = String(raw.suffix(m[1].count)).trimmingCharacters(in: .whitespaces)
        // "qr code scanner" is a search; "qr example.com" isn't.
        guard said.utf8.count <= 1200, !["for", "of", "with", "code"].contains(said), !m[0].isEmpty || said.contains("://") || said.contains(".") || said.hasPrefix("WIFI:") else { return nil }
        let host = URL(string: said).flatMap { $0.scheme == nil ? nil : $0.host() }
        return DrawnCard(host ?? short(said, 30), "Return copies the picture · \(count(said.count, "character", LiveFacts()))", .qr(said), .neutral, copy: said)
    }

    // MARK: - Identifiers

    private static func uuid(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        if let m = groups(#"^\{?([0-9a-f]{8})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{12})\}?$"#, q) {
            let version = m[2].first?.hexDigitValue ?? 0
            let what: String
            switch version {
            case 7:
                let made = Date(timeIntervalSince1970: Double(UInt64(m[0] + m[1], radix: 16) ?? 0) / 1000)
                what = "Version 7 · made \(day(made, facts)) at \(facts.time(made))"
            case 1:
                let ticks = UInt64(m[2].dropFirst() + m[1] + m[0], radix: 16) ?? 0
                let made = Date(timeIntervalSince1970: Double(ticks) / 1e7 - 12_219_292_800)
                what = "Version 1 · made \(day(made, facts)) at \(facts.time(made))"
            case 4: what = "Version 4 · random"
            case 3, 5: what = "Version \(version) · from a name"
            case 0 where m.joined().allSatisfy({ $0 == "0" }): what = "The nil UUID"
            default: what = version > 0 && version < 9 ? "Version \(version)" : "Not a standard version"
            }
            return DrawnCard(m.joined(separator: "-"), what, .plate(m), .slate, copy: m.joined(separator: "-").uppercased(),
                             values: [CardValue("No dashes", m.joined())])
        }
        guard let m = groups(#"^(?:new |random |generate (?:a )?)?(?:uuid|guid)(?: ?v?([47]))?$"#, q), facts.random.count >= 16 else { return nil }
        var b = Array(facts.random.prefix(16))
        let seven = m[0] == "7"
        if seven {
            let ms = UInt64(facts.now.timeIntervalSince1970 * 1000)
            for i in 0..<6 { b[i] = UInt8(truncatingIfNeeded: ms >> UInt64(40 - i * 8)) }
        }
        b[6] = b[6] & 0x0F | (seven ? 0x70 : 0x40)
        b[8] = b[8] & 0x3F | 0x80
        let hex = b.map { String(format: "%02x", $0) }.joined(), cuts = [0, 8, 12, 16, 20, 32]
        let parts = (0..<5).map { String(Array(hex)[cuts[$0]..<cuts[$0 + 1]]) }, whole = parts.joined(separator: "-")
        var card = DrawnCard(whole, seven ? "Version 7 · sorts by when it was made" : "Version 4 · random", .plate(parts), .slate, copy: whole,
                             values: [CardValue("Capitals", whole.uppercased()), CardValue("No dashes", hex)])
        card.made = true
        return card
    }

    private static func day(_ date: Date, _ facts: LiveFacts) -> String {
        date.formatted(Date.FormatStyle(locale: facts.locale, timeZone: facts.home).month(.abbreviated).day().year())
    }

    // MARK: - Timestamps

    private static func time(_ raw: String, _ q: String, _ facts: LiveFacts) -> DrawnCard? {
        var at: Date?, typed = false
        if ["unix", "unix time", "unix timestamp", "epoch", "epoch time", "timestamp", "current timestamp", "now in unix", "now in epoch", "unix now", "iso date", "iso 8601"].contains(q) {
            at = facts.now
        } else if let m = groups(#"^(?:(?:unix|epoch|timestamp|unix time|unix timestamp|epoch time) )(-?\d{1,16})(?: to date| in date)?$"#, q) ?? groups(#"^(\d{10}|\d{13})$"#, q), let n = Double(m[0]) {
            // Seconds, or milliseconds and finer by how many digits there are.
            let digits = m[0].filter(\.isNumber).count, seconds = digits >= 15 ? n / 1e6 : digits >= 12 ? n / 1e3 : n
            // A bare number is one only when it lands in our time: from 2,000,000,000 (in 2033) they’re New York phone numbers.
            guard q.first?.isLetter == true || (946_684_800..<2_000_000_000).contains(seconds) else { return nil }
            (at, typed) = (Date(timeIntervalSince1970: seconds), true)
        } else if let m = groups(#"^(\d{4}-\d{2}-\d{2}t\d{2}:\d{2}:\d{2})(\.\d+)?(z|[+-]\d{2}:?\d{2})$"#, q) {
            at = ISO8601DateFormatter().date(from: (m[0] + m[2]).uppercased())
        }
        guard let at, abs(at.timeIntervalSince1970) < 2e11 else { return nil }
        func clock(_ zone: TimeZone) -> String {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            let p = c.dateComponents([.hour, .minute, .second], from: at)
            return String(format: "%02d:%02d:%02d", p.hour ?? 0, p.minute ?? 0, p.second ?? 0)
        }
        let unix = String(Int(at.timeIntervalSince1970.rounded(.down))), iso = at.formatted(.iso8601)
        let away = at.timeIntervalSince(facts.now)
        let when = abs(away) < 1 ? "now" : away > 0 ? "in \(span(away))" : "\(span(-away)) ago"
        let date = at.formatted(Date.FormatStyle(locale: facts.locale, timeZone: facts.home).weekday(.abbreviated).month(.abbreviated).day().year())
        return DrawnCard(typed ? date : unix, typed ? when : "Seconds since 1970 · \(date)", .flaps(clock(facts.home)), .amber, copy: typed ? iso : unix,
                         values: [CardValue("UTC", clock(.gmt)), CardValue("ISO", iso), typed ? CardValue("Unix", unix) : CardValue("ms", String(Int(at.timeIntervalSince1970 * 1000)))])
    }

    // MARK: - Schedules

    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    private static func schedule(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        let short = ["@hourly": "0 * * * *", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@weekly": "0 0 * * 0", "@monthly": "0 0 1 * *", "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *"]
        if let said = groups(#"^cron (?:for )?((?:every|daily|hourly|weekdays|weekends|at ).*)$"#, q)?[0] ?? groups(#"^(every .+) (?:in|as|to) (?:a )?cron$"#, q)?[0] {
            guard let made = written(said), var card = cron(made, facts) else { return DrawnCard("When?", "“cron every weekday at 9am”", .schedule(days: [], dates: [], minutes: [], now: 0), .green) }
            // The words were typed, so the fields are what's wanted.
            (card.detail, card.title, card.copy) = ("\(card.title), \(card.detail)", made, made)
            return card
        }
        if q == "cron" || q == "crontab" { return DrawnCard("When?", "“0 9 * * 1-5”, or “cron every weekday at 9am”", .schedule(days: [], dates: [], minutes: [], now: 0), .green) }
        let asked = q.hasPrefix("cron ") ? String(q.dropFirst(5)) : q
        let line = short[asked] ?? asked
        guard line.split(separator: " ").count == 5, asked != q || line.contains("*") else { return nil }
        return cron(line, facts)
    }

    /// The fields for "every weekday at 9am", "every 15 minutes", "every monday and friday at 17:30".
    private static func written(_ said: String) -> String? {
        if let m = groups(#"^every (?:(\d+) )?minutes?$"#, said) { return m[0].isEmpty || m[0] == "1" ? "* * * * *" : Int(m[0]).flatMap { (2...59).contains($0) ? "*/\($0) * * * *" : nil } }
        if let m = groups(#"^(?:hourly|every (?:(\d+) )?hours?)$"#, said) { return m[0].isEmpty || m[0] == "1" ? "0 * * * *" : Int(m[0]).flatMap { (2...23).contains($0) ? "0 */\($0) * * *" : nil } }
        guard let m = groups(#"^(.*?)(?: ?at (.+))?$"#, said) else { return nil }
        let at = m[1].isEmpty ? 0 : DrawnCards.clockTime(m[1], loose: true)
        guard let at else { return nil }
        let when = "\(at % 60) \(at / 60) * * "
        switch m[0] {
        case "every day", "daily", "": return when + "*"
        case "every weekday", "weekdays": return when + "1-5"
        case "every weekend", "weekends": return when + "0,6"
        case "every month": return "\(at % 60) \(at / 60) 1 * *"
        default:
            guard m[0].hasPrefix("every ") else { return nil }
            let names = m[0].dropFirst(6).replacingOccurrences(of: " and ", with: ",").split { $0 == "," || $0 == " " }
            let days = names.compactMap { name in weekdays.firstIndex { name.hasPrefix($0) && "\(name)".count >= 3 } }
            return days.count == names.count && !days.isEmpty ? when + days.map(String.init).joined(separator: ",") : nil
        }
    }

    private static func field(_ s: Substring, _ low: Int, _ high: Int, names: [String] = [], from: Int = 0) -> Set<Int>? {
        var out = Set<Int>()
        func number(_ s: Substring) -> Int? { Int(s) ?? names.firstIndex(of: String(s)).map { $0 + from } }
        for part in s.split(separator: ",", omittingEmptySubsequences: false) {
            let halves = part.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(halves.count), let step = halves.count == 2 ? Int(halves[1]) : 1, step > 0 else { return nil }
            var range = low...high
            if halves[0] != "*" {
                let ends = halves[0].split(separator: "-", omittingEmptySubsequences: false)
                guard (1...2).contains(ends.count), let a = number(ends[0]), let b = ends.count == 2 ? number(ends[1]) : halves.count == 2 ? high : a, a >= low, b <= high, a <= b else { return nil }
                range = a...b
            }
            out.formUnion(stride(from: range.lowerBound, through: range.upperBound, by: step))
        }
        return out
    }

    private static func cron(_ line: String, _ facts: LiveFacts) -> DrawnCard? {
        let f = line.split(separator: " ")
        guard f.count == 5, let minutes = field(f[0], 0, 59), let hours = field(f[1], 0, 23), let dates = field(f[2], 1, 31), let months = field(f[3], 1, 12, names: months, from: 1),
              let named = field(f[4], 0, 7, names: weekdays) else { return nil }
        let days = Set(named.map { $0 % 7 })
        // Either will do when both are given; that's how cron reads them.
        let either = !f[2].hasPrefix("*") && !f[4].hasPrefix("*")
        let all = hours.sorted().flatMap { h in minutes.sorted().map { h * 60 + $0 } }
        let c = facts.calendar
        func runs(_ day: Date) -> Bool {
            let p = c.dateComponents([.month, .day, .weekday], from: day)
            guard let month = p.month, let date = p.day, let weekday = p.weekday, months.contains(month) else { return false }
            return either ? dates.contains(date) || days.contains(weekday - 1) : dates.contains(date) && days.contains(weekday - 1)
        }
        var next: Date?, day = c.startOfDay(for: facts.now)
        // Four years and a bit finds a 29 February.
        for _ in 0..<1500 where next == nil {
            if runs(day) {
                let from = c.isDate(day, inSameDayAs: facts.now) ? c.component(.hour, from: facts.now) * 60 + c.component(.minute, from: facts.now) : -1
                next = all.first { $0 > from }.flatMap { c.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: day) }
            }
            day = c.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        }
        func clock(_ m: Int) -> String { c.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: facts.now).map { facts.time($0) } ?? "" }
        let often: String
        if let step = groups(#"^\*/(\d+)$"#, String(f[0]))?[0], hours.count == 24 { often = "Every \(step) minutes" }
        else if f[0] == "*", hours.count == 24 { often = "Every minute" }
        else if minutes.count == 1, hours.count == 24 { often = all[0] == 0 ? "Every hour" : "Hourly at :\(String(format: "%02d", all[0]))" }
        else if minutes.count == 1, let step = groups(#"^\*/(\d+)$"#, String(f[1]))?[0] { often = "Every \(step) hours" }
        else if all.count <= 2 { often = all.map(clock).joined(separator: " and ") }
        else { often = "\(all.count) times a day" }
        func many(_ set: Set<Int>, _ names: [String]) -> String {
            let s = set.sorted()
            if s.count > 2, s[s.count - 1] - s[0] == s.count - 1 { return "\(names[s[0]]) to \(names[s[s.count - 1]])" }
            return s.map { names[$0] }.joined(separator: s.count == 2 ? " and " : ", ")
        }
        let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"], monthNames = ["", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        var on: [String] = []
        if !f[2].hasPrefix("*") || dates.count < 31 { on.append(dates.count <= 3 ? "on day \(dates.sorted().map(String.init).joined(separator: ", "))" : "\(dates.count) days a month") }
        if days.count < 7 { on.append((either ? "or " : "") + many(days, dayNames)) }
        if months.count < 12 { on.append("in \(many(months, monthNames))") }
        if on.isEmpty { on.append(all.count <= 2 ? "every day" : "") }
        let soon = next.map { "next \($0.timeIntervalSince(facts.now) < 86_400 * 6 ? (c.isDate($0, inSameDayAs: facts.now) ? "" : $0.formatted(Date.FormatStyle(locale: facts.locale, timeZone: facts.home).weekday(.abbreviated)) + " ") + facts.time($0) : day_($0, facts))" } ?? "never runs"
        let lit = (0..<7).map { either || dates.count < 31 ? days.contains($0) && days.count < 7 : days.contains($0) }
        let now = c.component(.hour, from: facts.now) * 60 + c.component(.minute, from: facts.now)
        let words = ([on.joined(separator: ", ")] + [soon]).filter { !$0.isEmpty }.joined(separator: " · ")
        return DrawnCard(often, words.prefix(1).uppercased() + words.dropFirst(), .schedule(days: lit, dates: dates.count < 31 ? dates.sorted() : [], minutes: all.count > 288 ? stride(from: 0, to: 1440, by: 5).filter { hours.contains($0 / 60) } : all, now: now), .green, copy: often + (on[0].isEmpty ? "" : ", " + on.joined(separator: ", ")))
    }
    private static func day_(_ d: Date, _ facts: LiveFacts) -> String { day(d, facts) }

    // MARK: - The web

    private static let statuses: [Int: (String, String)] = [
        100: ("Continue", "Go on and send the rest"), 101: ("Switching Protocols", "Changing to WebSocket, say"), 103: ("Early Hints", "Links to fetch while the page is made"),
        200: ("OK", "It worked"), 201: ("Created", "Made something new, usually named in Location"), 202: ("Accepted", "Taken on, and not done yet"), 204: ("No Content", "It worked, with nothing to send back"), 206: ("Partial Content", "The range that was asked for"),
        301: ("Moved Permanently", "Use the new address from now on"), 302: ("Found", "At another address for now"), 303: ("See Other", "GET the answer from another address"), 304: ("Not Modified", "The copy you have is still good"), 307: ("Temporary Redirect", "The same request, somewhere else for now"), 308: ("Permanent Redirect", "The same request, somewhere else from now on"),
        400: ("Bad Request", "The server couldn’t make sense of it"), 401: ("Unauthorized", "Sign in first, or the credentials were wrong"), 402: ("Payment Required", "Hardly used, and it means what it says"), 403: ("Forbidden", "It knows who you are, and the answer’s no"), 404: ("Not Found", "Nothing at that address"), 405: ("Method Not Allowed", "Not with that method; see Allow"), 406: ("Not Acceptable", "Nothing in a form you said you’d take"), 408: ("Request Timeout", "The request took too long to arrive"), 409: ("Conflict", "It clashes with how things are now"), 410: ("Gone", "It was here, and it isn’t coming back"), 411: ("Length Required", "Say Content-Length"), 412: ("Precondition Failed", "It changed since you last looked"), 413: ("Content Too Large", "More than the server will take"), 414: ("URI Too Long", "The address is too long"), 415: ("Unsupported Media Type", "Wrong Content-Type"), 416: ("Range Not Satisfiable", "There’s no such part of it"), 418: ("I’m a Teapot", "It won’t brew coffee"), 421: ("Misdirected Request", "The wrong server for that host"), 422: ("Unprocessable Content", "Understood, but the values are wrong"), 425: ("Too Early", "It might be a replay"), 426: ("Upgrade Required", "Use a newer protocol"), 428: ("Precondition Required", "Say which version you’re changing"), 429: ("Too Many Requests", "Slow down; see Retry-After"), 431: ("Request Header Fields Too Large", "Often too many cookies"), 451: ("Unavailable for Legal Reasons", "Taken down by law"),
        500: ("Internal Server Error", "Something broke on the server"), 501: ("Not Implemented", "The server can’t do that"), 502: ("Bad Gateway", "The server behind it answered badly"), 503: ("Service Unavailable", "Overloaded, or down for a while"), 504: ("Gateway Timeout", "The server behind it didn’t answer"), 505: ("HTTP Version Not Supported", "Not that version"), 507: ("Insufficient Storage", "The server’s out of room"), 508: ("Loop Detected", "It goes round in circles"), 511: ("Network Authentication Required", "Sign in to the Wi-Fi"),
    ]

    private static func status(_ q: String) -> DrawnCard? {
        guard let m = groups(#"^(?:http|https|http status|http code|status|status code|http error|error code) ([1-5]\d\d)$"#, q) ?? groups(#"^([1-5]\d\d) (?:status|status code|http|http status|http code)$"#, q),
              let code = Int(m[0]), let (name, why) = statuses[code] else { return nil }
        let hue: DrawnCard.Hue = [.slate, .green, .blue, .amber, .red][code / 100 - 1]
        return DrawnCard(name, why, .status(code), hue, copy: "\(code) \(name)")
    }

    private static func network(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:subnet |cidr )?(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})/(\d{1,2})$"#, q) else { return nil }
        let n = m.compactMap { UInt32($0) }
        guard n.count == 5, n.prefix(4).allSatisfy({ $0 < 256 }), n[4] <= 32 else { return nil }
        let address = n[0] << 24 | n[1] << 16 | n[2] << 8 | n[3], prefix = Int(n[4])
        let mask: UInt32 = prefix == 0 ? 0 : ~UInt32(0) << UInt32(32 - prefix)
        let low = address & mask, high = low | ~mask
        func dotted(_ v: UInt32) -> String { [24, 16, 8, 0].map { String(v >> UInt32($0) & 0xFF) }.joined(separator: ".") }
        // The first and last are the network's own, but for the two smallest, which have no room for that.
        let ends = prefix >= 31, hosts = ends ? 1 << (32 - prefix) : (1 << (32 - prefix)) - 2
        let range = prefix == 32 ? "Only \(dotted(low))" : "\(dotted(ends ? low : low + 1)) to \(dotted(ends ? high : high - 1))"
        return DrawnCard(count(hosts, "host", facts), range, .network(address, prefix: prefix), .teal, copy: range.replacingOccurrences(of: "Only ", with: "").replacingOccurrences(of: " to ", with: "-"),
                         values: [CardValue("Mask", dotted(mask)), CardValue("Broadcast", dotted(high))])
    }

    // MARK: - Permissions

    private static func modes(_ q: String) -> DrawnCard? {
        var bits: Int?
        if q == "chmod" { return DrawnCard("Who can do what?", "“chmod 755”, or “rwxr-xr-x”", .keys(0), .slate) }
        if let m = groups(#"^chmod ([0-7]{1,4})$"#, q) {
            // While it's typed the rest are nought: "chmod 7" is the owner's so far.
            guard m[0].count >= 3 else { return DrawnCard(m[0].padding(toLength: 3, withPad: "·", startingAt: 0), "Owner, group, everyone", .keys((Int(m[0], radix: 8) ?? 0) << (3 * (3 - m[0].count))), .slate) }
            bits = Int(m[0].suffix(3), radix: 8)
        } else if let m = groups(#"^(?:chmod )?[-dl]?([r-][w-][xst-][r-][w-][xst-][r-][w-][xst-])@?$"#, q), m[0].contains(where: \.isLetter) {
            bits = m[0].reduce(0) { (sum: Int, c: Character) -> Int in sum * 2 + (c == "-" ? 0 : 1) }
        }
        guard let bits else { return nil }
        // (Spelled out: an older compiler gives up on it in one line.)
        let letters = ["r", "w", "x"]
        let text = (0..<9).map { (i: Int) -> String in
            let on = (bits >> (8 - i)) & 1
            return on == 1 ? letters[i % 3] : "-"
        }.joined()
        func can(_ v: Int) -> String {
            [0: "nothing", 7: "everything", 4: "read", 5: "read and run", 6: "read and write", 2: "write", 3: "write and run", 1: "run"][v] ?? ""
        }
        let (owner, group, all) = (bits >> 6, bits >> 3 & 7, bits & 7), octal = String(format: "%03o", bits)
        let others = group == all ? "everyone else \(can(all))" : "group \(can(group)), everyone \(can(all))"
        let typed = q.contains("r") || q.contains("w") || q.contains("-")
        return DrawnCard(typed ? octal : text, "You: \(can(owner)) · \(others)", .keys(bits), .slate, copy: typed ? octal : text, values: typed ? nil : [CardValue("Octal", octal)])
    }

    // MARK: - Colours

    private static func colour(_ s: String) -> UInt32? {
        let s = s.trimmingCharacters(in: .whitespaces)
        if let hex = groups(#"^#?([0-9a-f]{6}|[0-9a-f]{3})$"#, s)?[0], s.hasPrefix("#") || hex.count == 6 {
            return UInt32(hex.count == 6 ? hex : hex.map { "\($0)\($0)" }.joined(), radix: 16)
        }
        return s == "white" ? 0xFFFFFF : s == "black" ? 0 : DrawnCards.named[s]
    }

    private static func contrast(_ q: String) -> DrawnCard? {
        let asked = groups(#"^contrast(?: of| between)? (.+?)(?: on | and | with | vs | )(.+)$"#, q) ?? groups(#"^(#.+?) (?:on|vs) (.+)$"#, q) ?? groups(#"^(.+?) (?:on|vs) (#.+)$"#, q)
        guard let m = asked, let ink = colour(m[0]), let ground = colour(m[1]) else { return nil }
        let ratio = Shades.contrast(ink, ground), said = String(format: "%.2f", (ratio * 100).rounded(.down) / 100)
        let verdict: String
        switch ratio {
        case 7...: verdict = "Reads well at any size · passes AA and AAA"
        case 4.5...: verdict = "Fine for text · passes AA"
        case 3...: verdict = "Large text only" + (Shades.passing(ink, on: ground, ratio: 4.5).map { " · \(Shades.hex($0)) would pass" } ?? "")
        default: verdict = "Too faint to read" + (Shades.passing(ink, on: ground, ratio: 4.5).map { " · \(Shades.hex($0)) would pass" } ?? "")
        }
        return DrawnCard("\(said):1", verdict, .contrast(ink, on: ground), .neutral, copy: said)
    }

    private static func gradient(_ q: String) -> DrawnCard? {
        guard q.hasPrefix("gradient ") || q.hasPrefix("#") else { return nil }
        var said = q.hasPrefix("gradient ") ? String(q.dropFirst(9)) : q, angle = 90
        if let m = groups(#"^(.+?),? (?:at )?(\d{1,3}) ?(?:deg|degrees|°)$"#, said), let a = Int(m[1]), a <= 360 { (said, angle) = (m[0], a) }
        let parts = said.replacingOccurrences(of: #" (?:to|and|→|->) |, ?"#, with: "|", options: .regularExpression).replacingOccurrences(of: "from ", with: "").split(separator: "|")
        let stops = parts.compactMap { colour(String($0)) }
        guard stops.count == parts.count, (2...5).contains(stops.count) else { return nil }
        let css = "linear-gradient(\(angle)deg, \(stops.map(Shades.hex).joined(separator: ", ")))"
        return DrawnCard(stops.map(Shades.hex).joined(separator: " → "), css, .gradient(stops, angle: angle), .neutral, copy: css)
    }

    // MARK: - Sizes

    private static let multiples: [String: Double] = ["k": 1e3, "m": 1e6, "g": 1e9, "t": 1e12]

    private static func transfer(_ raw: String, _ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:download |copy )?([\d.,]+) ?([kmgt])(i?)b (?:at|over|@|on) ([\d.,]+) ?([kmgt])(i?)(bps|b/s|bit/s|bits/s|bit|ps|bytes/s|b)$"#, q),
              let amount = Double(m[0].replacingOccurrences(of: ",", with: "")), let speed = Double(m[3].replacingOccurrences(of: ",", with: "")), amount > 0, speed > 0 else { return nil }
        func scale(_ letter: String, _ binary: Bool) -> Double { binary ? pow(1024, log10(multiples[letter] ?? 1) / 3) : multiples[letter] ?? 1 }
        // Mbps and Mb/s are bits; MB/s is bytes.
        let bytes = m[6] == "bytes/s" || raw.hasSuffix("B/s") || raw.hasSuffix("B") || raw.hasSuffix("Bps")
        let size = amount * scale(m[1], m[2] == "i") * 8, rate = speed * scale(m[4], m[5] == "i") * (bytes ? 8 : 1)
        let took = size / rate
        guard took < 1e10 else { return nil }
        func said(_ seconds: Double) -> String { seconds < 1 ? "\(max(1, Int(seconds * 1000))) ms" : span(seconds.rounded()) }
        let yours = "\(m[3]) \(m[4].uppercased())\(m[5])\(bytes ? "B/s" : "bps")"
        var all: [(String, Double, Bool)] = [(yours, rate, true)]
        for (name, r) in [("100 Mbps", 1e8), ("1 Gbps", 1e9), ("10 Gbps", 1e10)] where abs(r / rate - 1) > 0.01 && all.count < 4 { all.append((name, r, false)) }
        all.sort { $0.1 < $1.1 }
        let slowest = size / all[0].1
        // By how many times quicker: the true lengths would leave the fast ones a hair.
        let bars = all.map { Face.Bar($0.0, said(size / $0.1), max(0.06, 1 - log10(slowest / (size / $0.1)) / 3.2), asked: $0.2) }
        return DrawnCard(said(took), "\(m[0]) \(m[1].uppercased())\(m[2])B at \(yours), at its best", .bars(bars), .blue, copy: said(took))
    }

    private static func frame(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        func ratio(_ w: Int, _ h: Int) -> String {
            func common(_ a: Int, _ b: Int) -> Int { b == 0 ? a : common(b, a % b) }
            let g = max(1, common(w, h)), (x, y) = (w / g, h / g)
            if x <= 32, y <= 32 { return "\(x):\(y)" }
            // 1366 × 768 is sold as 16:9, and near enough.
            for (a, b) in [(16, 9), (9, 16), (16, 10), (10, 16), (4, 3), (3, 4), (3, 2), (2, 3), (21, 9), (9, 21), (1, 1)] where abs(Double(w) / Double(h) / (Double(a) / Double(b)) - 1) < 0.006 { return "about \(a):\(b)" }
            return String(format: "%.2f:1", Double(w) / Double(h))
        }
        if let m = groups(#"^(?:aspect ratio|aspect|ratio)(?: of| for)? (\d{2,5}) ?[x×*by]+ ?(\d{2,5})$"#, q) ?? groups(#"^(\d{2,5}) ?[x×] ?(\d{2,5}) (?:aspect ratio|aspect|ratio)$"#, q),
           let w = Int(m[0]), let h = Int(m[1]), w > 0, h > 0 {
            let pixels = Double(w * h) / 1e6, said = ratio(w, h)
            return DrawnCard(said.prefix(1).uppercased() + said.dropFirst(), "\(w) × \(h)" + (pixels >= 0.1 ? " · \(DrawnCards.plain(pixels, facts, places: 1)) megapixels" : ""), .frame(width: w, height: h), .blue, copy: said.replacingOccurrences(of: "about ", with: ""))
        }
        if let m = groups(#"^(\d{1,2}):(\d{1,2}) (?:at|for|with) (?:a )?(?:(width|height)(?: of)? )?(\d{3,5}) ?(?:px)?(?: ?(wide|tall|high))?$"#, q),
           let a = Int(m[0]), let b = Int(m[1]), let side = Int(m[3]), a > 0, b > 0 {
            let tall = m[2] == "height" || m[4] == "tall" || m[4] == "high"
            let other = Int((Double(side) * (tall ? Double(a) / Double(b) : Double(b) / Double(a))).rounded()), w = tall ? other : side, h = tall ? side : other
            return DrawnCard("\(w) × \(h)", "\(a):\(b) at \(side) \(tall ? "tall" : "wide")", .frame(width: w, height: h), .blue, copy: "\(w)x\(h)")
        }
        return nil
    }

    private static func curve(_ q: String) -> DrawnCard? {
        let known: [String: [Double]] = ["ease": [0.25, 0.1, 0.25, 1], "ease-in": [0.42, 0, 1, 1], "ease-out": [0, 0, 0.58, 1], "ease-in-out": [0.42, 0, 0.58, 1], "linear": [0, 0, 1, 1]]
        var p: [Double], name = "Your own curve"
        if let m = groups(#"^(?:cubic-)?bezier\(([^)]*)\)?;?$"#, q) ?? groups(#"^bezier ([\d., -]+)$"#, q) {
            p = m[0].split { $0 == "," || $0 == " " }.compactMap { Double($0.hasPrefix(".") ? "0\($0)" : String($0)) }
            guard p.count == 4 else { return DrawnCard("Four numbers", "cubic-bezier(x1, y1, x2, y2)", .curve(0, 0, 1, 1), .violet) }
            guard (0...1).contains(p[0]), (0...1).contains(p[2]), abs(p[1]) <= 3, abs(p[3]) <= 3 else { return DrawnCard("Not a curve", "x1 and x2 go from 0 to 1", .curve(0, 0, 1, 1), .violet) }
            name = known.first { $0.value == p }?.key ?? (![p[1], p[3]].allSatisfy { (0...1).contains($0) } ? "Overshoots" : p[1] < p[0] && p[3] > p[2] ? "Slow, quick, slow" : p[1] > p[0] ? "Quick, then settles" : "Starts slowly")
        } else if let k = groups(#"^(ease-in-out|ease-in|ease-out)(?: curve)?$"#, q)?[0] ?? groups(#"^(?:css |easing )(ease-in-out|ease-in|ease-out|ease|linear)$"#, q)?[0], let found = known[k] {
            (p, name) = (found, k)
        } else { return nil }
        func n(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }
        let css = "cubic-bezier(\(p.map(n).joined(separator: ", ")))"
        return DrawnCard(name, css, .curve(p[0], p[1], p[2], p[3]), .violet, copy: css)
    }

    // MARK: - Characters

    private static func glyph(_ raw: String, _ q: String) -> DrawnCard? {
        var said: String?
        if let m = groups(#"^(?:unicode )?(?:u\+|\\u\{?)([0-9a-f]{2,6})\}?$"#, q), let v = UInt32(m[0], radix: 16), let s = Unicode.Scalar(v) { said = String(s) }
        else if let m = groups(#"^(?:ascii|char code|charcode|codepoint) (\d{1,7})$"#, q), let v = UInt32(m[0]), v > 9 || q.hasPrefix("char"), let s = Unicode.Scalar(v) { said = String(s) }
        else if groups(#"^(?:unicode|ascii|char|character|codepoint|code point) (\S+)$"#, q) != nil, let last = raw.split(separator: " ").last, last.count == 1 { said = String(last) }
        else if raw.count == 1, let c = raw.unicodeScalars.first, !c.isASCII, [.mathSymbol, .otherSymbol, .dashPunctuation].contains(c.properties.generalCategory), !c.properties.isEmojiPresentation { said = raw }
        // (Not € or ¿ on its own: a price or a question is on its way.)
        guard let said, let scalar = said.unicodeScalars.first else { return nil }
        let p = scalar.properties
        let name = said == " " ? "Space" : (p.name ?? p.nameAlias ?? (p.generalCategory == .control ? "Control character" : "No name")).capitalized
        let code = said.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
        let shown = p.generalCategory == .control || p.isWhitespace ? "␣" : said
        return DrawnCard(short(name, 60), code, .glyph(shown), .neutral, copy: said,
                         values: [CardValue("UTF-8", said.utf8.map { String(format: "%02X", $0) }.joined(separator: " ")), CardValue("HTML", said.unicodeScalars.map { "&#\($0.value);" }.joined()),
                                  CardValue("Swift", said.unicodeScalars.map { String(format: "\\u{%X}", $0.value) }.joined())])
    }

    // MARK: - Passwords

    private static func password(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard let m = groups(#"^(?:(new|random|strong|generate|generate a|make a|make|create a|create) )?(?:(strong|random|new|secure) )?password(?: (?:of )?(\d{1,2})(?: characters| chars| letters)?)?$"#, q),
              !(m[0].isEmpty && m[1].isEmpty && m[2].isEmpty), facts.random.count >= 64 else { return nil }
        let length = m[2].isEmpty ? 20 : min(40, max(8, Int(m[2]) ?? 20))
        // Nothing that's easily taken for something else (l, I, 1, O, 0).
        let sets = ["abcdefghijkmnopqrstuvwxyz", "ABCDEFGHJKLMNPQRSTUVWXYZ", "23456789", "!#$%&*+-=?@_"].map(Array.init)
        let all = sets.flatMap { $0 }
        var bytes = facts.random[...]
        // A byte past the last whole turn would favour the first letters; it's thrown away.
        func pick(_ from: [Character]) -> Character {
            let fair = 256 / from.count * from.count
            while let b = bytes.popFirst() { if Int(b) < fair { return from[Int(b) % from.count] } }
            return from[Int.random(in: 0..<from.count)]
        }
        var out = (0..<length).map { _ in pick(all) }
        // One of each, at places of their own, for the sites that insist.
        var places = Array(0..<length)
        for set in sets {
            let at = places.remove(at: Int(bytes.popFirst() ?? UInt8.random(in: 0...255)) % places.count)
            if !set.contains(out[at]) { out[at] = pick(set) }
        }
        let bits = Int(Double(length) * log2(Double(all.count)))
        var card = DrawnCard(String(out), "\(length) characters · \(bits) bits · kept out of clipboard history", .secret(String(out), bits: bits), .green, copy: String(out))
        (card.made, card.secret) = (true, true)
        return card
    }

    // MARK: - Words

    private static let latin = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."

    private static func words(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        if let m = groups(#"^lorem(?: ipsum)?(?: (\d{1,3})(?: ?(words?|paragraphs?|p))?)?$"#, q) {
            let n = max(1, Int(m[0]) ?? 1), paragraphs = m[0].isEmpty || m[1].hasPrefix("p")
            let text: String
            if paragraphs { text = Array(repeating: latin, count: min(n, 50)).joined(separator: "\n\n") } else {
                let all = latin.split(separator: " ")
                text = (0..<n).map { String(all[$0 % all.count]) }.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ",.")) + "."
            }
            return DrawnCard(paragraphs ? count(min(n, 50), "paragraph", facts) : count(n, "word", facts), "Lorem ipsum · \(count(text.count, "character", facts))", .page(text), .neutral, copy: text)
        }
        guard ["word count", "count words", "wordcount", "character count", "count characters"].contains(q) else { return nil }
        guard let text = facts.clipboard(), !text.isEmpty else { return DrawnCard("Copy some text", "Then “\(q)” counts it", .page(""), .neutral) }
        var n = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
        let lines = text.split(whereSeparator: \.isNewline).count
        let detail = [count(text.count, "character", facts), lines > 1 ? count(lines, "line", facts) : nil, n >= 120 ? "\(Int((Double(n) / 230).rounded(.up))) min read" : nil]
        return DrawnCard(count(n, "word", facts), detail.compactMap { $0 }.joined(separator: " · "), .page(String(text.prefix(600))), .neutral, copy: "\(n)")
    }

    // MARK: - Differences

    /// "diff": the last two things copied.
    private static func difference(_ q: String, _ facts: LiveFacts) -> DrawnCard? {
        guard ["diff", "compare clipboard", "clipboard diff", "diff clipboard", "compare copies"].contains(q) else { return nil }
        guard let (old, new) = facts.copies() else { return DrawnCard("Copy two things", "“diff” shows what changed between them", .code([], more: 0), .slate) }
        let a = old.split(separator: "\n", omittingEmptySubsequences: false).prefix(400).map(String.init), b = new.split(separator: "\n", omittingEmptySubsequences: false).prefix(400).map(String.init)
        let change = b.difference(from: a)
        var gone = Set<Int>(), came = Set<Int>()
        for c in change {
            switch c {
            case .remove(let i, _, _): gone.insert(i)
            case .insert(let i, _, _): came.insert(i)
            }
        }
        guard !change.isEmpty else { return DrawnCard("No difference", "The last two copies are the same", .code(CodeLine.plain(a), more: 0), .slate) }
        var lines: [CodeLine] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, gone.contains(i) { lines.append(CodeLine(i + 1, [.init(a[i], .plain)], change: .removed)); i += 1 }
            else if j < b.count, came.contains(j) { lines.append(CodeLine(j + 1, [.init(b[j], .plain)], change: .added)); j += 1 }
            else { if j < b.count { lines.append(CodeLine(j + 1, [.init(b[j], .plain)])) }; i += 1; j += 1 }
        }
        // From the line before the first change.
        let from = max(0, (lines.firstIndex { $0.change != nil } ?? 0) - 1)
        let patch = lines.map { ($0.change == .added ? "+ " : $0.change == .removed ? "- " : "  ") + ($0.pieces.first?.text ?? "") }.joined(separator: "\n")
        let shown = lines.dropFirst(from).prefix(40).map { line in
            var line = line
            line.pieces = line.pieces.map { .init(String($0.text.prefix(160)), $0.kind) }
            return line
        }
        return DrawnCard("+\(came.count) −\(gone.count)", "Between your last two copies", .code(shown, more: max(0, lines.count - from - 40)), .slate, copy: patch)
    }
}

extension CodeLine {
    static func plain(_ lines: [String]) -> [CodeLine] { lines.prefix(40).enumerated().map { CodeLine($0.offset + 1, [.init(String($0.element.prefix(160)), .plain)]) } }
}
