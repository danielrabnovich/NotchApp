import Foundation
import Testing
@testable import NotchApp

/// Reading through messages in an app is a task for Guide, wherever it's asked.
struct SearchReadThroughTests {
    @Test(arguments: [
        "can you read through all my messages from Discord December 14 2026 in the robotics server and the \"dev\" channel and basically copy and summarize all the messages in detail",
        "summarize the messages in the general channel on slack from yesterday",
        "catch me up on #design in slack",
        "scroll through my telegram chat with Ana and give me a summary",
        "recap #announcements",
        "go through the whatsapp conversation from monday and write a summary",
    ]) func tasks(_ q: String) { #expect(RecallSearch.asksToReadThrough(q)) }

    @Test(arguments: [
        "send a message to dana on slack tomorrow", "the slack message i saw this morning", "earlier in slack someone mentioned a link",
        "reply yes to dave on slack", "set my status to away in slack", "how do i copy all messages in a discord channel",
        "summarize this article", "read the news", "what is a discord server", "copy the last message", "summarize my meeting notes",
        "write a summary of the channel tunnel's history", "catch me up on the news", "summarize the conversation around ai safety",
    ]) func others(_ q: String) { #expect(!RecallSearch.asksToReadThrough(q)) }

    @Test func collectAndReportTags() {
        #expect(GuideAction.parse("I'll read that day.\n[COLLECT:2026-12-14]")?.kind == .collect("2026-12-14"))
        #expect(GuideAction.parse("[COLLECT:2026-12-10..2026-12-14]")?.kind == .collect("2026-12-10..2026-12-14"))
        #expect(GuideAction.parse("[COLLECT:yesterday]") == nil)
        #expect(GuideAction.parse("[REPORT:Dev channel [Dec 14] | A detailed summary]")?.kind == .report(title: "Dev channel [Dec 14]", ask: "A detailed summary"))
    }

    @Test func theWriteUpKeepsEveryWord() {
        let made = GuideReport.document(title: "Dev", summary: "Short.", collected: [.init(place: "#dev", text: "[09:05] a\n\nb", entries: 2, note: nil)])
        #expect(made.contains("Short.") && made.contains("[09:05] a\n\nb") && made.contains("2 entries."))
    }
}
