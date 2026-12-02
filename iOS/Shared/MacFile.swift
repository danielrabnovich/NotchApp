import Foundation
import NotchSync
import SwiftUI

/// The Macs and their agents as last synced, in the App Group so the widgets can show them.
struct MacSnapshot: Codable, Equatable {
    var macs: [SyncMac] = []
    var agents: [SyncAgent] = []

    static var url: URL { AppGroup.folder.appending(path: "macs.json") }

    static func read() -> MacSnapshot {
        var snapshot = MacSnapshot()
        SharedFile.coordinate(url, writing: false) { url in
            if let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(MacSnapshot.self, from: data) {
                snapshot = decoded
            }
        }
        return snapshot
    }

    func write() {
        SharedFile.coordinate(Self.url, writing: true) { url in
            if let data = try? JSONEncoder().encode(self) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }

    /// Working and waiting first (waiting on top: it's you they need), then the recently finished.
    var activeAgents: [SyncAgent] { agents.filter { $0.state != .idle }.sorted(by: Self.order) }
    var waiting: [SyncAgent] { agents.filter { $0.state == .waiting } }
    var working: [SyncAgent] { agents.filter { $0.state == .working } }

    static func order(_ a: SyncAgent, _ b: SyncAgent) -> Bool {
        func rank(_ s: SyncAgent.State) -> Int { s == .waiting ? 0 : s == .working ? 1 : 2 }
        return (rank(a.state), b.updated) < (rank(b.state), a.updated)
    }
}

/// Each tool's colour, as in the notch.
enum AgentTint {
    static func color(_ tool: String) -> Color {
        switch tool {
        case "claude": Color(red: 0.85, green: 0.47, blue: 0.34)
        case "codex": Color(red: 0.55, green: 0.6, blue: 1)
        case "zcode": Color(red: 0.3, green: 0.75, blue: 1)
        default: Color(white: 0.95)
        }
    }
}
