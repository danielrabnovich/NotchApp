import Testing
@testable import NotchApp

/// "Actually, use Guide": a follow-up that sends the last request somewhere else.
struct SearchRerouteTests {
    @Test func saysWhereToSendIt() {
        #expect(SearchReroute.parse("actually, use Guide") == .guide)
        #expect(SearchReroute.parse("use guide") == .guide)
        #expect(SearchReroute.parse("let Guide do it") == .guide)
        #expect(SearchReroute.parse("send it to guide") == .guide)
        #expect(SearchReroute.parse("Guide instead.") == .guide)
        #expect(SearchReroute.parse("no, try recall") == .route(.recall))
        #expect(SearchReroute.parse("actually check recall instead") == .route(.recall))
        #expect(SearchReroute.parse("search the web instead") == .route(.web))
        #expect(SearchReroute.parse("Actually, search my files") == .route(.files))
        #expect(SearchReroute.parse("try my notes") == .route(.notes))
        #expect(SearchReroute.parse("actually look in my calendar") == .route(.calendar))
        #expect(SearchReroute.parse("try github") == .route(.github))
        #expect(SearchReroute.parse("use my screen history") == .route(.recall))
    }

    @Test func otherRequestsStayRequests() {
        #expect(SearchReroute.parse("check my calendar") == nil)
        #expect(SearchReroute.parse("search the web for flights to paris") == nil)
        #expect(SearchReroute.parse("guide rails for kitchen drawers") == nil)
        #expect(SearchReroute.parse("how do I use recall") == nil)
        #expect(SearchReroute.parse("use the files app on iphone to unzip") == nil)
        #expect(SearchReroute.parse("open my notes") == nil)
        #expect(SearchReroute.parse("what's on my screen") == nil)
    }
}
