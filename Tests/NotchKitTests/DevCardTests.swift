import Foundation
import Testing
@testable import NotchKit

/// The developer cards: right answers, and nothing for words that only look like a question for one.
@Suite struct DevCardTests {
    /// Wednesday 16 September 2026, 14:30 in New York.
    private static let now = Date(timeIntervalSince1970: 1_789_583_400)

    private func facts(_ change: (inout LiveFacts) -> Void = { _ in }) -> LiveFacts {
        var f = LiveFacts()
        f.places = LiveCardTests.places
        (f.now, f.locale, f.home) = (Self.now, Locale(identifier: "en_US"), TimeZone(identifier: "America/New_York")!)
        change(&f)
        return f
    }
    private func card(_ q: String, _ change: (inout LiveFacts) -> Void = { _ in }) -> DrawnCard? {
        guard case .drawn(let c)? = LiveCard.read(q, facts(change)) else { return nil }
        return c
    }
    private func said(_ q: String, _ change: (inout LiveFacts) -> Void = { _ in }) -> String? {
        card(q, change).map { "\($0.title) | \($0.detail)".replacingOccurrences(of: "\u{202F}", with: " ") }
    }
    private func value(_ q: String, _ name: String) -> String? { card(q)?.values?.first { $0.name == name }?.text }

