import Testing
@testable import NotchApp

/// Where Search goes when the model can't say (none set up, or its reply wasn't JSON).
@MainActor
struct RouterFallbackTests {
    private func route(_ query: String) -> AssistantStore.Route { Router.understandWithoutAI(query).route }

    @Test func wordAloneIsNotAWordDocument() {
        #expect(route("Reply with just the word ok") == .web)
        #expect(route("what's a word for happy") == .web)
        #expect(route("answer in one word: is the sky blue") == .web)
    }

    @Test func wordDocumentsStillAreFiles() {
        #expect(route("the word doc about pricing") == .files)
        #expect(route("microsoft word files from last week") == .files)
        #expect(Router.understandWithoutAI("word document for the grant").plan.kinds == ["word"])
        #expect(route("my resume") == .files)
        #expect(route("the pdf about taxes") == .files)
    }

    @Test func otherRoutesUnchanged() {
        #expect(route("weather tomorrow in paris") == .weather)
        #expect(route("what's on my calendar today") == .calendar)
        #expect(route("what is the capital of australia") == .web)
    }
}
