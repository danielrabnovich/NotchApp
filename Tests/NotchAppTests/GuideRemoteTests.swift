import CoreGraphics
import Foundation
import NotchKit
import NotchSync
import Testing
@testable import NotchApp

/// Reading Guide's next action out of the model's reply, and the keys it can press.
struct GuideActionTests {
    @Test func aClickWithItsSentence() {
        let a = GuideAction.parse("Click Integrations in the tabs at the top.\n[CLICK:#14]")
        #expect(a == GuideAction(say: "Click Integrations in the tabs at the top.", kind: .click(14)))
    }

    @Test func aSpotInThePicture() {
        let a = GuideAction.parse("Click the plus.\n[CLICK:812, 344:Add key]")
        #expect(a?.kind == .clickSpot(x: 812, y: 344, label: "Add key"))
    }

    @Test func typingKeepsColonsAndBrackets() {
        let a = GuideAction.parse("Name the key.\n[TYPE:#7:NotchApp uploads: CI [main]]")
        #expect(a?.kind == .type(7, "NotchApp uploads: CI [main]"))
    }

    @Test func typingWithoutAListedField() {
        // A spot in the picture, for a field the list missed (Gmail's compose fields).
        #expect(GuideAction.parse("[TYPE:712, 409:Guide test]")?.kind == .typeSpot(x: 712, y: 409, text: "Guide test"))
        // Where the cursor is, with \n as new lines; colons in the text stay.
        #expect(GuideAction.parse("[TYPE:Hi,\\nThis is a test]")?.kind == .typeHere("Hi,\nThis is a test"))
        #expect(GuideAction.parse("[TYPE:Re: lunch]")?.kind == .typeHere("Re: lunch"))
        #expect(GuideAction.parse("[TYPE:#4:one\\ntwo]")?.kind == .type(4, "one\ntwo"))
    }

    @Test func dragsMenusAndHeldKeys() {
        #expect(GuideAction.parse("Move it.\n[DRAG:#3:#9]")?.kind == .drag(.element(3), to: .element(9)))
        #expect(GuideAction.parse("[DRAG:#3:420,610]")?.kind == .drag(.element(3), to: .point(420, 610)))
        #expect(GuideAction.parse("[DRAG:120, 300:420,610]")?.kind == .drag(.point(120, 300), to: .point(420, 610)))
        #expect(GuideAction.parse("[RIGHTCLICK:#7]")?.kind == .rightClick(.element(7)))
        #expect(GuideAction.parse("[DOUBLECLICK:640,220:Receipts]")?.kind == .doubleClick(.point(640, 220)))
        #expect(GuideAction.parse("Add it to the selection.\n[CLICK:#5:command]")?.kind == .clickHolding(5, keys: "command"))
        // A label after a click's spot isn't keys.
        #expect(GuideAction.parse("[CLICK:400,300:Save]")?.kind == .clickSpot(x: 400, y: 300, label: "Save"))
        #expect(GuideAction.parse("[DRAG:#3]") == nil)
    }