    private static func part(_ json: String) -> String {
        Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func jwt(_ body: String) -> String { "\(part(#"{"alg":"HS256","typ":"JWT"}"#)).\(part(body)).c2lnbmF0dXJl" }

    @Test func tokens() {
        let good = Self.jwt(#"{"sub":"42","iat":1789579800,"exp":1789587000}"#)
        #expect(said(good) == "Good for 1 h | HS256 · signature not checked")
        #expect(said("Bearer " + good) == said(good))
        #expect(card(good)?.copy == "{\n  \"exp\": 1789587000,\n  \"iat\": 1789579800,\n  \"sub\": \"42\"\n}")
        guard case let .token(parts, spent, claims)? = card(good)?.face else { Issue.record("no face"); return }
        #expect(parts.count == 3 && spent == 0.5 && claims.count == 5)
        #expect(said(Self.jwt(#"{"exp":1789324200}"#))?.hasPrefix("Expired 3 days ago") == true)
        #expect(said(Self.jwt(#"{"sub":"x"}"#))?.hasPrefix("Never expires") == true)
        #expect(said("jwt") { $0.clipboard = { good } } == said(good))
        #expect(card("jwt")?.copy == nil && card(good)?.secret == true)
        for q in ["eyJhbGciOiJIUzI1NiJ9", "eyJ.abc.def", "a.b.c", "jwt vs session cookies"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func json() {
        #expect(said(#"{"b":1,"a":{"c":[1,2,{"d":null}]}}"#) == "2 keys | 4 keys in all · 4 deep · 34 bytes")
        #expect(card(#"{"b":1,"a":"x : y"}"#)?.copy == "{\n  \"a\": \"x : y\",\n  \"b\": 1\n}")
        #expect(said("[1, 2, 3]") == "3 items | 9 bytes")
        #expect(said("{\n  \"a\": 1,\n  \"b\" 2\n}")?.hasPrefix("Not quite JSON") == true)
        #expect(said("{\n  \"a\": 1,\n  \"b\" 2\n}")?.hasSuffix("line 3") == true)
        #expect(said("json") { $0.clipboard = { #"{"a":1}"# } }?.hasPrefix("1 key") == true)
        #expect(card("json")?.copy == nil)
        for q in ["{", "[", "[draft] email to sam", "{name}", "json to csv", "()"] { #expect(card(q) == nil, "\(q)") }
        // A big paste is still quick.
        let big = "[" + Array(repeating: #"{"id":1,"name":"something","tags":["a","b"]}"#, count: 2000).joined(separator: ",") + "]"
        #expect(ContinuousClock().measure { _ = card(big) } < .seconds(1))
    }

    @Test func hashes() {
        #expect(card("sha256 hello")?.copy == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        #expect(card("md5 hello")?.copy == "5d41402abc4b2a76b9719d911017c592")
        #expect(card("sha-1 of hello")?.copy == "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d")
        // Capitals are part of it.
        #expect(card("md5 Hello")?.copy == "8b1a9953c4611296a827abf8c47804d7")
        #expect(said("sha256") == "SHA-256 | Of what?")
        #expect(said("sha256") { $0.clipboard = { "hello" } } == "2cf24dba…938b9824 | SHA-256 of what’s copied")
        for q in ["hash", "hashicorp vault", "md", "sha"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func encodings() {
        #expect(card("base64 Hello, World!")?.copy == "SGVsbG8sIFdvcmxkIQ==")
        #expect(card("base64 decode SGVsbG8sIFdvcmxkIQ==")?.copy == "Hello, World!")
        #expect(card("base64 SGVsbG8sIFdvcmxkIQ==")?.copy == "Hello, World!")
        #expect(card("decode base64 SGVsbG8")?.copy == "Hello")
        #expect(card("héllo in base64")?.copy == "aMOpbGxv")
        #expect(said("base64 decode !!!")?.hasPrefix("Not Base64") == true)
        #expect(card("url encode a b&c=é")?.copy == "a%20b%26c%3D%C3%A9")
        #expect(card("url decode a%20b%26c")?.copy == "a b&c")
        #expect(card("html escape <a href=\"x\">")?.copy == "&lt;a href=&quot;x&quot;&gt;")
        // These are commands, for what's copied.
        for q in ["base64", "base64 encode", "base64 decode", "url encode", "url decode", "decode this", "encode base64"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func patterns() {
        #expect(said(#"regex \d+ in order 66 and 12"#) == "2 matches | First: 66")
        #expect(card(#"regex \d+ in order 66 and 12"#)?.copy == "66\n12")
        #expect(said(#"regex /(\w+)@(\w+)/i in Sam@home"#) == "1 match | First: Sam@home · 2 groups")
        #expect(said(#"regex [0-9 in abc"#)?.hasPrefix("Not finished") == true)
        #expect(said(#"regex x+ in abc"#)?.hasPrefix("No matches") == true)
        #expect(said(#"regex \w+"#) { $0.clipboard = { "one two" } } == "2 matches | First: one · in what’s copied")
        // One that would take for ever gives up at once.
        let took = ContinuousClock().measure { _ = card("regex (a+)+b in " + String(repeating: "a", count: 40)) }
        #expect(took < .seconds(1))
        for q in ["regex", "regex tester", "regex for email"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func names() {
        #expect(said("camel case user profile image") == "userProfileImage | camelCase")
        #expect(said("parseHTTPResponse2 in snake case") == "parse_http_response2 | snake_case")
        #expect(card("user-id to constant case")?.copy == "USER_ID")
        #expect(value("pascal case user id", "kebab-case") == "user-id")
        for q in ["title case", "snake game", "camel", "phone case", "court case"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func identifiers() {
        let made = card("uuid")
        #expect(made?.copy?.range(of: #"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"#, options: .regularExpression) != nil)
        #expect(made?.made == true && card("new uuid") == made)
        let seven = card("uuid v7")?.copy ?? ""
        #expect(said(seven) == "\(seven) | Version 7 · made Sep 16, 2026 at 2:30 PM")
        #expect(said("550E8400-E29B-41D4-A716-446655440000") == "550e8400-e29b-41d4-a716-446655440000 | Version 4 · random")
        #expect(said("c232ab00-9414-11ec-b3c8-9f6bdeced846")?.contains("Version 1 · made Feb 2") == true)
        #expect(card("uuid generator") == nil)
    }

    @Test func timestamps() {
        #expect(said("1789583400") == "Wed, Sep 16, 2026 | now")
        #expect(said("1789583400000") == "Wed, Sep 16, 2026 | now")
        #expect(card("1789583400")?.copy == "2026-09-16T18:30:00Z")
        #expect(value("1789583400", "UTC") == "18:30:00")
        #expect(said("unix 0")?.hasPrefix("Wed, Dec 31, 1969") == true)
        #expect(card("timestamp")?.copy == "1789583400")
        #expect(value("2026-09-16T18:30:00Z", "ISO") == "2026-09-16T18:30:00Z")
        for q in ["5551234567", "2125550100", "12345", "9999999999999"] { #expect(card(q)?.face == nil, "\(q)") }
    }

    @Test func schedules() {
        #expect(said("0 9 * * 1-5") == "9:00 AM | Monday to Friday · next Thu 9:00 AM")
        #expect(said("*/15 * * * *") == "Every 15 minutes | Next 2:45 PM")
        #expect(said("30 17 * * mon,fri") == "5:30 PM | Monday and Friday · next Fri 5:30 PM")
        #expect(said("0 0 1 * *") == "12:00 AM | On day 1 · next Oct 1, 2026")
        #expect(said("0 0 29 2 *")?.hasSuffix("next Feb 29, 2028") == true)
        #expect(said("0 0 31 2 *")?.hasSuffix("never runs") == true)
        #expect(said("0 0 13 * 5")?.contains("On day 13, or Friday") == true)
        #expect(said("@daily")?.hasPrefix("12:00 AM | Every day") == true)
        #expect(said("cron every weekday at 9am") == "0 9 * * 1-5 | 9:00 AM, Monday to Friday · next Thu 9:00 AM")
        #expect(card("every monday and thursday at 17:30 in cron")?.copy == "30 17 * * 1,4")
        #expect(card("every 10 minutes in cron")?.copy == "*/10 * * * *")
        for q in ["60 * * * *", "* * * *", "5 * 3 * 2 7", "cron job", "every day at 9", "1 2 3 4 5", "0 9 * * 8"] { #expect(card(q)?.face == nil, "\(q)") }
    }

    @Test func web() {
        #expect(said("http 404") == "Not Found | Nothing at that address")
        #expect(card("418 status")?.copy == "418 I’m a Teapot")
        #expect(said("10.0.0.0/22") == "1,022 hosts | 10.0.0.1 to 10.0.3.254")
        #expect(value("10.0.1.7/22", "Mask") == "255.255.252.0" && value("10.0.1.7/22", "Broadcast") == "10.0.3.255")
        #expect(said("192.168.1.1/32") == "1 host | Only 192.168.1.1")
        #expect(said("10.0.0.0/31") == "2 hosts | 10.0.0.0 to 10.0.0.1")
        #expect(said("0.0.0.0/0") == "4,294,967,294 hosts | 0.0.0.1 to 255.255.255.254")
        for q in ["404", "http 299", "10.0.0.0/33", "256.0.0.0/8", "http", "500 error days of summer"] { #expect(card(q)?.face == nil, "\(q)") }
    }

    @Test func permissions() {
        #expect(said("chmod 755") == "rwxr-xr-x | You: everything · everyone else read and run")
        #expect(said("chmod 640") == "rw-r----- | You: read and write · group read, everyone nothing")
        #expect(said("-rw-r--r--") == "644 | You: read and write · everyone else read")
        #expect(card("rwxr-xr-x")?.face == card("chmod 755")?.face)
        #expect(card("chmod 7")?.copy == nil)
        for q in ["chmod 888", "755", "chmod +x file", "---------"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func colours() {
        #expect(said("contrast #777 on white") == "4.47:1 | Large text only · #767676 would pass")
        #expect(said("black on #ffffff") == "21.00:1 | Reads well at any size · passes AA and AAA")
        #expect(said("#ff0080 to #7928ca") == "#FF0080 → #7928CA | linear-gradient(90deg, #FF0080, #7928CA)")
        #expect(card("gradient red to blue 45deg")?.copy == "linear-gradient(45deg, #FF0000, #0000FF)")
        guard case let .colour(value, shades)? = card("#ff6a3d")?.face else { Issue.record("no face"); return }
        #expect(value == 0xFF6A3D && shades.count == 11 && shades.contains(value))
        // Lighter to darker all the way, whatever the colour.
        for c: UInt32 in [0xFF6A3D, 0x0000FF, 0xFFFF00, 0x000000, 0xFFFFFF, 0x808080, 0x00FF00, 0x123456] {
            let l = Shades.of(c).map(Shades.luminance)
            #expect(zip(l, l.dropFirst()).allSatisfy { $0 >= $1 - 0.02 }, "\(String(c, radix: 16)): \(l)")
        }
        for q in ["gradient descent", "red vs blue", "contrast", "#1 to #2", "black on white"] { #expect(card(q)?.face == nil, "\(q)") }
    }

    @Test func sizes() {
        #expect(said("5 GB at 100 Mbps") == "6 min 40 s | 5 GB at 100 Mbps, at its best")
        #expect(said("5 gb at 10 MB/s")?.hasPrefix("8 min 20 s") == true)
        #expect(said("700 mb at 1 gbps")?.hasPrefix("6 s") == true)
        #expect(said("1920x1080 aspect ratio") == "16:9 | 1920 × 1080 · 2.1 megapixels")
        #expect(said("aspect ratio 1366x768")?.hasPrefix("About 16:9") == true)
        #expect(said("16:9 at 1200") == "1200 × 675 | 16:9 at 1200 wide")
        #expect(said("4:3 at 600 tall") == "800 × 600 | 4:3 at 600 tall")
        for q in ["5 gb", "1920 x 1080", "16:9", "3:15 at 4", "mb at mbps"] { #expect(card(q)?.face == nil, "\(q)") }
    }

    @Test func curvesAndLetters() {
        #expect(said("cubic-bezier(.4, 0, .2, 1)") == "Slow, quick, slow | cubic-bezier(0.4, 0, 0.2, 1)")
        #expect(said("ease-in-out") == "ease-in-out | cubic-bezier(0.42, 0, 0.58, 1)")
        #expect(said("cubic-bezier(2, 0, 0, 1)")?.hasPrefix("Not a curve") == true)
        #expect(said("unicode é") == "Latin Small Letter E With Acute | U+00E9")
        #expect(value("u+1f600", "UTF-8") == "F0 9F 98 80")
        #expect(card("ascii 65")?.copy == "A")
        #expect(said("→") == "Rightwards Arrow | U+2192")
        for q in ["ease", "é", "猫", "€", "£", "¿", "“", "character witness", "a", "?", "ascii art"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func passwords() {
        let all = (0..<40).compactMap { _ in card("password 16") { $0.random = (0..<96).map { _ in UInt8.random(in: 0...255) } } }
        #expect(all.count == 40 && Set(all.map(\.title)).count == 40)
        for c in all {
            #expect(c.title.count == 16 && c.secret == true && c.made == true)
            #expect(c.title.contains(where: \.isNumber) && c.title.contains(where: \.isUppercase) && c.title.contains(where: \.isLowercase) && c.title.contains { !$0.isLetter && !$0.isNumber })
        }
        #expect(card("password 99") { $0.random = Array(repeating: 7, count: 96) }?.title.count == 40 && card("strong password")?.title.count == 20)
        for q in ["password", "passwords", "password manager", "reset password", "wifi password"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func wordsAndCopies() {
        #expect(card("lorem")?.copy?.hasPrefix("Lorem ipsum dolor") == true)
        #expect(card("lorem 7 words")?.copy == "Lorem ipsum dolor sit amet, consectetur adipiscing.")
        #expect(said("word count") { $0.clipboard = { "one two\nthree" } } == "3 words | 13 characters · 2 lines")
        #expect(said("diff") { $0.copies = { ("a\nb\nc", "a\nx\nc\nd") } } == "+2 −1 | Between your last two copies")
        #expect(card("diff") { $0.copies = { ("a\nb\nc", "a\nx\nc\nd") } }?.copy == "  a\n- b\n+ x\n  c\n+ d")
        #expect(said("diff") { $0.copies = { ("a", "a") } }?.hasPrefix("No difference") == true)
        #expect(said("qr https://example.com/a")?.hasPrefix("example.com") == true)
        #expect(card("qr code for Hello There")?.face == .qr("Hello There"))
        for q in ["qr", "qr code", "qr code scanner", "scan qr code", "diff checker", "lorem ipsum generator"] { #expect(card(q) == nil, "\(q)") }
    }

    private static let dictionary = [
        "serendipity": "serendipity ser·en·dip·i·ty | ˌserənˈdipədē | noun the occurrence and development of events by chance in a happy or beneficial way: a fortunate stroke of serendipity | a series of small serendipities. ORIGIN 1754: coined by Horace Walpole",
        "run": "run | rən | verb (runs) (, running | ˈrəniNG |) (past; ran | ran |) (past participle; run | rən |) 1 [no object] move at a speed faster than a walk, never having both or all the feet on the ground at the same time: the dog ran across the road | she ran. • run as a sport or for exercise: I run every morning. 2 [no object] pass or cause to pass quickly: the rumor ran. noun 1 an act or spell of running: I usually go for a run.",
        "ephemeral": "ephemeral e·phem·er·al | əˈfem(ə)rəl | adjective lasting for a very short time: fashions are ephemeral. • (chiefly of plants) having a very short life cycle: chickweed is one. noun an ephemeral plant: ephemerals avoid drought. DERIVATIVES ephemerality | x | noun",
        "colour": "unicolor u·ni·col·or | ˈyo͞onəˌkələr | (unicolored) (British English -colour) (British English -coloured) adjective of one color. ",
        "word": "word | wərd | noun a single distinct meaningful element of speech.",
    ]

    @Test func definitions() {
        func look(_ q: String) -> DrawnCard? { card(q) { f in f.define = { Self.dictionary[$0 == "ran" ? "run" : $0] } } }
        func entry(_ q: String) -> Entry? { if case .entry(let e)? = look(q)?.face { e } else { nil } }
        #expect(look("define serendipity")?.title == "ser·en·dip·i·ty" && look("define serendipity")?.detail == "ˌserənˈdipədē")
        #expect(look("serendipity meaning")?.copy == "serendipity (noun): the occurrence and development of events by chance in a happy or beneficial way")
        #expect(entry("define run")?.parts == [.init(kind: "verb", senses: ["move at a speed faster than a walk, never having both or all the feet on the ground at the same time", "pass or cause to pass quickly"]),
                                               .init(kind: "noun", senses: ["an act or spell of running"])])
        #expect(entry("what does ran mean")?.word == "run")
        #expect(entry("meaning of ephemeral")?.parts.map(\.kind) == ["adjective", "noun"])
        // Another word's entry isn't this one's.
        #expect(look("define colour")?.copy == nil && look("define zzz")?.copy == nil)
        for q in ["define", "meaning of life the universe", "the meaning"] { #expect(look(q) == nil, "\(q)") }
    }

    @Test func months() {
        #expect(said("this month") == "September 2026 | Today’s Wednesday the 16th")
        #expect(card("this month")?.face == .month(blanks: 2, days: 30, today: 16, first: 0))
        #expect(said("february 2028") == "February 2028 | 29 days, from a Tuesday")
        #expect(said("next month")?.hasPrefix("October 2026") == true && card("calendar june")?.title == "June 2026" && card("dec 2026")?.title == "December 2026")
        for q in ["calendar", "march", "may 5", "summer 2027", "may calendar girl", "marketing 2027", "june 20"] { #expect(card(q)?.face == nil, "\(q)") }
    }

    static let whole = ["sha256 hello world", "chmod 755", "base64 hello there", "regex \\d+ in order 66", "contrast #777 on white", "password 24", "json", "cron every weekday at 9am", "unix 1789583400", "camel case user id"]

    /// None of it is work anyone would feel, a key at a time.
    @Test func quickOnEveryKey() {
        var keys = 0
        let took = ContinuousClock().measure { for q in Self.whole + DrawnCardTests.whole { for n in 0...q.count { _ = card(String(q.prefix(n))); keys += 1 } } }
        #expect(took / keys < .milliseconds(10))
    }

    /// Kept with a chat, and read back the same.
    @Test func keep() throws {
        for q in Self.whole + ["#ff6a3d", "#f00 to #00f", "http 404", "10.0.0.0/8", "0 9 * * *", "ease-in", "unicode é", "5 gb at 1 gbps", "16:9 at 1200", "qr for hi", "lorem", Self.jwt("{}"), "{\"a\": 1}"] {
            let c = try #require(card(q), "\(q)")
            #expect(try JSONDecoder().decode(DrawnCard.self, from: JSONEncoder().encode(c)) == c)
        }
    }
}
