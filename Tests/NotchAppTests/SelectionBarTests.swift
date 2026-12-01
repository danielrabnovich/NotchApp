import Foundation
import Testing
@testable import NotchApp

/// What the bar over selected text shows, from what Settings saved.
@MainActor
struct SelectionBarTests {
    private func command(_ name: String) -> AICommand {
        AICommand(name: name, prompt: "p", icon: "wand.and.stars", output: .show)
    }

    @Test func idsRoundTrip() {
        let c = command("Fix")
        for item in SelectionBarItem.builtIns + [.command(c.id)] {
            #expect(SelectionBarItem(id: item.id) == item)
        }
        #expect(SelectionBarItem(id: "cmd:not-a-uuid") == nil)
        #expect(SelectionBarItem(id: "bogus") == nil)
    }

    @Test func untouchedBarIsTheBuiltInsAndFirstFourCommands() {
        let commands = (1...6).map { command("C\($0)") }
        let ids = SelectionBarItem.defaultIDs(commands: commands)
        #expect(ids.prefix(4) == ["ask", "copy", "search", "translate"])
        #expect(ids.count == 8)
        #expect(ids.last == SelectionBarItem.command(commands[3].id).id)
    }

    @Test func savedBarDropsDuplicatesDeletedCommandsAndOverflow() {
        let keep = command("Keep")
        let gone = UUID()
        let settings = AppSettings.shared
        let before = settings.selectionBarItems
        defer { settings.selectionBarItems = before }

        settings.selectionBarItems = ["copy", "copy", "cmd:" + gone.uuidString, "cmd:" + keep.id.uuidString, "junk", "task"]
        let items = SelectionBarItem.current(settings: settings, commands: [keep])
        #expect(items == [.copy, .command(keep.id), .addTask])

        settings.selectionBarItems = (0..<20).map { _ in "cmd:" + UUID().uuidString } + ["ask", "copy", "search", "task"]
        #expect(SelectionBarItem.current(settings: settings, commands: []).count == 4)

        let many = (0..<12).map { command("M\($0)") }
        settings.selectionBarItems = many.map { SelectionBarItem.command($0.id).id }
        #expect(SelectionBarItem.current(settings: settings, commands: many).count == SelectionBarItem.limit)
    }
}
