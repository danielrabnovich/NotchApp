import CoreGraphics
import Foundation
import Testing
@testable import NotchKit

/// Cards that show while a question is typed: right at every key, and gone when it isn't about that.
@Suite struct LiveCardTests {
    static let places = Places(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Places.tsv"))!
    private let us = Locale(identifier: "en_US"), france = Locale(identifier: "fr_FR")

    private func card(_ q: String, here: String? = nil, _ locale: Locale = Locale(identifier: "en_US")) -> LiveCard? {
        LiveCard.read(q, places: Self.places, here: here.flatMap(Self.places.named), locale: locale) { ["pst": TimeZone(identifier: "America/Los_Angeles"), "tokyo": TimeZone(identifier: "Asia/Tokyo")][$0] ?? nil }
    }
    /// "Paris>Tokyo", with "-" for one that isn't there yet.
    private func trip(_ q: String, here: String? = nil) -> String? {
        guard case let .globe(from, to, _)? = card(q, here: here) else { return nil }
        return "\(from?.name ?? "-")>\(to?.name ?? "-")"
    }
    private func bill(_ q: String, _ locale: Locale = Locale(identifier: "en_US")) -> String? {
        guard let c = card(q, locale), case .bill = c else { return nil }
        return c.title(locale: us)
    }

    @Test func placesAreThere() {
        #expect(Self.places.all.count > 4000)
        #expect(Self.places.all.filter { TimeZone(identifier: $0.zone) == nil }.count <= 5)
        #expect(Self.places.named("sao paulo")?.country == "Brazil")
        #expect(Self.places.named("NYC")?.name == "New York")
        #expect(Self.places.named("St. Louis")?.country == "United States")
        #expect(Self.places.named("japan")?.name == "Tokyo")
        #expect(Self.places.guess("par")?.name == "Paris")
        #expect(Self.places.guess("pa") == nil)
        #expect(LandDots.all.count > 4000)
    }

    @Test func aGlobeFromTheFirstWords() {
        let steps: [(String, String?)] = [("how", nil), ("how far", "->-"), ("how far i", "->-"), ("how far is", "->-"), ("how far is ", "->-"), ("how far is t", "->-"),
                                          ("how far is tok", "->Tokyo"), ("how far is tokyo", "->Tokyo"), ("how far is tokyo f", "->Tokyo"), ("how far is tokyo fro", "->Tokyo"), ("how far is tokyo from", "->Tokyo"),
                                          ("how far is tokyo from p", "->Tokyo"), ("how far is tokyo from par", "Paris>Tokyo"), ("how far is tokyo from paris", "Paris>Tokyo"),
                                          ("How far is Tokyo from Paris?", "Paris>Tokyo")]
        for (q, wanted) in steps { #expect(trip(q) == wanted, "\(q)") }
    }

    @Test func waysToAskHowFar() {
        #expect(trip("how far from paris to tokyo") == "Paris>Tokyo")
        #expect(trip("how far is it from new york to los angeles") == "New York>Los Angeles")
        #expect(trip("distance between london and são paulo") == "London>São Paulo")
        #expect(trip("distance from berlin to rome") == "Berlin>Rome")
        #expect(trip("how many miles from boston to miami") == "Boston>Miami")
        #expect(trip("how far is lisbon", here: "berlin") == "Berlin>Lisbon")
        #expect(trip("how far is lisbon from here", here: "berlin") == "Berlin>Lisbon")
        #expect(trip("how far is lisbon from", here: "berlin") == "->Lisbon")
    }

    @Test(arguments: ["how far along is the project", "how far is the moon from earth", "how far can i run", "distance learning courses", "distance", "how far is paris from paris",
                      "how far is lisbon from here", "how many miles", "how far back does my calendar go", "how far is tokyo from paris by train"])
    func notAboutTwoCities(_ q: String) { #expect(trip(q) == nil) }

    @Test func theDistance() throws {
        let c = try #require(card("how far is tokyo from paris", france))
        let km = Self.places.named("tokyo")!.distance(to: Self.places.named("paris")!)
        #expect(abs(km - 9713) < 25)
        #expect(c.title(locale: Locale(identifier: "en_GB")).hasSuffix(" km") && c.isAnswer)
        #expect(card("how far is tokyo from paris")?.title(locale: us).hasSuffix(" miles") == true)
        #expect(card("how far is tokyo from paris in km")?.title(locale: us).hasSuffix(" km") == true)
        #expect(card("how far is tokyo")?.isAnswer == false)
    }

    @Test func theTime() throws {
        #expect(card("what time") == .clock(place: nil, zone: .current, waiting: true))
        #expect(card("what time is it") == .clock(place: nil, zone: .current))
        #expect(card("what time is it in t") == .clock(place: nil, zone: .current, waiting: true))
        #expect(card("what time is it in reykjavik") == .clock(place: "Reykjavík", zone: TimeZone(identifier: "Atlantic/Reykjavik")!))
        #expect(card("What’s the time in Moscow?") == .clock(place: "Moscow", zone: TimeZone(identifier: "Europe/Moscow")!))
        #expect(card("pst time") == .clock(place: "PST", zone: TimeZone(identifier: "America/Los_Angeles")!))
        for q in ["what time is my meeting", "what time does the shop open", "nice time", "bath time", "lunch time", "time in lieu", "what timer"] { #expect(card(q) == nil, "\(q)") }
        let now = Date(timeIntervalSince1970: 1_798_743_600) // 31 December 2026, 19:00 UTC
        let tokyo = try #require(card("what time is it in tokyo"))
        #expect(tokyo.detail(at: now, locale: us, home: TimeZone(identifier: "Europe/Paris")!) == "Tokyo · tomorrow · 8 hours ahead")
        #expect(tokyo.title(at: now, locale: us).hasPrefix("4:00"))
    }

    @Test func theBillAsItsTyped() {
        let steps: [(String, String?)] = [("$184", nil), ("$184 d", nil), ("$184 dinner", "$184.00"), ("$184 dinner, 4", "$184.00"), ("$184 dinner, 4 ", "$46.00"), ("$184 dinner, 4 peo", "$46.00"),
                                          ("$184 dinner, 4 people", "$46.00"), ("$184 dinner, 4 people, 2", "$46.00"), ("$184 dinner, 4 people, 20", "$46.00"), ("$184 dinner, 4 people, 20%", "$55.20"), ("$184 dinner, 4 people, 20% t", "$55.20"),
                                          ("$184 dinner, 4 people, 20% tip", "$55.20")]
        for (q, wanted) in steps { #expect(bill(q) == wanted, "\(q)") }
    }

    @Test func waysToSplit() {
        #expect(bill("split $120 between 4 with 18% tip") == "$35.40")
        #expect(bill("split 90 by 3") == "$30.00")
        #expect(bill("20% tip on $85") == "$102.00")
        #expect(bill("€1.200,50 dinner for 2 people") == "€600.25")
        #expect(bill("60 euros split 4 ways") == "€15.00")
        #expect(bill("$90 dinner with 2 friends") == "$30.00")
        #expect(bill("£45.50 lunch, 2 people") == "£22.75")
        #expect(card("$184 dinner")?.isAnswer == false)
    }

    @Test(arguments: ["$50 headphones", "20% off $80", "$200 flight deals", "15% of 240", "best laptop under $1000 for 2 students", "4 people", "iphone 16", "$5000 at 5% interest",
                      "split screen", "tip", "dinner for 4 people", "$0 dinner for 4 people", "table 4 people 20%"])
    func notABill(_ q: String) { #expect(bill(q) == nil) }

    /// Once a card is up it stays up to the end of the question: one that comes and goes flickers.
    @Test(arguments: ["how far is tokyo from paris", "how far is new york from los angeles in km", "distance between london and paris in miles", "how far from rome to oslo",
                      "what time is it in tokyo right now", "what time is it in new york", "what time is it in buenos aires now", "whats the time in hong kong",
                      "$184 dinner, 4 people, 20% tip", "split $120 between 4 with 18% tip", "€96 lunch for 7 people", "£45.50 lunch split 2 ways", "$90 dinner with 2 friends"])
    func staysUp(_ q: String) {
        let shown = (0...q.count).map { card(String(q.prefix($0))) != nil }
        #expect(shown.last == true)
        let gaps = shown.indices.drop { !shown[$0] }.filter { !shown[$0] }.map { String(q.prefix($0)) }
        #expect(gaps.isEmpty)
    }

    /// Every start of every one of these, and noise after it: no crash, and quick enough for each key.
    @Test func everyKey() {
        let all = ["how far is tokyo from paris", "what time is it in são paulo", "$184 dinner, 4 people, 20% tip", "distance between new york and st. louis in km", "€€€ 9999999999999999999% 💥 how far"]
        let clock = ContinuousClock()
        var keys = 0
        let took = clock.measure {
            for q in all { for n in 0...q.count { _ = card(String(q.prefix(n)))?.title(locale: us); keys += 1 } }
        }
        #expect(took / keys < .milliseconds(5))
    }

    // MARK: - The dots

    private static let pictures: [DotField.Picture] = [
        .globe(from: nil, to: nil), .globe(from: nil, to: [35.7, 139.7]), .globe(from: [48.9, 2.4], to: [35.7, 139.7]),
        .globe(from: [40.4, -3.7], to: [-40.4, 176.3]), .globe(from: [90, 0], to: [-90, 0]), .globe(from: [51.5, -0.1], to: [51.5, -0.1]),
        .clock(seconds: 0, night: false), .clock(seconds: 86_399, night: true),
        .shares(count: 1, tip: 0), .shares(count: 4, tip: 1.0 / 6), .shares(count: 99, tip: 0.5), .shares(count: 0, tip: 0),
    ]
    private let room = CGRect(x: 404, y: 6, width: 216, height: 92)

    private func pixels(_ field: DotField) -> [UInt8] {
        var out = [UInt8](repeating: 1, count: 634 * 104 * 4)
        out.withUnsafeMutableBufferPointer { field.draw(into: $0.baseAddress!, width: 634, height: 104, rowBytes: 634 * 4, scale: 1) }
        return out
    }

    /// From any picture to the next they arrive, soon, and then stop: a settled card draws nothing.
    @Test func theDotsSettle() {
        let field = DotField()
        for (i, picture) in Self.pictures.enumerated() {
            #expect(field.show(picture, in: room, from: CGPoint(x: 317, y: 0)))
            var frames = 0
            while field.step(1.0 / 60), frames < 600 { frames += 1 }
            #expect(frames > 0 && frames < 150, "picture \(i) took \(frames) frames")
            let moved = pixels(field)
            #expect(moved.contains { $0 > 100 }, "picture \(i) is empty")
            #expect(!field.show(picture, in: room, from: .init(x: 0, y: 0)))
            // The same picture as going there directly (Reduce Motion).
            field.finish()
            #expect(pixels(field) == moved, "picture \(i)")
        }
    }

    /// Both cities can be seen, wherever they are.
    @Test func bothEndsShow() {
        let field = DotField(), all = Self.places.all
        var hidden: [String] = []
        for i in 0..<600 {
            let a = all[i * 37 % all.count], b = all[(i * 53 + 11) % all.count]
            guard a != b else { continue }
            let ends: [SIMD2<Double>] = [[a.latitude, a.longitude], [b.latitude, b.longitude]]
            field.show(.globe(from: ends[0], to: ends[1]), in: room, from: .zero)
            if ends.contains(where: { field.facing($0) < 0 }) { hidden.append("\(a.full) – \(b.full)") }
        }
        #expect(hidden.isEmpty)
    }

    /// A new key every few frames, an odd frame time, no room at all: never off into nowhere.
    @Test func theDotsTakeInterruptions() {
        let field = DotField()
        #expect(!field.step(1))
        for turn in 0..<40 {
            field.show(Self.pictures[turn * 5 % Self.pictures.count], in: turn % 9 == 4 ? CGRect(x: 0, y: 0, width: 0, height: 0) : room, from: CGPoint(x: 317, y: 0))
            for dt in [1.0 / 60, 0, 5, 1.0 / 120] { field.step(dt) }
            _ = pixels(field)
        }
        field.show(Self.pictures[0], in: room, from: CGPoint(x: 317, y: 0))
        var frames = 0
        while field.step(1.0 / 60), frames < 600 { frames += 1 }
        #expect(frames < 150)
    }
}
