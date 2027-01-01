import Foundation
import Testing
@testable import NotchApp

/// Steering Search from the bar, the way it's done: something was asked, typing takes its result away,
/// and the next words say what was wrong. Commands are only logged (debugDryRun), never run.
@MainActor
@Suite(.serialized) struct SearchSteeringTests {
    private func after(_ typed: String, _ check: () -> Void) {
        UserDefaults.standard.set(true, forKey: "debugDryRun")
        defer { UserDefaults.standard.removeObject(forKey: "debugDryRun"); SearchSuggestions.shared.clear() }
        AssistantStore.shared.ran([Command(action: .appendNote(typed), title: "Jot down", icon: "note.text")], for: typed)
        AssistantStore.shared.clear() // as typing the next thing does
        check()
    }
    private func rows(_ q: String) -> [Suggestion] {
        SearchSuggestions.shared.update(q)
        return SearchSuggestions.shared.items
    }

    @Test func correctionsReachTheLastRequest() {
        after("red panda diet") {
            for q in ["actually, use guide", "let guide do it", "guide instead"] {
                #expect(rows(q).first == .send("red panda diet", to: .guide), "\(q)")
            }
            for q in ["actually search the web", "no, i meant the web", "not my notes, the web", "try the web"] {
                #expect(rows(q).first == .send("red panda diet", to: .route(.web)), "\(q)")
            }
            #expect(rows("no i meant my files").first == .send("red panda diet", to: .route(.files)))
        }
    }

    @Test func aComplaintListsEveryOtherPlace() {
        after("red panda diet") {
            for q in ["that's not what i meant", "wrong", "try something else", "that's wrong", "no, that's not it", "not what I asked for."] {
                let sends = rows(q).compactMap { if case .send(let r, _) = $0 { r } else { nil } }
                #expect(sends.count >= 5 && Set(sends) == ["red panda diet"], "\(q): \(rows(q))")
                #expect(rows(q).last == .search(q))
            }
        }
    }

    @Test func aNewRequestIsNotACorrection() {
        after("red panda diet") {
            for q in ["wrong turn movie", "try guys youtube", "what is wrong with my car", "no country for old men", "web design trends",
                      "guide dogs for the blind", "i want my mtv", "something else by the kinks"] {
                #expect(!rows(q).contains { if case .send = $0 { true } else { false } }, "\(q)")
            }
        }
    }

    @Test func aNamedPlaceIsWhereItGoes() {
        #expect(SearchReroute.directed("search the web for cheap flights")?.place == .route(.web))
        #expect(SearchReroute.directed("search the web for cheap flights")?.request == "cheap flights")
        #expect(SearchReroute.directed("ask guide to open system settings")?.request == "open system settings")
        #expect(SearchReroute.directed("have guide clean up my downloads")?.place == .guide)
        #expect(SearchReroute.directed("Guide, where do I change my wallpaper")?.place == .guide)
        #expect(SearchReroute.directed("check my notes for the wifi password")?.place == .route(.notes))
        for q in ["let guide do it", "guide dogs", "check my notes", "search engine history", "use guide rails for a table saw",
                  "look for my keys", "check the web page"] {
            #expect(SearchReroute.directed(q) == nil, "\(q)")
        }
    }

    @Test func followUpsAreAboutTheAnswer() {
        for q in ["what about tomorrow", "and in celsius?", "why?", "make it shorter", "are you sure", "tell me more", "how about in french"] {
            #expect(SearchReroute.looksLikeFollowUp(q), "\(q)")
        }
        for q in ["why is the sky blue", "android phones", "sony headphones", "more than a feeling lyrics", "butter chicken recipe", "make a list"] {
            #expect(!SearchReroute.looksLikeFollowUp(q), "\(q)")
        }
    }

    /// The Mac's settings are the ones meant; NotchApp's are right under them, and first when they're named.
    @Test func settingsAreTheMacs() async throws {
        try await appsLoaded()
        let s = SearchSuggestions.shared
        defer { s.clear() }
        for q in ["sett", "setti", "settin", "setting", "settings", "Settings", "pref", "prefs", "preferences", "system s", "system settings", "system preferences", "open settings", "control panel"] {
            s.update(q)
            guard case .app(let app)? = s.items.first else { Issue.record("\(q): \(s.items.first?.id ?? "nothing")"); continue }
            #expect(app.name == "System Settings", "\(q)")
            #expect(s.items.contains(.search(q)))
            if ["sett", "setting", "settings", "preferences"].contains(q) { #expect(s.items.dropFirst().first == .command(CommandParser.notchSettings), "\(q)") }
        }
        for q in ["notch settings", "notchapp settings", "show settings"] {
            s.update(q)
            #expect(s.items.first == .command(CommandParser.notchSettings), "\(q)")
        }
        s.update("settings glances")
        if case .command(let c)? = s.items.first { #expect(c.title == "Glances Settings") } else { Issue.record("no page") }
        for q in ["settings for minecraft server", "system of a down", "set"] {
            s.update(q)
            if case .command? = s.items.first { Issue.record("\(q)") }
        }
    }

    @Test func undoingANoteTakesOnlyItsLine() {
        #expect(CommandCenter.removing("milk", from: "eggs\nmilk") == "eggs")
        #expect(CommandCenter.removing("milk", from: "milk") == "")
        #expect(CommandCenter.removing("milk", from: "milk\neggs\nmilk") == "milk\neggs")
        #expect(CommandCenter.removing("milk", from: "oat milk") == "oat milk")
    }

    @Test func nothingErasesRecallByAccident() {
        for q in ["forget that", "forget everything", "forget it"] { #expect(CommandParser.parse(q).isEmpty, "\(q)") }
    }

    @Test func textInTheRequestIsWorkedOnThere() {
        for q in ["fix the grammar: him and me goes", "what's wrong with this code: SELECT * FORM users", "make this nicer: no"] {
            #expect(Router.givesText(q) && !Router.isAboutScreen(q), "\(q)")
        }
        for q in ["fix this", "tasks: milk, eggs", "star wars: a new hope", "explain this error", "https://a.com/x"] {
            #expect(!Router.givesText(q), "\(q)")
        }
    }

    @Test func aPastedPageStillFitsASearch() {
        let page = String(repeating: "lorem ipsum dolor ", count: 2000)
        #expect(Router.searchable(page).count <= 240)
        #expect(Router.clipped(page).count < 1400)
    }

    /// Guide works on the Mac, so a message from the phone never starts it.
    @Test func aPhoneMessageNeverStartsGuide() async {
        for q in ["ask guide to open system settings", "rename the screenshots on my desktop by date", "click the blue button"] {
            var last: AssistantStore.Job?
            await AssistantStore.shared.runForChat(q, conversation: nil, allowScreen: false) { last = $0 }.value
            #expect(last?.state == .failed(AssistantStore.guideFromPhone), "\(q)")
        }
        #expect(GuideStore.shared.phase == .idle)
    }
}
