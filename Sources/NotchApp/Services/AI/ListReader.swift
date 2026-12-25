import AppKit
import ApplicationServices
import NotchKit

/// Reads a long list in an app (a Discord or Slack channel, a chat, a feed) by scrolling through it, for
/// Guide's COLLECT. The words come from Accessibility, entry by entry with their dates, so nothing is
/// guessed from a picture. It asks the app to bring its first (or last) entry into view, which loads the
/// ones before it, until the days asked for are covered. It only scrolls: it never clicks or types.
enum ListReader {
    struct Reading: Sendable {
        var items: [TranscriptItem] = []
        /// Everything read, the days asked for or not.
        var total = 0
        /// The first and last day the list was read to.
        var oldest: Date?
        var newest: Date?
        /// Stopped by a limit before the days asked for were covered.
        var cutShort = false
        /// Some entries in between may be missing.
        var gap = false
        /// The app stopped loading more before the days asked for were covered.
        var stalled = false
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let timeLimit: TimeInterval = 240
    private static let charLimit = 600_000

    /// Reads the main list in the app's front window. `progress` gets how far back it's got.
    static func read(pid: pid_t, span: ListTranscript.Span, progress: @escaping @Sendable (_ entries: Int, _ at: Date?) async -> Void) async throws -> Reading {
        guard AXIsProcessTrusted() else { throw Failure(message: "NotchApp needs Accessibility to read it.") }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let started = Date()
        // Apps stop loading more while their window's behind another one.
        await bringForward(pid)

        // An app asked for its text the first time takes a moment to give it.
        var now = snapshot(app)
        for _ in 0..<8 where now.items.count < 2 {
            try await Task.sleep(for: .milliseconds(400))
            now = snapshot(app)
        }
        guard !now.items.isEmpty else { throw Failure(message: "There's no list to read in the front window.") }

        var reading = Reading()
        var have = now.items
        let newestLast = ListTranscript.newestLast(have)

        /// Scrolls one way until `enough`, or the list ends.
        func go(up: Bool, enough: ([TranscriptItem]) -> Bool) async throws {
            var stuck = 0
            while !enough(have) {
                try Task.checkCancellation()
                guard Date().timeIntervalSince(started) < timeLimit, have.reduce(0, { $0 + $1.text.count }) < charLimit else {
                    reading.cutShort = true
                    return
                }
                let before = now
                // The wheel goes to whatever is under the pointer: only with the app in front.
                let inFront = stuck > 0 ? await bringForward(pid) : false
                scroll(before, up: up, wheel: inFront)
                // More loads over the network: watch for it.
                var moved = false
                for _ in 0..<[6, 10, 14][min(stuck, 2)] {
                    try await Task.sleep(for: .milliseconds(200))
                    let next = snapshot(app)
                    guard !next.items.isEmpty else { continue }
                    if edge(next.items, up: up) != edge(before.items, up: up) { now = next; moved = true; break }
                    now = next
                }
                guard moved else {
                    stuck += 1
                    if stuck >= 3 { // The end of the list, unless it's still showing blanks for what's to come.
                        if !up, now.hasBlankBelow { reading.stalled = true }
                        return
                    }
                    continue
                }
                stuck = 0
                let joined = up ? ListTranscript.joinAbove(have, now.items) : ListTranscript.joinBelow(have, now.items)
                have = joined.items
                reading.gap = reading.gap || joined.gap
                await progress(have.filter { !$0.isDay }.count, up ? have.first { $0.date != nil }?.date : have.last { $0.date != nil }?.date)
            }
        }

        switch span {
        case .up: try await go(up: true) { _ in false }
        case .down: try await go(up: false) { _ in false }
        case let .days(from, to):
            // Later than the last day first (nothing to do when that's now), then back past the first.
            let last = to >= Date() ? Date.distantFuture : to
            try await go(up: !newestLast) { ($0.compactMap(\.date).max() ?? .distantPast) > last }
            try await go(up: newestLast) { ($0.compactMap(\.date).min() ?? .distantFuture) < from }
        }
        let dates = have.compactMap(\.date)
        reading.oldest = dates.min()
        reading.newest = dates.max()
        reading.total = have.filter { !$0.isDay }.count
        if case let .days(from, to) = span, !dates.isEmpty {
            reading.items = ListTranscript.pick(have, from: from, to: to)
        } else {
            reading.items = have
        }
        return reading
    }

