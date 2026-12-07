import CoreGraphics
import Foundation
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

    @Test func theFirstTagWins() {
        let a = GuideAction.parse("Click Keys [CLICK:#4] and then later [CLICK:#9]")
        #expect(a?.kind == .click(4))
        #expect(a?.say == "Click Keys and then later")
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
