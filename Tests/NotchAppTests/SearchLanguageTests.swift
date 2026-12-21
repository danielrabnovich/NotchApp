import Foundation
import Testing
@testable import NotchApp

/// Language requests typed into Search, in any listed language, are text work for the model: never the
/// screen, a note, or nothing. (More cases, written apart from the code: scripts/routing/language-heldout*.tsv.)
@MainActor
@Suite struct SearchLanguageTests {
    private func title(_ q: String) -> String? {
        if case let .ask(_, title)? = LanguageAsk.parse(q) { return title } else { return nil }
    }

    @Test func spotsThemAndNamesTheLanguage() {
        #expect(title("переведи на испанский слово подушка") == "Translate to Spanish")
        #expect(title("traduce al francés: ¿dónde está el baño?") == "Translate to French")
        #expect(title("übersetze ins Russische: Wie geht's?") == "Translate to Russian")
        #expect(title("переклади дякую на німецьку") == "Translate to German")
        #expect(title("translate privet from russian") == "Translate")
        #expect(title("transliterate Санкт-Петербург") == "Transliterate")
        #expect(title("how do you spell Чайковский in english") == "Say it in English")
        #expect(title("как будет спасибо по-китайски") == "Say it in Chinese")
        #expect(title("переведи good luck") == "Translate")
    }

    @Test func leavesOthers() {
        #expect(LanguageAsk.parse("translate hola") == nil)            // the command bar's own: into English
        #expect(LanguageAsk.parse("translate to french") == nil)       // the clipboard, into French
        #expect(LanguageAsk.parse("переведи будильник на 7 утра") == nil)
        #expect(LanguageAsk.parse("переведи 200 баксов брату") == nil)
        #expect(LanguageAsk.parse("перевод денег на карту") == nil)
        #expect(LanguageAsk.parse("how do you say no to your boss") == nil)
        #expect(LanguageAsk.parse("transliterate") == nil)
    }

    /// The request from the bug report (2026-12-21), as typed.
    @Test func reportedRequests() {
        for q in ["Переведи гады на english", #"transliterate "GADI" from russian to english"#] {
            let instant = AssistantStore.instantCommands(q)
            #expect(instant.count == 1 && instant[0].runsWithoutReview, "\(q): \(instant.map(\.title))")
            if case .askLanguage? = instant.first?.action {} else { Issue.record("\(q) isn't a language request") }
        }
    }

    @Test func oldEnglishParser() {
        if case let .translate(text, to)? = AssistantStore.instantCommands("translate hola to english").first?.action {
            #expect(text == "hola" && to == "English")
        } else if case .askLanguage? = AssistantStore.instantCommands("translate hola to english").first?.action {
        } else { Issue.record("translate hola to english") }
        #expect(AssistantStore.instantCommands("translate this").isEmpty)
        #expect(AssistantStore.instantCommands("translate html to markdown").isEmpty)
    }

    /// No request in the routing cases became a language command unless it is one.
    @Test func routingCasesUntouched() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/routing/layers.tsv")
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        #expect(lines.count > 100)
        for line in lines {
            let cols = line.split(separator: "\t").map(String.init)
            if cols.count > 1, cols[1].contains("INSTANT") { continue }
            for c in AssistantStore.instantCommands(cols[0]) {
                if case .askLanguage = c.action { Issue.record("\(cols[0]) → \(c.title)") }
                if case .translate = c.action, !cols[0].lowercased().hasPrefix("translate") { Issue.record("\(cols[0]) → \(c.title)") }
            }
        }
    }

    @Test func screenNeedsSomethingToPointAt() {
        #expect(!Router.pointsAtScreen("переведи кошка на английский"))
        #expect(!Router.pointsAtScreen("capital of australia"))
        #expect(Router.pointsAtScreen("what does this error mean"))
        #expect(Router.pointsAtScreen("переведи это"))
        #expect(Router.pointsAtScreen("summarize the page"))
    }

    @Test func notesOnlyWhenAsked() {
        #expect(!Router.asksToKeep("transliterate privet from russian"))
        #expect(!Router.asksToKeep("capital of australia"))
        #expect(Router.asksToKeep("jot down call the bank"))
        #expect(Router.asksToKeep("note that the wifi password changed"))
        #expect(Router.asksToKeep("remember my locker is 42"))
        #expect(Router.asksToKeep("запиши купить молоко"))
    }
}
