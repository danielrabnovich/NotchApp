import Foundation
import NotchKit
import Testing
@testable import NotchApp

/// Search's word rules catching requests that only share a word with them (found with `routecheck`).
@MainActor
struct SearchRoutingTrapsTests {
    @Test func partsOnlyForAPartsList() {
        for q in ["find the part of the movie where they escape", "get parts of speech for this sentence",
                  "price of iphone parts", "find the part number for my dishwasher", "order parts for my bike",
                  "find the part where the hero dies in endgame", "parts of a cell"] {
            #expect(PartsShopper.request(from: q) == nil, "\(q)")
        }
        #expect(PartsShopper.request(from: "buy these parts") != nil)
        #expect(PartsShopper.request(from: "price these components") != nil)
    }

    @Test func thisAsATimeIsNotTheScreen() {
        #expect(!Router.isAboutScreen("summarize this week's meetings"))
        #expect(!Router.isAboutScreen("explain this year's tax changes"))
        #expect(!Router.isAboutScreen("make a grocery list: eggs, milk, bread"))
        #expect(Router.isAboutScreen("explain this error"))
        #expect(Router.isAboutScreen("summarize this page"))
        #expect(Router.isAboutScreen("make it shorter: we would like to inform you"))
    }

    @Test func otherAppsSettingsAreNotNotchAppsHelp() {
        #expect(!Router.isAboutApp("capabilities of gpt-5"))
        #expect(!Router.isAboutApp("where is the setting for night shift on mac"))
        #expect(!Router.isAboutApp("my shortcuts in excel"))
        #expect(!Router.isAboutApp("in settings how do i change my wallpaper"))
        #expect(Router.isAboutApp("what can you do"))
        #expect(Router.isAboutApp("where is the setting for the hover delay"))
        #expect(Router.isAboutApp("what's new"))
        #expect(!Router.isAboutApp("what's new in macos 27"))
    }

    @Test func questionsWordedLikeCommands() {
        #expect(RouteClassifier.asksRatherThanDoes("how to turn off wifi on iphone"))
        #expect(RouteClassifier.asksRatherThanDoes("mute button on zoom not working"))
        #expect(RouteClassifier.asksRatherThanDoes("lock screen wallpaper ideas"))
        #expect(RouteClassifier.asksRatherThanDoes("open my resume"))
        #expect(!RouteClassifier.asksRatherThanDoes("turn off wifi"))
        #expect(!RouteClassifier.asksRatherThanDoes("remind me to call mom"))
    }

    @Test func notesAndTasksKeepOnlyWhatsMeant() {
        #expect(CommandParser.parse("note to self: buy milk").first?.title == "Jot down “buy milk”")
        #expect(CommandParser.parse("remind me tomorrow in reminders to call mom").first?.title == "Add task “Call mom”")
    }
}