    // MARK: What's there now

    private struct Snapshot {
        var elements: [AXUIElement] = []
        var items: [TranscriptItem] = []
        var frame: CGRect = .zero

        /// Scrolled, with space left empty under the last entry: more is on its way.
        var hasBlankBelow: Bool {
            guard frame.height > 0, let first = elements.first.flatMap(ScreenElements.frame(of:)),
                  let last = elements.last.flatMap(ScreenElements.frame(of:)) else { return false }
            return first.minY <= frame.minY + 2 && last.maxY < frame.maxY - frame.height * 0.2
        }
    }

    /// The app in front, so it loads what's scrolled to. False if it didn't come forward.
    @discardableResult
    private static func bringForward(_ pid: pid_t) async -> Bool {
        func isFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        if isFront() { return true }
        _ = await MainActor.run { NSRunningApplication(processIdentifier: pid)?.activate() }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(100))
            if isFront() { return true }
        }
        return false
    }

    /// The entries at one end: when they change, the list has moved on.
    private static func edge(_ items: [TranscriptItem], up: Bool) -> [TranscriptItem] {
        Array(up ? items.prefix(3) : items.suffix(3))
    }

    private static func snapshot(_ app: AXUIElement) -> Snapshot {
        guard let window: AXUIElement = AXReader.value(app, kAXFocusedWindowAttribute) ?? AXReader.value(app, kAXMainWindowAttribute),
              let list = mainList(in: window) else { return Snapshot() }
        var shot = Snapshot(frame: ScreenElements.frame(of: list) ?? .zero)
        for child in children(list) {
            guard let item = item(child) else { continue }
            shot.elements.append(child)
            shot.items.append(item)
        }
        return shot
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] { AXReader.value(e, kAXChildrenAttribute) ?? [] }

    /// The list that takes up the most of the window, not the sidebar. With no list, the biggest group
    /// that has several things in it.
    private static func mainList(in window: AXUIElement) -> AXUIElement? {
        let whole = ScreenElements.frame(of: window) ?? .zero
        var lists: [(AXUIElement, CGFloat)] = [], groups: [(AXUIElement, CGFloat)] = []
        var nodes = 0
        let deadline = Date().addingTimeInterval(3)
        func look(_ e: AXUIElement, _ depth: Int) {
            guard depth < 50, nodes < 6_000, Date() < deadline else { return }
            nodes += 1
            let role: String = AXReader.value(e, kAXRoleAttribute) ?? ""
            guard !["AXButton", "AXStaticText", "AXImage", "AXLink", "AXMenuBar", "AXToolbar", "AXTextField", "AXTextArea"].contains(role) else { return }
            let kids = children(e)
            if kids.count > 1, let f = ScreenElements.frame(of: e)?.intersection(whole), !f.isNull {
                let area = f.width * f.height
                if ["AXList", "AXTable", "AXOutline", "AXCollection"].contains(role) {
                    lists.append((e, area))
                    // Its entries are looked at when it's read.
                    if area > whole.width * whole.height * 0.25 { return }
                } else if kids.count >= 5 { groups.append((e, area)) }
            }
            for k in kids { look(k, depth + 1) }
        }
        look(window, 0)
        let least = whole.width * whole.height * 0.15
        return lists.filter { $0.1 > least }.max { $0.1 < $1.1 }?.0 ?? groups.filter { $0.1 > least }.max { $0.1 < $1.1 }?.0
    }

    // MARK: An entry

    /// One child of the list as an entry: its words, and when it's from. Nil when there's nothing in it.
    private static func item(_ element: AXUIElement) -> TranscriptItem? {
        var parts: [String] = []
        var dates: [(date: Date, timed: Bool)] = []
        var nodes = 0
        func add(_ s: String?) {
            guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return }
            if let d = ListTranscript.date(s) {
                // The same moment written twice (short, and in full for screen readers) is said once.
                let first = dates.isEmpty
                if !first, dates.contains(where: { abs($0.date.timeIntervalSince(d.date)) < 60 }) { return }
                dates.append(d)
                if first { return }
            }
            if parts.last != s { parts.append(s) }
        }
        func walk(_ e: AXUIElement, _ depth: Int, heading: Bool) {
            guard depth < 30, nodes < 600 else { return }
            nodes += 1
            let role: String = AXReader.value(e, kAXRoleAttribute) ?? ""
            // The bar of buttons that shows over a message.
            if ["AXApplicationGroup", "AXApplicationToolbar"].contains((AXReader.value(e, kAXSubroleAttribute) as String?) ?? "") { return }
            switch role {
            case "AXStaticText", "AXTextArea":
                add(AXReader.value(e, kAXValueAttribute))
                return
            case "AXSplitter": // A day's line.
                add(AXReader.value(e, kAXDescriptionAttribute) ?? AXReader.value(e, kAXTitleAttribute))
                return
            case "AXButton", "AXPopUpButton", "AXCheckBox":
                // A name to click (who wrote it) and reactions; the rest of the buttons are the app's.
                let name = [AXReader.value(e, kAXTitleAttribute), AXReader.value(e, kAXDescriptionAttribute)]
                    .compactMap { $0 as String? }.first { !$0.isEmpty }
                if heading { add(name ?? innerText(e)) } else if let name, name.lowercased().contains("reaction"),
                    !name.lowercased().hasPrefix("add") { add("(\(name.prefix(60)))") }
                return
            case "AXImage":
                if let d: String = AXReader.value(e, kAXDescriptionAttribute), d.count > 1, d.count < 300, !heading { add("(image: \(d))") }
                return
            case "AXLink":
                let label = innerText(e) ?? AXReader.value(e, kAXTitleAttribute) ?? AXReader.value(e, kAXDescriptionAttribute) ?? ""
                let url = (AXReader.value(e, "AXURL") as URL?)?.absoluteString ?? ""
                add(url.hasPrefix("http") && !label.contains(url) && ListTranscript.date(label) == nil && url.count < 300 ? "\(label) <\(url)>" : label)
                return
            default: break
            }
            let kids = children(e)
            if kids.isEmpty {
                // Native lists (Messages) put the whole entry in the group's description.
                add(AXReader.value(e, kAXDescriptionAttribute))
            }
            for k in kids { walk(k, depth + 1, heading: heading || role == "AXHeading") }
        }
        walk(element, 0, heading: false)
        // The time on its own, beside the full date.
        if let d = dates.first, d.timed {
            let c = Calendar.current.dateComponents([.hour, .minute], from: d.date)
            parts.removeAll { ListTranscript.isTime($0, hour: c.hour ?? -1, minute: c.minute ?? -1) }
        }
        guard !parts.isEmpty || !dates.isEmpty else { return nil }
        return TranscriptItem(text: parts.joined(separator: " "), date: dates.first?.date, timed: dates.first?.timed ?? false, isDay: parts.isEmpty)
    }

    private static func innerText(_ element: AXUIElement) -> String? {
        var out: [String] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 8, out.count < 12 else { return }
            if (AXReader.value(e, kAXRoleAttribute) as String?) == "AXStaticText" {
                if let v: String = AXReader.value(e, kAXValueAttribute), !v.isEmpty { out.append(v) }
                return
            }
            for k in children(e) { walk(k, depth + 1) }
        }
        walk(element, 0)
        return out.isEmpty ? nil : out.joined(separator: " ")
    }

    // MARK: Scrolling

    /// Brings the first (or last) entry into view. Apps that don't do that when asked get the scroll wheel.
    private static func scroll(_ shot: Snapshot, up: Bool, wheel: Bool) {
        if let end = up ? shot.elements.first : shot.elements.last {
            AXUIElementPerformAction(end, "AXScrollToVisible" as CFString)
        }
        guard wheel, shot.frame.width > 0 else { return }
        let point = CGPoint(x: shot.frame.midX, y: shot.frame.midY)
        let home = CGEvent(source: nil)?.location ?? point
        func move(_ p: CGPoint) {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        move(point)
        usleep(30_000)
        for _ in 0..<8 {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: up ? 400 : -400, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            usleep(15_000)
        }
        move(home)
    }
}
