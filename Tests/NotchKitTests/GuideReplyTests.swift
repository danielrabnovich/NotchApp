import Testing
@testable import NotchKit

@Suite struct GuideReplyTests {
    @Test func tagAfterFullStopBelongsToThatSentence() {
        let s = GuideReply.segments("Open the View menu. [POINT:#3] Then pick Show Sidebar.", final: true)
        #expect(s == [GuideSegment(text: "Open the View menu.", points: [.element(3)]),
                      GuideSegment(text: "Then pick Show Sidebar.")])
    }

    @Test func tagBeforeCommaLeavesNoGap() {
        let s = GuideReply.segments("Click Displays in the sidebar [POINT:#18], then pick one.", final: true)
        #expect(s.map(\.text) == ["Click Displays in the sidebar, then pick one."])
    }

    @Test func tagInsideSentence() {
        let s = GuideReply.segments("Click Export [POINT:#12] and choose PDF.", final: true)
        #expect(s.count == 1)
        #expect(s[0].points == [.element(12)])
        #expect(GuideReply.readable("Click Export [POINT:#12] and choose PDF.") == "Click Export and choose PDF.")
    }

    @Test func spotWithLabelAndScreen() {
        let s = GuideReply.segments("It's up here. [POINT:1100, 42:color inspector:screen2]", final: true)
        #expect(s == [GuideSegment(text: "It's up here.", points: [.spot(x: 1100, y: 42, label: "color inspector")])])
    }

    @Test func noneIsIgnored() {
        let s = GuideReply.segments("HTML is the skeleton of a page. [POINT:none]", final: true)
        #expect(s == [GuideSegment(text: "HTML is the skeleton of a page.")])
        #expect(GuideReply.readable("HTML is the skeleton of a page. [POINT:none]") == "HTML is the skeleton of a page.")
    }

    @Test func streamingHoldsBackUnsettledSentence() {
        // The full stop is there but a tag may follow: held.
        #expect(GuideReply.segments("Open the View menu.", final: false).isEmpty)
        // Half a tag: still held.
        #expect(GuideReply.segments("Open the View menu. [POINT:#", final: false).isEmpty)
        // Something after it: settled, with its tag.
        #expect(GuideReply.segments("Open the View menu. [POINT:#3] Then", final: false)
                == [GuideSegment(text: "Open the View menu.", points: [.element(3)])])
        #expect(GuideReply.readable("Open the View menu. [POIN") == "Open the View menu.")
    }

    @Test func numbersAndDecimalsDontSplit() {
        let s = GuideReply.segments("Set it to 1.5 and press Save. Done!", final: true)
        #expect(s.map(\.text) == ["Set it to 1.5 and press Save.", "Done!"])
        let steps = GuideReply.segments("1. Open Settings.\n2. Pick General.", final: true)
        #expect(steps.map(\.text) == ["1. Open Settings.", "2. Pick General."])
    }

    @Test func bareNumberIsAnElement() {
        #expect(GuideReply.point(from: "[POINT:7]") == .element(7))
        #expect(GuideReply.point(from: "[point: #42]") == .element(42))
        #expect(GuideReply.point(from: "[POINT:none]") == nil)
    }

    @Test func tagOnlyReply() {
        #expect(GuideReply.segments("[POINT:#4]", final: true) == [GuideSegment(text: "", points: [.element(4)])])
    }

    @Test func speakableDropsMarkdown() {
        #expect(GuideReply.speakable("Press **Save** in `File`.") == "Press Save in File.")
    }

    @Test func walkthroughTagsAreNeitherSaidNorPoints() {
        let raw = "Click Larger Text [POINT:#25]. [NEXT]"
        #expect(GuideReply.flow(raw) == .next)
        #expect(GuideReply.readable(raw) == "Click Larger Text.")
        #expect(GuideReply.segments(raw, final: true) == [GuideSegment(text: "Click Larger Text.", points: [.element(25)])])
        #expect(GuideReply.flow("That's it, the text is bigger now. [done]") == .done)
        #expect(GuideReply.flow("HTML is the skeleton of a page.") == .none)
    }

    @Test func halfStreamedFlowTagIsHidden() {
        #expect(GuideReply.readable("Click Save. [NE") == "Click Save.")
    }

    @Test func clickTagPressesOnlyNumberedControls() {
        let s = GuideReply.segments("I'll open Displays for you. [CLICK:#18] [NEXT]", final: true)
        #expect(s == [GuideSegment(text: "I'll open Displays for you.", points: [.press(18)])])
        #expect(GuideReply.point(from: "[CLICK:640,212:save]") == nil)
        #expect(GuideReply.readable("Done [CLICK:#4].") == "Done.")
    }

    @Test func agentTagHandsOffAndIsNotSaid() {
        let raw = "I'll put an agent on that and tell you when it's done. [AGENT: Japan travel adapters | Find the three best-reviewed travel adapters for Japan under $30, with links.]"
        #expect(GuideReply.readable(raw) == "I'll put an agent on that and tell you when it's done.")
        #expect(GuideReply.agent(raw)?.title == "Japan travel adapters")
        #expect(GuideReply.agent(raw)?.task == "Find the three best-reviewed travel adapters for Japan under $30, with links.")
        #expect(GuideReply.segments(raw, final: true).map(\.text) == ["I'll put an agent on that and tell you when it's done."])
        #expect(GuideReply.agent("Click Save. [POINT:#3]") == nil)
        #expect(GuideReply.readable("On it. [AGENT: Summ") == "On it.")
    }

    @Test func agentCommandsAreReadAndNotSaid() {
        let raw = "Here's what it made. [AGENT OPEN:1] And I've stopped the other one. [agent stop: 2]"
        #expect(GuideReply.agentCommands(raw) == [.open(1), .stop(2)])
        #expect(GuideReply.readable(raw) == "Here's what it made. And I've stopped the other one.")
        #expect(GuideReply.agent(raw) == nil)
    }
}
