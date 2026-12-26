import AppKit
import Testing
@testable import NotchApp

/// Closing a floating panel hands the keyboard to the app in front underneath.
struct PanelFocusTests {
    private func window(_ pid: pid_t, layer: Int = 0, alpha: Double = 1, size: CGFloat = 500) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
         kCGWindowBounds as String: CGRect(x: 0, y: 0, width: size, height: size).dictionaryRepresentation]
    }

    @Test func theFirstOrdinaryWindowIsInFront() {
        // The chat itself (floating), an invisible one and a sliver don't count; Settings is behind the browser.
        let list = [window(1, layer: 3), window(4, alpha: 0), window(5, size: 10), window(2), window(1)]
        #expect(NSPanel.front(in: list) == 2)
        #expect(NSPanel.front(in: [window(1, layer: 3), window(1), window(2)]) == 1)
        #expect(NSPanel.front(in: [window(1, layer: 25)]) == nil)
    }
}
