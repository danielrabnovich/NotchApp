import CoreGraphics
import Foundation
import Testing
@testable import NotchKit

/// The cards beyond distance, time and the bill: right answers, steady while typed, and only for
/// what they're about.
@Suite struct DrawnCardTests {
    /// Wednesday 16 September 2026, 14:30 in New York.
    private static let now = Date(timeIntervalSince1970: 1_789_583_400)
    private static let newYork = TimeZone(identifier: "America/New_York")!

    private func facts(_ change: (inout LiveFacts) -> Void = { _ in }) -> LiveFacts {
        var f = LiveFacts()
        f.places = LiveCardTests.places
        f.near = f.places?.named("new york")
        (f.now, f.locale, f.home) = (Self.now, Locale(identifier: "en_US"), Self.newYork)
        f.zoneNamed = { ["est": Self.newYork, "london": TimeZone(identifier: "Europe/London")!][$0] }
        f.battery = { .init(level: 82, charging: false, minutes: 312) }
        f.storage = { (212_000_000_000, 994_000_000_000) }
        f.memory = { (9 << 30, 32 << 30) }
        f.busy = { _ in [] }
        f.weather = { place, days in place == nil || place?.name == "Lisbon" ? .init(place: place?.name ?? "New York", temperature: "\(64 + days)°", detail: "rain", kind: .rain, night: false) : nil }
        change(&f)
        return f
    }
    private func card(_ q: String, _ change: (inout LiveFacts) -> Void = { _ in }) -> DrawnCard? {
        guard case .drawn(let c)? = LiveCard.read(q, facts(change)) else { return nil }
        return c
    }
    /// Spaces as typed: Foundation puts a narrow one before "PM".
    private func said(_ q: String, _ change: (inout LiveFacts) -> Void = { _ in }) -> String? {
        card(q, change).map { "\($0.title) | \($0.detail)".replacingOccurrences(of: "\u{202F}", with: " ") }
    }
    private func event(_ day: Int, _ from: Double, _ to: Double) -> DateInterval {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Self.newYork
        let start = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: Self.now))!
        return DateInterval(start: start.addingTimeInterval(from * 3600), end: start.addingTimeInterval(to * 3600))
    }

    // MARK: - Sums

    @Test func percentages() {
        #expect(said("15% of") == "15% | Of what?")
        #expect(card("15% of")?.copy == nil)
        #expect(said("15% of 240") == "36 | 15% of 240")
        #expect(said("20% off $80") == "$64 | 20% off $80 · you save $16")
        #expect(said("what's 7.5% of $1,250.50") == "$93.79 | 7.5% of $1,250.50")
        #expect(card("12.5% of 80,000")?.copy == "10000")
        #expect(said("12 x 7") == "84 | 12 × 7")
        for q in ["15%", "50% off coupons", "100% of people", "1920 x 1080", "4 x 4 trucks"] { #expect(card(q) == nil, "\(q)") }
    }

    /// As typed, and as it's typed.
    @Test func sums() {
        let right: [(String, String)] = [
            ("22*300", "6,600"), ("22x300", "6,600"), ("22 × 300", "6,600"), ("22*30+15", "675"), ("(22+8)*15", "450"), ("2(3+4)", "14"), ("(2+3)(4+5)", "45"), ("22*30+15*2-7", "683"),
            ("((4+5)*3-7)/2^3", "2.5"), ("-2^2", "−4"), ("2^3^2", "512"), ("2^-1", "0.5"), ("10/4/5", "0.5"), ("2 - 3 - 4", "−5"), ("1,200 + 350", "1,550"), ("0.1+0.2", "0.3"), ("1/3+1/6", "0.5"),
            ("99999999*99999999", "9,999,999,800,000,001"), ("10 mod 3", "1"), ("17 % 5", "2"), ("17%5", "2"), ("5!", "120"), ("sqrt 144", "12"), ("square root of 144", "12"), ("cube root of 27", "3"),
            ("√(6²+8²)", "10"), ("5 squared", "25"), ("2 to the power of 10", "1,024"), ("sin 30 degrees", "0.5"), ("sin(pi/2)", "1"), ("log(100)", "2"), ("1e6*3", "3,000,000"), ("0.00012*3", "0.00036"),
            ("240 + 15%", "276"), ("240 - 15%", "204"), ("200 * 15%", "30"), ("half of 90", "45"), ("a third of 90", "30"), ("average of 4, 8, 15", "9"), ("sum of 1,200, 300 and 5", "1,505"),
            ("$45*3", "$135"), ("$45.50 + $12.25", "$57.75"), ("$100/$4", "25"), ("$80 + 20%", "$96"), ("10k + 2.5k", "12,500"), ("$1.5m / 12", "$125,000"), ("100 divided by 4", "25"), ("what's 22*300?", "6,600"),
            ("80 is what percent of 240", "33.33%"), ("percent change from 50 to 75", "+50%"), ("increase 50 by 10%", "55"), ("2^1000", "1.0715 × 10³⁰¹"),
            ("2x + 3 = 11", "x = 4"), ("solve x^2 - 4 = 0", "x = −2 or 2"), ("x^3 = 27", "x = 3"), ("x^2 + 1 = 0", "No real answer"),
        ]
        for (q, answer) in right { #expect(card(q)?.title == answer, "\(q)") }
        #expect(said("100 / 3") == "33.3333 | 100 ÷ 3 · 33 remainder 1")
        #expect(said("240 - 15%") == "204 | 240 − 15% · the 15% is 36")
        #expect(said("sin(30)") == "−0.988 | sin(30) · in radians; 0.5 in degrees")
        #expect(card("2^10")?.detail == "2¹⁰" && card("2^-3 + 1")?.detail == "2⁻³ + 1" && card("2^0.5")?.detail == "2^0.5")
        // Half typed, it's the sum so far, and there's nothing to copy yet.
        #expect(said("22*30+") == "660 | 22 × 30 …")
        #expect(card("22*30+")?.copy == nil && card("(22+8")?.copy == nil)
        #expect(card("22*30+15")?.copy == "675")
        for q in ["1/0", "sqrt(-4)", "0/0", "(-8)^0.5", "171!", "22*", "22", "-5", "2024", "sqrt("] { #expect(card(q) == nil, "\(q)") }
        // Deep nonsense pasted in doesn't bring it down.
        #expect(Sum(typing: String(repeating: "(", count: 12) + "1+1" + String(repeating: ")", count: 12))?.copy == "2")
        #expect(Sum(typing: "1" + String(repeating: "+1", count: 300))?.copy == "301")
        for c in ["(", "-", "sqrt ", "2^", "1+", "((1)", "2(", "5!", "sin ", "1,"] {
            let start = Date()
            _ = Sum(typing: String(repeating: c, count: 1900 / c.count) + "1")
            #expect(Date().timeIntervalSince(start) < 2, "\(c)")
            _ = card(String(repeating: c, count: 2000) + "1"); _ = card(String(repeating: c, count: 30) + "1") }
    }

    /// The functions on a calculator, as they're typed and as they're said.
    @Test func functions() {
        for (q, answer) in [("log 100", "2"), ("log(1000)", "3"), ("log of 100", "2"), ("log2 8", "3"), ("log base 2 of 8", "3"), ("log_3(81)", "4"), ("log(8, 2)", "3"), ("log base 7 of 50", "2.0104"),
                            ("ln 10", "2.3026"), ("natural log of 10", "2.3026"), ("ln(e^2) + 0", "2"), ("5!", "120"), ("5 factorial", "120"), ("factorial of 5", "120"), ("factorial(5)", "120"), ("0!", "1"), ("3! + 4!", "30"),
                            ("5 choose 2", "10"), ("52 choose 5", "2598960"), ("10 nCr 3", "120"), ("10nCr3", "120"), ("nCr(10, 3)", "120"), ("=5C2", "10"), ("=5P2", "20"), ("5 permute 2", "20"), ("10 nPr 3", "720"),
                            ("2 * 5 choose 2", "20"), ("(3+2) choose 2", "10"), ("2 choose 5", "0"), ("5 choose 0", "1"), ("gcd(12, 18)", "6"), ("gcd of 12 and 18", "6"), ("gcd(120,144)", "24"), ("lcm of 4 and 6", "12"),
                            ("greatest common factor of 48 and 36", "12"), ("lcm(4,6,10)", "60"), ("max(3, 7, 5)", "7"), ("min(3, 7, 5) * 2", "6"), ("floor(3.7)", "3"), ("floor(-3.7)", "-4"), ("ceil(3.2)", "4"), ("round(2.5)", "3"),
                            ("sinh(1)", "1.1752"), ("sec(0) + 1", "2"), ("cot(45 degrees)", "1"), ("sine of 30 degrees", "0.5"), ("absolute value of -5", "5"), ("exp(1)", "2.7183"), ("sqrt(16) + log(100)", "6"), ("cube root of 27", "3")] {
            #expect(card(q)?.copy == answer, "\(q): \(card(q)?.copy ?? "no card")")
        }
        #expect(card("log base 2 of 8")?.detail == "log₂ 8" && card("5 choose 2")?.detail == "5 choose 2" && card("gcd(12,18)")?.detail == "gcd(12, 18)")
        #expect(card("log 100")?.detail == "log 100 · log is base 10")
        #expect(card("100 choose 50")?.title == "1.0089 × 10²⁹")
        // Not functions, or nothing they have an answer for.
        for q in ["floor 5", "30 sec", "sec 30", "max 3", "choose 2", "5 choose", "5C2", "seat 5c2", "log 0", "ln -1", "log", "factorial", "2.5!", "-3 choose 2.5", "gcd(1.5, 2)", "gcd(4)", "log(8, 1)", "max(,)", "1, 2", "3, 4 + 5",
                  "choose 2 from 5 options", "log base 1 of 5", "200000 choose 100000", "log in to 5 accounts", "min 30"] {
            #expect(card(q)?.copy == nil, "\(q): \(card(q)?.copy ?? "")")
        }
    }

    /// Binary, octal, hex and the rest, whichever way round.
    @Test func bases() {
        for (q, title, copy) in [("755 in octal", "0o1363", "0o1363"), ("0o755", "493", "493"), ("0o755 in binary", "0000 0001 1110 1101", "111101101"), ("777 octal to decimal", "511", "511"), ("octal 777 in hex", "0x1FF", "0x1FF"),
                                 ("ff in octal", "0o377", "0o377"), ("ff to bin", "1111 1111", "11111111"), ("255 in base 7", "513", "513"), ("1201 base 3", "46", "46"), ("1201 base 3 to hex", "0x2E", "0x2E"), ("zz base 36 in decimal", "1295", "1295"),
                                 ("convert 255 from decimal to hex", "0xFF", "0xFF"), ("1111 0000 in hex", "0xF0", "0xF0"), ("1,000,000 in hex", "0xF4240", "0xF4240"), ("0b1010", "10", "10"), ("1010 binary", "10", "10"), ("1010 from binary to decimal", "10", "10"),
                                 ("22*300 in hex", "0x19C8", "0x19C8"), ("0xff + 0b101 in hex", "0x104", "0x104"), ("2^20 in octal", "0o4000000", "0o4000000"), ("5 choose 2 in binary", "0000 1010", "1010"), ("0xff + 1", "256", "256"), ("0 in binary", "0000 0000", "0"),
                                 ("-5 in binary", "1111 1011", "11111011"), ("-1 in hex", "0xFF", "0xFF"), ("-128 in binary", "1000 0000", "10000000"), ("-129 in hex", "0xFF7F", "0xFF7F"),
                                 ("18446744073709551615 in hex", "0xFFFFFFFFFFFFFFFF", "0xFFFFFFFFFFFFFFFF"), ("4294967295 in binary", "1111 1111… 1111 1111", String(repeating: "1", count: 32)),
                                 ("2026 in roman numerals", "MMXXVI", "MMXXVI"), ("roman numerals for 1999", "MCMXCIX", "MCMXCIX"), ("mcmxciv in numbers", "1994", "1994"), ("3999 in roman", "MMMCMXCIX", "MMMCMXCIX")] {
            #expect(card(q)?.title == title && card(q)?.copy == copy, "\(q): \(said(q) ?? "no card")")
        }
        #expect(card("0o755")?.detail == "7×64 + 5×8 + 5 · 0x1ED" && card("1201 base 3")?.detail == "1×27 + 2×9 + 1 · 0x2E")
        #expect(card("0xff + 1")?.detail == "0xFF + 1 · 0x100" && card("255 in base 7")?.detail.hasPrefix("base 7 · 255 · 0xFF") == true)
        #expect(card("2026 in roman")?.detail == "MM 2000 · XX 20 · VI 6")
        #expect(card("0o755")?.picture == .digits([7, 5, 5], base: 8) && card("0xff in decimal")?.picture == .digits([15, 15], base: 16))
        for q in ["18446744073709551616 in hex", "12 in decimal", "89 octal to hex", "102 base 2", "5 in base 1", "5 in base 37", "0x", "0xzz", "0b12", "12 in 3", "3.5 in binary", "iiii in numbers", "4000 in roman", "0 in roman", "add to base", "love in hex",
                  "seat in base 8", "roman holiday", "in hex", "to binary", "first base", "10 in oz", "-0 in binary"] { #expect(card(q)?.copy == nil, "\(q): \(said(q) ?? "")") }
    }

    /// As many dots as the answer, or big ones for the thousands with what they're worth said.
    @Test func dotsCount() {
        func dots(_ q: String) -> Int {
            guard let picture = card(q)?.picture else { return -1 }
            var n = 0
            DotField.lay(picture, in: CGRect(x: 0, y: 0, width: 216, height: 92)) { _, _, alpha, _ in if alpha > 0.5 { n += 1 } }
            return n
        }
        for (q, n) in [("15 + 27 + 3 + 40 + 8", 93), ("240 + 15%", 276), ("240 - 15%", 204), ("1500 - 275", 1225), ("22*30", 660), ("22*30+15", 675), ("12 x 7", 84), ("1 x 9", 9), ("100 / 4", 100), ("100 / 3", 100),
                       ("2^10", 1024), ("-22*3", 66), ("5!", 120), ("sqrt 144", 12), ("3+4", 7), ("half of 90", 45), ("average of 4, 8 and 15", 27), ("percent change from 50 to 75", 75)] {
            #expect(dots(q) == n, "\(q)")
            #expect(card(q)?.key == nil, "\(q)")
        }
        // Six thousands and six hundreds; 1 hundred thousand, 2 ten thousands and 5 thousands.
        for (q, n, key) in [("22*300", 12, "dots of 1,000 and 100"), ("$1.5m / 12", 8, "dots of 100,000, 10,000 and 1,000"), ("1234567 * 89", 2, "dots of 100 million and 10 million"), ("3.5*2.2", 14, "dots of 1 and 0.1"),
                            ("5000*2", 1, "dots of 10,000"), ("2^1000", 8, "dots of 10³⁰¹ and 10²⁹⁹"), ("10k + 2.5k", 8, "dots of 10,000, 1,000 and 100"), ("999.6 * 2", 20, "dots of 1,000"), ("0.1+0.2", 3, "dots of 0.1")] {
            #expect(card(q)?.key?.words == key, "\(q): \(card(q)?.key?.words ?? "none")")
            if q != "999.6 * 2" { #expect(dots(q) == n, "\(q)") }
        }
        // What's taken off stays, faint.
        if case let .places(parts, taken, _)? = card("15000 - 2750")?.picture { #expect(parts == [123, 28] && taken) } else { Issue.record("no picture") }
    }

    /// An equals sign says it's a sum, even when it looks like something else.
    @Test func askedForSums() {
        for q in ["=24/7", "= 24/7", "24/7=", "24 / 7", "24 divided by 7", "calculate 24/7"] { #expect(said(q) == "3.4286 | 24 ÷ 7 · 3 remainder 3", "\(q)") }
        for (q, answer) in [("=9/11", "0.8182"), ("=50/50", "1"), ("=4x4", "16"), ("=1920x1080", "2,073,600"), ("=2003-1999", "4"), ("=10/5/2", "1"), ("=555-1234", "−679")] { #expect(card(q)?.title == answer, "\(q)") }
        for q in ["=", "=24", "=24/", "24/7", "=hello", "=0xzz"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func notSums() {
        for q in ["24/7", "24/7 support", "9/11", "4-4-2", "12/31/26", "555-1234", "212-555-1234", "2026-12-31", "12/31/2026", "1999-2003", "1920x1080", "1920 x 1080", "4x4", "f-16", "x-15", "x-men", "model x", "covid-19",
                  "1/2 cup sugar", "2 fast 2 furious", "9 to 5", "log 4 shell", "sin city", "pi day", "c++ 20", "5k run", "room 5-12", "1.1.1.1", "2+2=5", "k2-18b", "2x", "xbox one x", "max 500 words", "sum 41",
                  "increase productivity by 10%", "iphone 16 pro", "time difference"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func loans() {
        // By the usual formula: 300000 at 0.5% a month for 360 months.
        #expect(said("$300k over 30 years at 6%") == "$1,799 a month | $347,515 of the $647,515 you pay is interest")
        #expect(said("mortgage £250,000 25 years 4.5%") == "£1,390 a month | £166,874 of the £416,874 you pay is interest")
        #expect(said("$12000 loan for 1 year at 0%") == "$1,000 a month | $0 of the $12,000 you pay is interest")
        #expect(said("$300k over 30 years") == "$300,000 | Over 30 years · at what rate?")
        for q in ["$5000 at 5% interest", "30 years war", "over 30 years", "$80k salary 5 years experience", "best mortgage 30 years"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func formulas() throws {
        let c = try #require(card("y = x^2 - 4"))
        #expect(c.title == "y = x² − 4")
        #expect(c.detail == "From −5 to 5 · zero at −2, 2")
        #expect(card("plot sin(x)")?.detail == "From −2π to 2π · zero 5 times")
        #expect(card("graph 1/x")?.detail.contains("never zero") == true)
        let f = try #require(Formula(typing: "2x^2 + 3 sin(pi x) - e^-x"))
        #expect(abs(f(1.5) - (4.5 + 3 * sin(.pi * 1.5) - exp(-1.5))) < 1e-9)
        #expect(Formula(typing: "-x^2")?(3) == -9)
        #expect(Formula(typing: "(x+1)(x-1)")?(4) == 15)
        for q in ["plot twist", "plot", "graph paper", "y = 3", "graph theory", "plot of hamlet", "graph ", "y = xbox"] { #expect(card(q) == nil, "\(q)") }
        #expect(Formula(typing: String(repeating: "(", count: 59) + "x") == nil)
    }

    @Test func coloursAndCodes() {
        #expect(said("#ff6a3d") == "rgb(255, 106, 61) | #FF6A3D · hsl(14, 100%, 62%)")
        #expect(said("rgb(70, 130, 180)") == "#4682B4 | rgb(70, 130, 180) · hsl(207, 44%, 49%)")
        #expect(card("teal hex")?.title == "#008080")
        #expect(said("#1ae")?.hasPrefix("rgb(17, 170, 238)") == true)
        for q in ["#123", "#1234", "#4567", "orange", "rgb(300, 0, 0)", "hair color", "hex"] { #expect(card(q) == nil, "\(q)") }
        #expect(said("255 in binary") == "1111 1111 | 255 · 0xFF · 0o377")
        #expect(said("0xff to decimal") == "255 | 0xFF · 0o377 · 1111 1111")
        #expect(said("1010 in decimal") == "10 | 0xA · 0o12 · 0000 1010")
        #expect(said("2026 in hex") == "0x7EA | 2026 · 0o3752 · 0000 0111 1110 1010")
        #expect(card("255 in binary")?.copy == "11111111")
        #expect(card("sos in morse")?.copy == "... --- ...")
        #expect(card("morse for hi there")?.copy == ".... .. / - .... . .-. .")
        #expect(card("morse code") == nil)
    }

    // MARK: - Chance

    @Test func chance() throws {
        // The same throw while its luck lasts, and a fair spread over many.
        #expect(card("flip a coin") == card("heads or tails"))
        var heads = 0, totals = Set<String>(), numbers = Set<Int>()
        for i in 1...2000 {
            heads += card("flip a coin") { $0.luck = UInt64(i) }?.title == "Heads" ? 1 : 0
            totals.insert(try #require(card("roll 2 dice") { $0.luck = UInt64(i) }?.title))
            numbers.insert(try #require(card("random number between 1 and 10") { $0.luck = UInt64(i) }.flatMap { Int($0.title) }))
        }
        #expect((900...1100).contains(heads))
        #expect(totals == Set((2...12).map(String.init)))
        #expect(numbers == Set(1...10))
        #expect(card("roll d20")?.detail == "d20")
        #expect(["Pizza", "Sushi", "Tacos"].contains(card("pick pizza, sushi or tacos")?.title ?? ""))
        #expect(card("flip a coin")?.again == true)
        for q in ["coin", "roll", "dice", "pick up kids", "choose a laptop", "roll 50 dice", "d6", "number between us"] { #expect(card(q) == nil, "\(q)") }
    }

    // MARK: - The Mac, and days

    @Test func theMac() {
        #expect(said("battery") == "82% | About 5h 12m left")
        #expect(said("battery") { $0.battery = { .init(level: 40, charging: true, minutes: 55) } } == "40% | Charging · full in 55 min")
        #expect(card("battery") { $0.battery = { .init(level: 9, charging: false, minutes: nil) } }?.hue == .red)
        #expect(card("battery") { $0.battery = { nil } } == nil)
        #expect(said("storage") == "212 GB free | 782 GB of 994 GB used")
        #expect(said("ram") == "9 GB free | 23 GB of 32 GB memory used")
        #expect(said("how much of the year is left") == "106 days | 70% of the year gone")
        #expect(said("day of the year")?.hasPrefix("Day 259") == true)
        #expect(said("week number")?.hasPrefix("Week 38") == true)
        #expect(said("year progress") { $0.now = Date(timeIntervalSince1970: 1_798_761_000) }?.hasSuffix("the last day of the year") == true)
    }

    @Test func yourDay() {
        let friday: (inout LiveFacts) -> Void = { f in f.busy = { _ in [event(2, 9, 10), event(2, 9.5, 10.5), event(2, 13, 14)] } }
        func event(_ d: Int, _ a: Double, _ b: Double) -> DateInterval { self.event(d, a, b) }
        #expect(said("am i free friday", friday) == "4 hours free | Friday, 2:00 PM to 6:00 PM · 3 events")
        #expect(said("Am I free on Friday at 1:30pm?", friday) == "Busy at 1:30 PM | Friday · until 2:00 PM")
        #expect(said("am i free friday at 1", friday) == "Busy at 1:00 PM | Friday · until 2:00 PM")
        #expect(said("am i free friday at 3", friday) == "Free at 3:00 PM | Friday · for the rest of the day")
        #expect(said("am i free friday at 11am", friday) == "Free at 11:00 AM | Friday · until 1:00 PM")
        #expect(said("my day") == "Free from now | Today · nothing on your calendar")
        #expect(said("am i free tomorrow") == "Free all day | Tomorrow · nothing on your calendar")
        #expect(said("my day") { $0.now = Self.now.addingTimeInterval(5 * 3600) } == "All done | Today · nothing more on your calendar")
        #expect(said("am i free tomorrow") { $0.busy = { _ in [event(1, 0, 24)] } } == "Full day | Tomorrow · 1 event, no gap between 9 and 6")
        #expect(card("am i free friday") { $0.busy = { _ in nil } } == nil)
        for q in ["what's on netflix", "my day job", "free", "my calendar app", "whats on", "am i pregnant", "free time activities"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func sleeping() {
        #expect(said("wake up at 7") == "11:15 PM | To bed for 5 sleep cycles by 7:00 AM · or 9:45 PM, 12:45 AM")
        #expect(card("when should i go to sleep to wake up at 6:30am")?.title.hasPrefix("10:45") == true)
        #expect(card("if i go to bed at 11")?.title.hasPrefix("6:45") == true)
        for q in ["sleep", "wake me up before you go go", "wake up at dawn", "bedtime stories"] { #expect(card(q) == nil, "\(q)") }
    }

    @Test func acrossCities() {
        #expect(said("3pm in tokyo and london") == "4:00 AM  8:00 PM | Tokyo, next day, asleep · London · when it’s 3:00 PM here")
        #expect(said("3pm tokyo time") == "2:00 AM | Here, asleep · when it’s 3:00 PM in Tokyo")
        #expect(said("3pm est in london") == "8:00 PM | London · when it’s 3:00 PM in EST")
        #expect(card("time difference tokyo london")?.title == "8 hours")
        #expect(said("9am london in tokyo") == "5:00 PM | Tokyo · when it’s 9:00 AM in London")
        #expect(card("noon in paris, tokyo, sydney and london")?.picture == .clocks([64_800, 3600, 7200, 61_200]))
        for q in ["3 in tokyo", "3pm in the garden", "3pm dentist", "9am meeting", "3pm", "lunch at 1pm in paris with sam"] { #expect(card(q) == nil, "\(q)") }
    }

    // MARK: - The sky

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    /// Against published times (a couple of minutes either way).
    @Test func theSun() throws {
        func check(_ day: String, _ city: String, _ rise: String, _ set: String) throws {
            let p = try #require(LiveCardTests.places.named(city))
            guard case let .times(r, s) = Sky.sun(on: date(day), latitude: p.latitude, longitude: p.longitude, zone: TimeZone(identifier: p.zone)!) else { Issue.record("no sun in \(city)"); return }
            #expect(abs(r.timeIntervalSince(date(rise))) < 180, "\(city) rise \(r)")
            #expect(abs(s.timeIntervalSince(date(set))) < 180, "\(city) set \(s)")
        }
        try check("2026-06-21T12:00:00Z", "paris", "2026-06-21T03:47:00Z", "2026-06-21T19:58:00Z")
        try check("2026-12-31T17:00:00Z", "new york", "2026-12-31T12:20:00Z", "2026-12-31T21:39:00Z")
        try check("2026-12-21T02:00:00Z", "sydney", "2026-12-20T18:41:00Z", "2026-12-21T09:05:00Z")
        #expect(Sky.sun(on: date("2026-06-21T12:00:00Z"), latitude: 78, longitude: 15, zone: .gmt) == .upAllDay)
        #expect(Sky.sun(on: date("2026-12-21T12:00:00Z"), latitude: 78, longitude: 15, zone: .gmt) == .downAllDay)
        #expect(said("sunset")?.contains("New York · rises") == true)
        #expect(said("sunset in lisbon")?.contains("Lisbon") == true)
        #expect(card("sunset boulevard") == nil)
    }

    /// Eclipses happen at exactly new and full moon, so their times are known well.
    @Test func theMoon() {
        for (near, phase, when) in [("2024-04-05T00:00:00Z", 0.0, "2024-04-08T18:21:00Z"), ("2026-08-08T00:00:00Z", 0.0, "2026-08-12T17:37:00Z"),
                                    ("2025-03-10T00:00:00Z", 0.5, "2025-03-14T06:55:00Z"), ("2026-02-25T00:00:00Z", 0.5, "2026-03-03T11:38:00Z")] {
            let got = Sky.next(phase, after: date(near))
            #expect(abs(got.timeIntervalSince(date(when))) < 3600, "\(when): \(got)")
        }
        #expect(said("moon phase")?.hasPrefix("Waxing crescent") == true)
        #expect(card("full moon")?.title == "September 26")
        #expect(card("moon landing") == nil)
    }

    @Test func theWeather() {
        #expect(said("weather") == "64° | New York · rain")
        #expect(said("weather tomorrow") == "65° | New York · rain")
        #expect(said("weather in lisbon") == "64° | Lisbon · rain")
        #expect(said("weather in lisbon friday") == "66° | Lisbon · rain")
        #expect(card("weather in paris")?.detail.contains("looking") == true)
        // Nothing is asked for until the name is whole.
        var asked: [String] = []
        for n in 0..."weather in lisbon".count { _ = card(String("weather in lisbon".prefix(n))) { f in f.weather = { p, _ in asked.append(p?.name ?? "here"); return nil } } }
        #expect(Set(asked) == ["here", "Lisbon"])
        #expect(card("weather balloon") == nil)
    }

    // MARK: - All of them

    static let whole = ["15% of 240", "20% off $80", "$300k over 30 years at 6%", "y = x^2 - 4 sin(x)", "roll 2 dice", "random number between 1 and 50", "pick pizza, sushi or tacos",
                        "am i free friday at 3", "am i free tomorrow", "if i wake at 7:30", "3pm in tokyo and london", "9am london in tokyo", "sunset in lisbon", "weather in lisbon tomorrow", "my day tomorrow", "22*300", "22*30+15", "(22+8)*15/2", "22*300 in hex", "2^20 in base 36", "0xff + 1", "52 choose 5", "ln 10 + log 100", "gcd(12, 18)", "2026 in roman numerals", "$45.50 + $12.25", "240 + 15%", "2x + 3 = 11", "22 times 300 plus 15"]

    /// Once up, a card stays up to the end of its question.
    @Test(arguments: whole) func staysUp(_ q: String) {
        let shown = (0...q.count).map { card(String(q.prefix($0))) != nil }
        #expect(shown.last == true)
        let gaps = shown.indices.drop { !shown[$0] }.filter { !shown[$0] }.map { String(q.prefix($0)) }
        #expect(gaps.isEmpty)
    }

    @Test func quickOnEveryKey() {
        var keys = 0
        let took = ContinuousClock().measure { for q in Self.whole { for n in 0...q.count { _ = card(String(q.prefix(n))); keys += 1 } } }
        #expect(took / keys < .milliseconds(8))
    }

    /// Each picture, and the odd ones at the edges: made in the room there is, settled, and not empty.
    @Test func everyPictureFits() {
        let all: [DotField.Picture] = [
            .pie(0, 1, 0xFFFFFF), .pie(1, 0xFFFFFF, 1), .pie(0.3, 0xFF0000, 0x00FF00), .array(rows: 2, columns: 2), .array(rows: 50, columns: 50), .array(rows: 2, columns: 50),
            .days(1, done: 0), .days(366, done: 365), .days(1500, done: 0), .picked(0, of: 1, roll: 1), .picked(999_999, of: 1_000_000, roll: 1), .rulers(5, 8.05), .rulers(1_000_000, 0.001),
            .thermometer(-3), .thermometer(9), .band([], from: 8, to: 20, now: nil), .band([[9, 10], [0, 24]], from: 0, to: 24, now: 12), .clocks([0]), .clocks([0, 40_000, 80_000, 86_399]),
            .drain(total: 600, left: 600), .drain(total: 36_000, left: 1), .drain(total: 60, left: 0), .cell(0, charging: false), .cell(1, charging: true), .arc(nil), .arc(0), .arc(1), .moon(0), .moon(0.5), .moon(0.9),
            .sky(.clear, night: false), .sky(.clear, night: true), .sky(.partly, night: false), .sky(.cloud, night: false), .sky(.rain, night: false), .sky(.snow, night: false), .sky(.storm, night: true), .sky(.fog, night: false),
            .coin(heads: true, roll: 1), .coin(heads: false, roll: 2), .dice([6], roll: 1), .dice(Array(repeating: 6, count: 10), roll: 1), .moons(5), .swatch(0), .swatch(0xFFFFFF),
            .plot([nil, 0, 1, nil, 0.5], zero: 0), .count([15, 27, 3, 40, 8], taken: 0, below: false), .count([1500], taken: 275, below: false), .count([1], taken: 1, below: true), .places([660], taken: false, below: false), .places([999, 999, 999, 999, 999, 999, 999, 999, 999, 999, 999, 999], taken: false, below: false), .places([0, 5], taken: true, below: false), .piles(3, each: 33, left: 1), .piles(24, each: 62, left: 12), .piles(2, each: 750, left: 0), .piles(24, each: 1, left: 23), .line(0), .line(1024), .line(-0.003), .line(1e300), .bits(Array(repeating: true, count: 32)), .bits(Array(repeating: true, count: 64)), .digits([7, 5, 5], base: 8), .digits(Array(repeating: 15, count: 16), base: 16), .digits(Array(repeating: 35, count: 12), base: 36), .digits(Array(repeating: 2, count: 40), base: 3), .digits([0], base: 8), .bits(Array(repeating: false, count: 8)), .morse("... --- ..."), .morse(String(repeating: "----- ", count: 16)), .morse(".... . .-.. .-.. --- / - .... . .-. ."), .picked(1, of: 2, roll: 3),
        ]
        let room = CGRect(x: 404, y: 6, width: 216, height: 92), field = DotField()
        for picture in all {
            #expect(field.show(picture, in: room, from: CGPoint(x: 317, y: 0)))
            var frames = 0
            while field.step(1.0 / 60), frames < 300 { frames += 1 }
            #expect(frames < 200, "\(picture) took \(frames)")
            let box = field.extent
            #expect(!box.isNull, "\(picture) is empty")
            #expect(room.insetBy(dx: -5, dy: -5).contains(box), "\(picture) spills out to \(box)")
        }
    }
}
