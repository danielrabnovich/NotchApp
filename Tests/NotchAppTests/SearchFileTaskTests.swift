import Foundation
import Testing
@testable import NotchApp

/// A task on files typed into Search goes to Guide, not Recall.
struct SearchFileTaskTests {
    let opus = "find the files in my finder that are .opus extensions and rename them all to have just the title filament then an underscore then the number corresponding to their number in the series from 1 to 7 which is in the original title"

    @Test func fileTasksAreTasks() {
        #expect(RecallSearch.asksToChangeFiles(opus))
        #expect(RecallSearch.asksToChangeFiles("rename the screenshots on my desktop by date"))
        #expect(RecallSearch.asksToChangeFiles("move the pdfs in downloads into a new folder"))
        #expect(RecallSearch.asksToChangeFiles("organize my downloads"))
    }

    @Test func otherThingsAreNot() {
        #expect(!RecallSearch.asksToChangeFiles("how do I rename a file on mac"))
        #expect(!RecallSearch.asksToChangeFiles("move my 3pm to 4"))
        #expect(!RecallSearch.asksToChangeFiles("rename this playlist"))
        #expect(!RecallSearch.asksToChangeFiles("what did I see in Finder just now"))
        #expect(!RecallSearch.asksToChangeFiles("the pdf Sarah sent"))
    }

    @Test func justIsATimeOnlyNextToSeeing() {
        #expect(RecallSearch.resolveTime("to have just the title filament") == nil)
        #expect(RecallSearch.resolveTime("what did i see in finder just now")?.label == "just now")
        #expect(RecallSearch.resolveTime("the page i just looked at")?.label == "just now")
        #expect(RecallSearch.resolveTime("i was just reading about it")?.label == "just now")
    }
}
