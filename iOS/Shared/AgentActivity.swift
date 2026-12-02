import ActivityKit
import Foundation

/// The Live Activity (Lock Screen and Dynamic Island) while agents on the Mac are working: the
/// notch, on the phone.
struct AgentActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var working: Int
        var waiting: Int
        /// The agent to show: the one waiting for you, or the busiest.
        var tool: String
        var toolName: String
        var title: String
        var project: String
        var lastWords: String?
        var asksPermission: Bool
        var since: Date
    }

    var macName: String
}
