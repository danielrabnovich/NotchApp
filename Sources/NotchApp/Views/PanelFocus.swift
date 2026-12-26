import AppKit

/// Panels that float over whatever you're working in and take the keyboard (the chat, the terminal…).
/// Closing one the plain way leaves NotchApp active, and AppKit then brings its next window forward:
/// a Settings window left open behind other apps jumped in front of them.
extension NSPanel {
    /// On screen, and not on its way out.
    var isShowing: Bool { isVisible && alphaValue > 0 }

    func showOverApps() {
        alphaValue = 1
        ignoresMouseEvents = false
        // In front before NotchApp is active: activating brings the last key window forward, and
        // that would be Settings.
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    /// Closes it and gives the keyboard back to the app in front underneath. If that's one of
    /// NotchApp's own windows (it was opened over Settings), that one simply has it.
    func closeOverApps() {
        guard isShowing else { return }
        guard NSApp.isActive,
              let pid = Self.front(in: CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []),
              pid != getpid(), let app = NSRunningApplication(processIdentifier: pid) else { return orderOut(nil) }
        // Out of sight now, and really closed once the other app is active, when nothing of
        // NotchApp's is brought forward in its place.
        alphaValue = 0
        ignoresMouseEvents = true
        NSApp.yieldActivation(to: app)
        app.activate(from: .current, options: [])
        Task {
            for _ in 0..<20 where NSApp.isActive && alphaValue == 0 { try? await Task.sleep(for: .milliseconds(20)) }
            // Shown again meanwhile.
            guard alphaValue == 0 else { return }
            orderOut(nil)
            alphaValue = 1
            ignoresMouseEvents = false
        }
    }

    /// Whose ordinary window is in front, from the window list (front to back).
    nonisolated static func front(in windows: [[String: Any]]) -> pid_t? {
        windows.first { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: raw) else { return false }
            return frame.width > 60 && frame.height > 60
        }?[kCGWindowOwnerPID as String] as? pid_t
    }
}
