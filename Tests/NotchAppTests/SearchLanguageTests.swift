import Foundation
import Testing
@testable import NotchApp

/// Language requests typed into Search, in any language, are text work for the model: never the
/// screen, a note, or nothing.
@MainActor
@Suite struct SearchLanguageTests {
    @Test func translationsInOtherLanguages() {
        #expect(LanguageAsk.parse("Переведи гады на english") == .translate("гады", to: "English"))
        #expect(LanguageAsk.parse("переведи гады на английский") == .translate("гады", to: "English"))
        #expect(LanguageAsk.parse("переведи «good morning» на русский") == .translate("good morning", to: "Russian"))
        #expect(LanguageAsk.parse("переведи привет") == .translate("привет", to: "English"))
        #expect(LanguageAsk.parse("traduce buenos días al inglés") == .translate("buenos días", to: "English"))
        #expect(LanguageAsk.parse("übersetze guten Morgen ins englisch") == .translate("guten Morgen", to: "English"))
        #expect(LanguageAsk.parse("traduis bonjour en anglais") == .translate("bonjour", to: "English"))
        #expect(LanguageAsk.parse("пожалуйста, переведи кот на немецкий") == .translate("кот", to: "German"))
    }

    @Test func askedWhole() {
        if case .ask(_, let title)? = LanguageAsk.parse(#"transliterate "GADI" from russian to english"#) {
            #expect(title == "Transliterate")
        } else { Issue.record("transliterate not caught") }
        if case .ask(_, let title)? = LanguageAsk.parse("translate gadi from russian to english") {
            #expect(title == "Translate to English")
        } else { Issue.record("translate … from russian not caught") }
        if case .ask? = LanguageAsk.parse("can you romanize こんにちは") {} else { Issue.record("romanize") }
        if case .ask? = LanguageAsk.parse("how do you say thank you in japanese") {} else { Issue.record("how do you say") }
        if case .ask? = LanguageAsk.parse("как сказать спасибо по-японски") {} else { Issue.record("как сказать") }
    }

    @Test func leftToOtherRules() {
        // English "translate X to Y" stays the command bar's own parser (which also reads the clipboard).
        #expect(LanguageAsk.parse("translate hola to english") == nil)
        #expect(LanguageAsk.parse("translate to french") == nil)
        #expect(LanguageAsk.parse("transliterate") == nil)
        #expect(LanguageAsk.parse("how do you say no to your boss") == nil)
        #expect(LanguageAsk.parse("translation services near me") == nil)
        #expect(LanguageAsk.parse("перевод денег в сбербанк") == nil)
    }

    @Test func searchRunsThemAsCommands() {
        for q in ["Переведи гады на english", #"transliterate "GADI" from russian to english"#, "translate hola to english"] {
            let instant = AssistantStore.instantCommands(q)
            #expect(instant.count == 1 && instant[0].runsWithoutReview, "\(q): \(instant.map(\.title))")
            switch instant.first?.action {
            case .translate?, .askLanguage?: break
            default: Issue.record("\(q) isn't a language command")
            }
        }
    }

    /// No request in the routing cases became a language command unless it is one.
    @Test func routingCasesUntouched() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/routing/layers.tsv")
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        #expect(lines.count > 100)
        for line in lines {
            let cols = line.split(separator: "\t").map(String.init)
            let q = cols.first ?? ""
            if cols.count > 1, cols[1].contains("INSTANT") { continue }
            for c in AssistantStore.instantCommands(q) {
                if case .askLanguage = c.action { Issue.record("\(q) → \(c.title)") }
                if case .translate = c.action, !q.lowercased().hasPrefix("translate") { Issue.record("\(q) → \(c.title)") }
            }
        }
    }

    @Test func screenNeedsSomethingToPointAt() {
        #expect(!Router.pointsAtScreen("Переведи гады на english"))
        #expect(!Router.pointsAtScreen("capital of australia"))
        #expect(Router.pointsAtScreen("what does this error mean"))
        #expect(Router.pointsAtScreen("переведи это"))
        #expect(Router.pointsAtScreen("summarize the page"))
    }

    @Test func notesOnlyWhenAsked() {
        #expect(!Router.asksToKeep(#"transliterate "GADI" from russian to english"#))
        #expect(!Router.asksToKeep("capital of australia"))
        #expect(Router.asksToKeep("jot down call the bank"))
        #expect(Router.asksToKeep("note that the wifi password changed"))
        #expect(Router.asksToKeep("remember my locker is 42"))
        #expect(Router.asksToKeep("запиши купить молоко"))
    }
}
