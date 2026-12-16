import Foundation
import Testing
@testable import NotchApp

@MainActor
struct WorkflowTests {
    @Test func triggerRequiresOptInAndCorrectApp() {
        var flow = NotchWorkflow(name: "Writing", trigger: .launch, bundle: "org.example.Editor")
        #expect(!flow.matches(.launch, bundleID: flow.bundle))
        flow.enabled = true
        #expect(flow.matches(.launch, bundleID: flow.bundle))
        #expect(!flow.matches(.launch, bundleID: "org.example.Other"))
        #expect(!flow.matches(.wake, bundleID: nil))
        flow.trigger = .wake
        #expect(flow.matches(.wake, bundleID: nil))
        flow.trigger = .manual
        #expect(!flow.matches(.manual, bundleID: nil))
    }

    @Test func storePersistsStepsAndReferences() throws {
        let suite = "WorkflowTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkflowStore(defaults: defaults)
        let layout = SavedLayout(name: "Two apps", windows: [])
        let theme = try #require(store.themes.first)
        #expect(theme.id.uuidString == "87B98B07-44B4-4DDD-A82A-283E92AEE240")
        store.layouts.append(layout)
        let flow = NotchWorkflow(name: "Review", steps: [
            .init(action: .theme, value: theme.id.uuidString),
            .init(action: .layout, value: layout.id.uuidString),
            .init(action: .append, value: "## Review"), .init(action: .note)
        ])
        store.workflows.append(flow)
        let restored = WorkflowStore(defaults: defaults)
        #expect(restored.workflows == [flow])
        #expect(restored.layouts == [layout])
        #expect(restored.used(layout.id))
        #expect(restored.used(theme.id))
        #expect(flow.steps.allSatisfy(restored.valid))
        #expect(!restored.valid(.init(action: .theme, value: "missing")))
        #expect(!restored.valid(.init(action: .append, value: "  ")))
        #expect(restored.commands("workflow rev")?.first?.title == "Review")
        #expect(restored.commands("layout Two")?.first?.title == "Two apps")
        #expect(restored.commands("theme mid")?.first?.title == "Midnight")
        #expect(restored.commands("themed") == nil)
    }

    @Test func layoutScalesAndClampsToVisibleFrame() {
        let area = CGRect(x: -1200, y: 20, width: 1200, height: 800)
        let target = CGRect(x: 0, y: 30, width: 800, height: 600)
        func convert(_ rect: CGRect) -> CGRect {
            SavedLayout.Placement(bundle: "editor", windowID: 1, display: 1, rect: rect, area: area).target(in: target)
        }
        #expect(convert(CGRect(x: -600, y: 20, width: 600, height: 800)) == CGRect(x: 400, y: 30, width: 400, height: 600))
        #expect(convert(CGRect(x: -2000, y: -100, width: 1800, height: 950)) == target)
    }

    @Test func expansionIsExplicitAndOnlyForSnippets() {
        let items = [LauncherItem(kind: .snippet, keyword: "hi", content: "Hi {query}!"),
                     LauncherItem(kind: .snippet, keyword: "sig", content: "Best"),
                     LauncherItem(kind: .quicklink, keyword: "docs", content: "https://example.org")]
        #expect(!HotKeys.Action.expandSnippet.onByDefault)
        #expect(SnippetExpansion.replacement(";HI Ada Lovelace", items: items) == "Hi Ada Lovelace!")
        #expect(SnippetExpansion.replacement(";sig", items: items) == "Best")
        for text in ["hi", ";hi", ";sig extra", ";docs", "anything else"] {
            #expect(SnippetExpansion.replacement(text, items: items) == nil)
        }
    }
}
