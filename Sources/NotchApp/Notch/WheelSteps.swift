import Foundation

/// A mouse wheel turned over the tab icons, as whole tabs: down (or right) is the next one, following
/// the Mac's own scroll direction. One click of the wheel is one tab, and a wheel spun fast doesn't
/// race through them all. Smooth wheels send many small moves instead of clicks, so those add up first.
struct WheelSteps {
    /// The least time between two tabs, so each can be seen to arrive.
    static let pause: TimeInterval = 0.12
    /// How far a smooth wheel moves for one tab, in points.
    static let distance: CGFloat = 30

    private var travelled: CGFloat = 0
    private var lastEvent: TimeInterval = -.infinity
    private var lastStep: TimeInterval = -.infinity

    /// -1 for the tab before, 1 for the one after, 0 to stay.
    mutating func step(dx: CGFloat, dy: CGFloat, precise: Bool, at time: TimeInterval) -> Int {
        let move = -(abs(dx) > abs(dy) ? dx : dy)
        // Another turn of the wheel, or the other way: counted afresh.
        if time - lastEvent > 0.3 || move * travelled < 0 { travelled = 0 }
        lastEvent = time
        guard move != 0, time - lastStep >= Self.pause else { return 0 }
        travelled += move
        guard !precise || abs(travelled) >= Self.distance else { return 0 }
        travelled = 0
        lastStep = time
        return move > 0 ? 1 : -1
    }
}
