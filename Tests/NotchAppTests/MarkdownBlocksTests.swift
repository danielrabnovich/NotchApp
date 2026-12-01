import Testing
@testable import NotchApp

/// How an agent's write-up is split into blocks for the result window.
@Suite struct MarkdownBlocksTests {
    @Test func headingsListsAndTables() {
        let doc = """
        # Best pick

        The **13-inch** wins.
        It's the cheapest.

        - Light
        - Long battery
          - 18 hours

        | | 13-inch | 15-inch |
        |---|---|---|
        | Price | $1,299 | $1,499 |

        1. Check the Education Store
        2. Buy
        """
        let blocks = MarkdownBlocks.parse(doc)
        #expect(blocks == [
            .heading(1, "Best pick"),
            .paragraph("The **13-inch** wins. It's the cheapest."),
            .list([.init(text: "Light", depth: 0), .init(text: "Long battery", depth: 0), .init(text: "18 hours", depth: 1)], ordered: false),
            .table([["", "13-inch", "15-inch"], ["Price", "$1,299", "$1,499"]]),
            .list([.init(text: "Check the Education Store", depth: 0), .init(text: "Buy", depth: 0)], ordered: true),
        ])
    }

    @Test func codeAndRules() {
        let blocks = MarkdownBlocks.parse("Run:\n```\nls -la\n```\n---\n> Note")
        #expect(blocks == [.paragraph("Run:"), .code("ls -la"), .rule, .quote("Note")])
    }
}
