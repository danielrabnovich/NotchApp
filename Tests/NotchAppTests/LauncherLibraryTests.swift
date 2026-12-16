import Foundation
import Testing
@testable import NotchApp

@MainActor
struct LauncherLibraryTests {
    @Test func navigationCoversAllPanesOnce() {
        let panes = SidebarSection.allCases.flatMap(\.panes) + [.about]
        #expect(Set(panes) == Set(SettingsPane.allCases))
        #expect(panes.count == SettingsPane.allCases.count)
        #expect(SettingsPane.library.matches("bookmark"))
    }

    @Test func quicklinkEncodesInputAndKeepsHostFixed() throws {
        var link = LauncherItem(kind: .quicklink, keyword: "docs", content: "https://example.org/?q={query}&lang=en")
        let input = "c++ & # / café"
        let url = try #require(link.destination(input: input))
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(params == [URLQueryItem(name: "q", value: input), URLQueryItem(name: "lang", value: "en")])
        for invalid in ["file:///tmp/a", "https://{query}.example.org", "https://user@example.org", "https://", "http://example.org"] {
            link.content = invalid
            #expect(link.validationError(in: []) != nil)
        }
    }

    @Test func snippetExpansionPreservesInput() {
        let item = LauncherItem(kind: .snippet, keyword: "hi", content: "Hello {query}!\n{date} {time}")
        let now = Date()
        let expected = "Hello {date}!\n" + now.formatted(date: .numeric, time: .omitted)
            + " " + now.formatted(date: .omitted, time: .shortened)
        #expect(item.expanded(input: "{date}", now: now) == expected)
    }

    @Test func editReloadAndRouteCommands() throws {
        let suite = "LauncherTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = LauncherLibrary(defaults: defaults)
        var item = LauncherItem(kind: .snippet, keyword: "reply", content: "Hello")
        library.save(item)
        library.save(LauncherItem(kind: .snippet, keyword: "REPLY", content: "Duplicate"))
        #expect(library.items == [item])
        item.content = "Hi {query}"
        library.save(item)
        let reloaded = LauncherLibrary(defaults: defaults)
        #expect(reloaded.items == [item])
        #expect(reloaded.commands("snipping") == nil)
        #expect(reloaded.commands("snip re")?.first?.action == .template("snip reply "))
        #expect(reloaded.commands("snippet REPLY Jane Doe")?.first?.subtitle == "Hi Jane Doe")
        let link = LauncherItem(kind: .quicklink, keyword: "go", content: "https://example.org/{query}")
        reloaded.save(link)
        let url = try #require(URL(string: "https://example.org/one%20two"))
        #expect(reloaded.commands("link go one two")?.first?.action == .openURL(url))
        reloaded.remove(item)
        #expect(LauncherLibrary(defaults: defaults).items == [link])
        #expect(reloaded.commands("snip")?.first?.action == .settingsPane(.library))
    }
}
