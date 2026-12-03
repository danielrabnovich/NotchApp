import ActivityKit
import Foundation

/// The Live Activity while a timer counts down on the Mac (started there or from the phone): the
/// countdown runs on its own on the phone, so it needs no updates once it's started.
struct TimerActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var started: Date
        var ends: Date
    }

    var macName: String
}
