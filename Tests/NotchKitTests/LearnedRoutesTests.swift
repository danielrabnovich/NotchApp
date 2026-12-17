import Foundation
import Testing
@testable import NotchKit

@Suite struct LearnedRoutesTests {
    @Test func rewordingsAndTyposAreTheSameSearch() {
        #expect(LearnedRoutes.same("When did the Berlin Wall fall?", "when did teh berlin wall fall"))
        #expect(LearnedRoutes.same("my resume", "My Resume"))
        #expect(LearnedRoutes.same("photos of the eiffel tower", "photo of eiffel tower"))
    }

    @Test func askedDifferentlyIsADifferentSearch() {
        #expect(!LearnedRoutes.same("when did the berlin wall fall", "berlin wall fall"))
        #expect(!LearnedRoutes.same("berlin wall fall", "is my berlin wall fall on"))
        #expect(!LearnedRoutes.same("python workshop", "python workshop near me"))
    }

    @Test func differentWordsAreDifferentSearches() {
        #expect(!LearnedRoutes.same("my resume", "resume tips"))
        #expect(!LearnedRoutes.same("berlin wall", "berlin wall fall"))
        #expect(!LearnedRoutes.same("invoice from acme", "invoice from globex"))
    }

    @Test func oneExtraWordInALongerSearchStillMatches() {
        #expect(LearnedRoutes.same("budget spreadsheet for the kitchen remodel", "budget spreadsheet kitchen remodel 2026"))
    }

    @Test func latestChoiceWins() {
        let t0 = Date(timeIntervalSince1970: 0), t1 = Date(timeIntervalSince1970: 100)
        var learned = LearnedRoutes.adding("resume tips", route: "files", from: "web", to: [], now: t0)
        #expect(LearnedRoutes.route(for: "Resume tips", in: learned) == "files")
        learned = LearnedRoutes.adding("resume tips", route: "web", from: "files", to: learned, now: t1)
        #expect(learned.count == 1)
        #expect(LearnedRoutes.route(for: "resume tips", in: learned) == "web")
        #expect(LearnedRoutes.route(for: "my resume", in: learned) == nil)
    }

    @Test func keepsTheNewestWhenFull() {
        var learned: [LearnedRoute] = []
        let queries = ["apple pie", "banana bread", "cherry tart", "date loaf", "elderflower cordial"]
        for (i, q) in queries.enumerated() {
            learned = LearnedRoutes.adding(q, route: "web", from: nil, to: learned,
                                           now: Date(timeIntervalSince1970: Double(i)), limit: 3)
        }
        #expect(learned.count == 3)
        #expect(learned.map(\.query).sorted() == ["cherry tart", "date loaf", "elderflower cordial"])
    }
}
