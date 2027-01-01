import Foundation
import Testing
@testable import NotchApp

/// "Mute swan" is a bird, "mute my mac" a command: the classifier may only be sure of the second.
@MainActor @Suite struct ControlWordTests {
    static func rows() throws -> [(q: String, isCommand: Bool)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try ["controls-heldout.tsv", "controls-heldout-2.tsv"].flatMap { name -> [(q: String, isCommand: Bool)] in
            let file = root.appendingPathComponent("scripts/routing/" + name)
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map {
                let c = $0.split(separator: "\t").map(String.init)
                return (c[0], c[1] == "do")
            }
        }
    }

    @Test func searchesAreNotCommands() async throws {
        // App names count as things to control: the list of apps loads first.
        try await appsLoaded()
        var wrong: [String] = [], unsure: [String] = []
        for (q, isCommand) in try Self.rows() {
            let sure = RouteClassifier.understanding(q)?.0.route == .actions
            if sure, !isCommand { wrong.append(q) }
            // A real command the rule holds back, that the classifier alone was sure of.
            if isCommand, RouteClassifier.namesSomethingElse(q) { unsure.append(q) }
        }
        print("CONTROLS taken for commands: \(wrong) · commands held back: \(unsure)")
        #expect(wrong.count <= 1, "\(wrong)")
        #expect(unsure.count <= 1, "\(unsure)")
    }

    @Test(arguments: ["mute swan", "stop snoring", "lock picking basics", "mute button on a zoom call", "timer switch for outdoor lights"])
    func theOnesThatWereWrong(_ q: String) {
        #expect(RouteClassifier.understanding(q)?.0.route != .actions)
    }
}

/// The list of installed apps, which loads in the background: a busy CI machine can take far longer than
/// the moment it needs here. (Safari is on every Mac.)
func appsLoaded() async throws {
    AppIndex.shared.refreshIfNeeded()
    let start = Date()
    while AppIndex.shared.search("safari", limit: 1).isEmpty, Date().timeIntervalSince(start) < 60 {
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(!AppIndex.shared.search("safari", limit: 1).isEmpty, "The app list never loaded")
}