    @Test func keysScrollsAndOpens() {
        #expect(GuideAction.parse("[KEY:command+l]")?.kind == .key("command+l"))
        #expect(GuideAction.parse("More below. [SCROLL:#3:down]")?.kind == .scroll(3, down: true))
        #expect(GuideAction.parse("[SCROLL:#3:up]")?.kind == .scroll(3, down: false))
        #expect(GuideAction.parse("Go there directly.\n[OPEN:https://appstoreconnect.apple.com/access/integrations/api]")?.kind
            == .open("https://appstoreconnect.apple.com/access/integrations/api"))
        #expect(GuideAction.parse("Loading.\n[WAIT]")?.kind == .wait)
    }

    @Test func questionsHandOffsAndDone() {
        #expect(GuideAction.parse("[ASK:Which team should the key be for?]")?.kind == .ask("Which team should the key be for?"))
        #expect(GuideAction.parse("It wants your password.\n[HANDOFF:Sign in to App Store Connect]")?.kind
            == .handoff("Sign in to App Store Connect"))
        let done = GuideAction.parse("All set.\n[DONE:The key is in Downloads as AuthKey_ABC123.p8]")
        #expect(done?.kind == .done("The key is in Downloads as AuthKey_ABC123.p8"))
        #expect(done?.say == "All set.")
    }

    /// Which of two tags is the model's own can't be told, so neither is acted on.
    @Test func severalTagsAreRefused() {
        #expect(GuideAction.parse("Click Keys [CLICK:#4] and then later [CLICK:#9]") == nil)
        #expect(GuideAction.read("Click Keys.\n[CLICK:#4]\n[CLICK:#9]") == .failure(.several))
    }

    @Test func aMissingSentenceGetsOne() {
        #expect(GuideAction.parse("[KEY:return]")?.say == "Press return.")
    }

    @Test func noTagOrABadOne() {
        #expect(GuideAction.parse("I think you should click Integrations.") == nil)
        #expect(GuideAction.parse("[CLICK:Integrations]") == nil)
        #expect(GuideAction.parse("[TYPE:#x:hello]") == nil)
        // Words that start like a tag aren't one.
        #expect(GuideAction.parse("[KEYBOARD] [DONE:ok]")?.kind == .done("ok"))
    }

    @Test func keyCombos() {
        #expect(GuideHands.parse("command+shift+n")?.0 == 45)
        #expect(GuideHands.parse("command+shift+n")?.1 == [.maskCommand, .maskShift])
        #expect(GuideHands.parse("Return")?.0 == 36)
        #expect(GuideHands.parse("cmd+l")?.0 == 37)
        #expect(GuideHands.parse("f5")?.0 == 96)
        #expect(GuideHands.parse("hyper+x") == nil)
        #expect(GuideHands.parse("banana") == nil)
    }

    @Test func webAddresses() {
        #expect(GuideHands.webAddress("https://appstoreconnect.apple.com")?.host == "appstoreconnect.apple.com")
        #expect(GuideHands.webAddress("appstoreconnect.apple.com/access")?.absoluteString == "https://appstoreconnect.apple.com/access")
        #expect(GuideHands.webAddress("Safari") == nil)
        #expect(GuideHands.webAddress("System Settings") == nil)
    }

    @Test func answersRoundTrip() {
        let answer = GuideAnswer(run: UUID(), step: 3, decision: .reply, text: "the personal team")
        #expect(GuideAnswer.from(answer.json) == answer)
        #expect(GuideAnswer.from("not json") == nil)
    }
}

