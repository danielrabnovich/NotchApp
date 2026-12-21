import Foundation
import Testing
@testable import NotchApp

/// Language requests the parser wasn't written against (scripts/routing/language-heldout.tsv): what
/// Search's instant layer makes of each, against what it should.
@MainActor
@Suite struct LanguageHeldOutTests {
    @Test(arguments: ["language-heldout.tsv", "language-heldout-2.tsv", "language-heldout-3.tsv", "language-heldout-4.tsv"]) func heldOut(name: String) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/routing/" + name)
        var misses: [String] = []
        var total = 0
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t").map(String.init)
            guard cols.count == 2 else { continue }
            total += 1
            let got: String
            switch AssistantStore.instantCommands(cols[0]).first?.action {
            case .translate?, .askLanguage?: got = "lang"
            default: got = "none"
            }
            if got != cols[1] { misses.append("\(cols[0])  →  \(got), wanted \(cols[1])") }
        }
        print("HELDOUT \(name) \(total - misses.count)/\(total) right")
        misses.forEach { print("HELDOUT miss: \($0)") }
        // A measurement, not a list of must-pass cases (those are in SearchLanguageTests): it mustn't slip.
        #expect(Double(total - misses.count) / Double(total) >= 0.9, "\(misses)")
    }
}
