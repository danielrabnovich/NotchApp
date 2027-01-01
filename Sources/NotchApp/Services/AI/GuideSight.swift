import AppKit
import ApplicationServices
import ImageIO

/// Whether the screen is still the one a step was chosen on. The model takes seconds to answer and a
/// yes can take minutes: by then a list has moved up, a dialog has opened, or another chat is in the
/// same window with the same Send button. Looked at again right before each click and key, so a step
/// is done to what it was for, or not at all.
enum GuideSight {
    /// Where a listed control is now: the same spot, or wherever it moved to. Nil when it's gone,
    /// or when others share its name and it can't be told which one was meant.
    /// `only`: nothing else in the list had its name.
    @MainActor static func find(_ element: ScreenElement, only: Bool, pid: pid_t, on display: CGRect) async -> CGRect? {
        if let hidden = element.hidden {
            // Scrolled out of view: the control itself is known, but a list may use it for another row by now.
            guard let now = ScreenElements.control(hidden.element), now.kind == element.kind, now.label == name(element.label) else { return nil }
            return await hidden.reveal()
        }
        let middle = CGPoint(x: element.frame.midX, y: element.frame.midY)
        if let frame = ScreenElements.frame(of: element.kind, named: name(element.label), at: middle, pid: pid) { return frame }
        let now = await Task.detached(priority: .userInitiated) { ScreenElements.read(pid: pid, on: display) }.value
        return match(element, only: only, in: now)
    }

    /// The same control in a newer list.
    static func match(_ element: ScreenElement, only: Bool, in now: [ScreenElement]) -> CGRect? {
        let same = now.filter { $0.hidden == nil && $0.kind == element.kind && name($0.label) == name(element.label) }
        if let there = same.first(where: { abs($0.frame.midX - element.frame.midX) < 6 && abs($0.frame.midY - element.frame.midY) < 6 }) {
            return there.frame
        }
        return only && same.count == 1 ? same[0].frame : nil
    }

    /// Whether nothing else in the list has this control's name and kind.
    static func isOnly(_ element: ScreenElement, in list: [ScreenElement]) -> Bool {
        list.filter { $0.kind == element.kind && name($0.label) == name(element.label) }.count <= 1
    }

    /// A control's name without what the list adds to it.
    static func name(_ label: String) -> String {
        label.hasSuffix(ScreenElements.cursorMark) ? String(label.dropLast(ScreenElements.cursorMark.count)) : label
    }

    /// Whether a window's title or address says it shows something else now. A count or a clock in the
    /// title ("Inbox (3)") isn't something else, and one that couldn't be read says nothing.
    static func isElsewhere(title: String?, location: String?, now: (title: String?, location: String?)) -> Bool {
        if let location, let there = now.location, !location.isEmpty, !there.isEmpty, location != there { return true }
        func letters(_ s: String?) -> String { (s ?? "").filter(\.isLetter).lowercased() }
        let before = letters(title), after = letters(now.title)
        return !before.isEmpty && !after.isEmpty && before != after
    }

    /// Whether two pictures of the screen show the same thing around a spot (in their pixels).
    static func looksSame(_ before: Data?, _ after: Data?, around p: CGPoint) -> Bool {
        guard let before, let after, let a = image(before), let b = image(after), a.width == b.width, a.height == b.height else { return false }
        let area = CGRect(x: p.x - 60, y: p.y - 24, width: 120, height: 48).integral.intersection(CGRect(x: 0, y: 0, width: a.width, height: a.height))
        guard !area.isEmpty, let x = gray(a, area), let y = gray(b, area) else { return false }
        // A blinking cursor or the picture's own noise is a few cells; other words are many.
        let changed = zip(x, y).filter { abs(Int($0) - Int($1)) > 30 }.count
        return Double(changed) < Double(x.count) * 0.025
    }

    private static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    private static func gray(_ image: CGImage, _ area: CGRect) -> [UInt8]? {
        let w = max(1, Int(area.width / 2)), h = max(1, Int(area.height / 2))
        var cells = [UInt8](repeating: 0, count: w * h)
        guard let crop = image.cropping(to: area) else { return nil }
        let drawn = cells.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? cells : nil
    }

    /// The words next to a control, for telling one "Delete" from the next: those in the smallest thing
    /// around it that has any besides its own.
    @MainActor static func beside(_ point: CGPoint, named label: String, pid: pid_t) -> String? {
        guard var node = GuideHands.element(at: point, pid: pid) else { return nil }
        for _ in 0..<8 {
            guard let parent: AXUIElement = AXReader.value(node, kAXParentAttribute) else { return nil }
            let role: String = AXReader.value(parent, kAXRoleAttribute) ?? ""
            guard !["AXWindow", "AXWebArea", "AXScrollArea", "AXApplication", "AXTable", "AXOutline", "AXList"].contains(role) else { return nil }
            var words: [String] = [], nodes = 0
            func gather(_ element: AXUIElement, depth: Int) {
                guard depth < 8, nodes < 80 else { return }
                nodes += 1
                if (AXReader.value(element, kAXRoleAttribute) as String?) == "AXStaticText",
                   let text: String = AXReader.value(element, kAXValueAttribute), text != label, text.contains(where: { $0.isLetter || $0.isNumber }) {
                    words.append(String(text.prefix(120)))
                }
                for child in (AXReader.value(element, kAXChildrenAttribute) as [AXUIElement]? ?? []).prefix(30) { gather(child, depth: depth + 1) }
            }
            gather(parent, depth: 0)
            if !words.isEmpty { return words.joined(separator: "\n") }
            node = parent
        }
        return nil
    }
}