/// Guide's file moves, in a stand-in home folder.
@Suite(.serialized)
struct GuideFilesTests {
    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("guide-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Mail"), withIntermediateDirectories: true)
        GuideFiles.home = home.standardizedFileURL
        return home
    }

    private func file(_ home: URL, _ name: String, daysAgo: Double) throws {
        let url = home.appendingPathComponent("Downloads/\(name)")
        try Data("x".utf8).write(to: url)
        let date = Date().addingTimeInterval(-daysAgo * 86400)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }

    @Test func findsThisWeeksPDFsByDate() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try file(home, "Uber Trip Receipt.pdf", daysAgo: 0.1)
        try file(home, "Receipt - Blue Bottle Coffee.pdf", daysAgo: 1)
        try file(home, "Receipt - Corner Hardware.pdf", daysAgo: 35)
        try file(home, "notes.txt", daysAgo: 1)
        let found = try GuideFiles.find(in: "~/Downloads", pattern: "*.pdf", age: "7d")
        #expect(found.count == 2)
        #expect(found.first?.hasPrefix("~/Downloads/Uber Trip Receipt.pdf") == true)
        #expect(!found.contains { $0.contains("Corner Hardware") })
    }

    @Test func makesAFolderAndMovesIntoIt() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try file(home, "a.pdf", daysAgo: 0)
        try file(home, "b.pdf", daysAgo: 0)
        #expect(try GuideFiles.makeFolder("~/Desktop/Receipts") == "Made the folder ~/Desktop/Receipts")
        #expect(try GuideFiles.makeFolder("~/Desktop/Receipts") == "~/Desktop/Receipts was already there")
        let moved = try GuideFiles.move(["~/Downloads/a.pdf", "~/Downloads/b.pdf", "~/Downloads/gone.pdf"], into: "~/Desktop/Receipts")
        #expect(moved.hasPrefix("Moved 2 to ~/Desktop/Receipts"))
        #expect(moved.contains("gone.pdf (not found)"))
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Desktop/Receipts/a.pdf").path))
        // Never over a file that's there.
        try file(home, "a.pdf", daysAgo: 0)
        #expect(try GuideFiles.move(["~/Downloads/a.pdf"], into: "~/Desktop/Receipts").contains("a.pdf (already there)"))
        #expect(try GuideFiles.rename("~/Downloads/a.pdf", to: "c.pdf") == "Renamed a.pdf to c.pdf")
        #expect(throws: GuideFiles.Failure.self) { try GuideFiles.rename("~/Downloads/c.pdf", to: "../escape.pdf") }
    }

    @Test func staysInTheHomeFolderAndOutOfLibrary() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(throws: GuideFiles.Failure.self) { try GuideFiles.url("/etc/hosts") }
        #expect(throws: GuideFiles.Failure.self) { try GuideFiles.url("~/Library/Mail") }
        #expect(throws: GuideFiles.Failure.self) { try GuideFiles.url("~/Downloads/../../outside") }
        #expect(throws: GuideFiles.Failure.self) { try GuideFiles.url("Downloads/a.pdf") }
        #expect(throws: GuideFiles.Failure.self) { try GuideFiles.move(["~/Downloads/a.pdf"], into: "~/Nope") }
    }

    @Test func fileTagsParse() {
        #expect(GuideAction.parse("[FIND:~/Downloads:*.pdf:7d]")?.kind == .find(folder: "~/Downloads", pattern: "*.pdf", age: "7d"))
        #expect(GuideAction.parse("[FIND:~/Desktop]")?.kind == .find(folder: "~/Desktop", pattern: nil, age: nil))
        #expect(GuideAction.parse("[MKDIR:~/Desktop/Receipts]")?.kind == .makeFolder("~/Desktop/Receipts"))
        #expect(GuideAction.parse("Move them.\n[MOVE:~/Desktop/Receipts:~/Downloads/Uber Trip Receipt.pdf|~/Downloads/Receipt - Blue Bottle Coffee.pdf]")?.kind
            == .move(["~/Downloads/Uber Trip Receipt.pdf", "~/Downloads/Receipt - Blue Bottle Coffee.pdf"], into: "~/Desktop/Receipts", copy: false))
        #expect(GuideAction.parse("[COPY:~/Desktop:~/Downloads/a [1].pdf]")?.kind == .move(["~/Downloads/a [1].pdf"], into: "~/Desktop", copy: true))
        #expect(GuideAction.parse("[RENAME:~/Desktop/a.pdf:Receipt.pdf]")?.kind == .rename("~/Desktop/a.pdf", to: "Receipt.pdf"))
        #expect(GuideAction.parse("[TRASH:~/Downloads/old.pdf]")?.kind == .trash(["~/Downloads/old.pdf"]))
        #expect(GuideAction.parse("[MOVE:~/Desktop]") == nil)
    }
}

struct GuideAppLookupTests {
    @MainActor @Test func findsAppsWhereverTheyLive() {
        #expect(GuideHands.application(named: "Finder")?.path.hasSuffix("Finder.app") == true)
        #expect(GuideHands.application(named: "Calculator")?.path.hasSuffix("Calculator.app") == true)
        #expect(GuideHands.application(named: "Terminal.app") != nil)
        #expect(GuideHands.application(named: "No Such App 123") == nil)
        // A folder isn't a web address (it opens in Finder instead).
        #expect(GuideHands.webAddress("~/Desktop/Receipts") == nil)
        #expect(GuideHands.webAddress("file:///Users/x/Desktop") == nil)
    }
}

/// Guide's file lists on the Mac (OK'd as a whole): in the same serialized suite, as they share
/// `GuideFiles.home`.
extension GuideFilesTests {
    @MainActor @Test func renamesSevenOpusFilesAfterTheOK() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for n in 1...7 { try file(home, "filament-episode-0\(n) [yt\(n)].opus", daysAgo: 0) }
        try file(home, "Filament 7.opus", daysAgo: 0) // already taken: that one is skipped, never replaced
        let tags = (1...7).map { GuideReply.FileTag.rename("~/Downloads/filament-episode-0\($0) [yt\($0)].opus", to: "Filament \($0)") }
        let job = try #require(GuideFileJob.plan(tags))
        #expect(job.changes.count == 7)
        #expect(job.doable.count == 6)
        #expect(job.changes[0].target.lastPathComponent == "Filament 1.opus") // the extension is kept
        #expect(job.changes[6].problem == "Filament 7.opus is already there")
        // Nothing changes before the OK.
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Downloads/filament-episode-01 [yt1].opus").path))
        #expect(job.actionTitle == "Rename 6 files")

        let result = job.apply()
        #expect(result == "Done: renamed 6 files in ~/Downloads. Skipped 1.")
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Downloads").path))
        #expect(names.isSuperset(of: (1...7).map { "Filament \($0).opus" }))
        #expect(names.contains("filament-episode-07 [yt7].opus"))

        #expect(job.undo() == "Undone. Everything is back as it was.")
        let back = Set(try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Downloads").path))
        #expect(back.isSuperset(of: (1...7).map { "filament-episode-0\($0) [yt\($0)].opus" }))
        #expect(back.contains("Filament 7.opus"))
    }

    @MainActor @Test func refusesClashesEscapesAndOddNames() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try file(home, "a.opus", daysAgo: 0)
        try file(home, "b.opus", daysAgo: 0)
        let job = try #require(GuideFileJob.plan([
            .rename("~/Downloads/a.opus", to: "Same.opus"),
            .rename("~/Downloads/b.opus", to: "Same.opus"),        // two to one name
            .rename("~/Downloads/a.opus", to: "Again.opus"),       // the same file twice
            .rename("~/Downloads/gone.opus", to: "x.opus"),        // not there
            .rename("~/Library/Mail", to: "x"),                    // ~/Library
            .rename("/etc/hosts", to: "x"),                        // outside home
            .rename("~/Downloads/b.opus", to: "../up.opus"),       // a path, not a name
            .find(folder: "~/Downloads", pattern: nil, age: nil),  // not a change
        ]))
        #expect(job.changes.count == 7)
        #expect(job.doable.count == 1)
        #expect(job.changes[1].problem == "Another file above gets that name")
        #expect(job.changes[2].problem == "Already changed above")
        #expect(job.changes[3].problem == "It isn't there")
        #expect(job.changes[4].problem?.contains("Library") == true)
        #expect(job.changes[5].problem?.contains("outside the home folder") == true)
        #expect(job.changes[6].problem != nil)
        #expect(GuideFileJob.plan([.find(folder: "~/Downloads", pattern: nil, age: nil)]) == nil)
    }

    @MainActor @Test func movesIntoANewFolderAndCancelChangesNothing() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try file(home, "a.opus", daysAgo: 0)
        let tags: [GuideReply.FileTag] = [.makeFolder("~/Music/Filament"), .move(["~/Downloads/a.opus"], into: "~/Music/Filament")]
        let cancelled = try #require(GuideFileJob.plan(tags))
        cancelled.cancel()
        #expect(cancelled.apply() == "Cancelled. Nothing was changed.")
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Music").path))

        let job = try #require(GuideFileJob.plan(tags))
        #expect(job.apply() == "Done: moved 1 file in ~/Music/Filament.")
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Music/Filament/a.opus").path))
        job.undo()
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Downloads/a.opus").path))
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Music/Filament").path))
    }
}

/// Guide doing a task on the Mac: READ, and what a spoken answer to a waiting step means.
@MainActor
struct GuideMacRunTests {
    @Test func readReadsThePage() {
        let a = GuideAction.parse("The prices are further down, so I'll read the whole page.\n[READ]")
        #expect(a == GuideAction(say: "The prices are further down, so I'll read the whole page.", kind: .read))
    }

    @Test func spokenAnswers() {
        #expect(GuideRemote.decision(for: "Yes.") == .approve)
        #expect(GuideRemote.decision(for: "yeah go ahead") == .approve)
        #expect(GuideRemote.decision(for: "OK") == .approve)
        #expect(GuideRemote.decision(for: "No") == .skip)
        #expect(GuideRemote.decision(for: "don't send it") == .skip)
        #expect(GuideRemote.decision(for: "Stop") == .stop)
        #expect(GuideRemote.decision(for: "cancel that") == .stop)
        #expect(GuideRemote.decision(for: "Done") == .didIt)
        #expect(GuideRemote.decision(for: "Yes, go ahead.") == .approve)
        #expect(GuideRemote.decision(for: "No, don't submit it.") == .skip)
        #expect(GuideRemote.decision(for: "Don’t.") == .skip)
        #expect(GuideRemote.decision(for: "Yes, but use the small size") == .reply)
        #expect(GuideRemote.decision(for: "use the work account instead") == .reply)
        #expect(GuideRemote.decision(for: "the blue one, the one with free shipping and next day delivery please") == .reply)
    }
}
