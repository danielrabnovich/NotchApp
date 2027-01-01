import AppKit
import QuartzCore

/// Guide's "drag over it, then ask": the screen dims, you drag a box over what you mean (or click a
/// window to take all of it), and Guide looks at only that. Its own picker, not the system's, so
/// the box's place on screen is known and Guide can point inside it. Esc cancels.
@MainActor
final class GuideAreaPicker {
    static let shared = GuideAreaPicker()
    private var panels: [PickerPanel] = []
    private var done: ((CGRect?) -> Void)?

    var isPicking: Bool { done != nil }

    /// Calls back with the area (global, top-left origin, as Accessibility gives frames), or nil.
    func pick(_ completion: @escaping (CGRect?) -> Void) {
        finish(nil)
        done = completion
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let panel = PickerPanel(screen: screen)
            panels.append(panel)
            panel.orderFrontRegardless()
            if NSPointInRect(mouse, screen.frame) { panel.makeKey() }
        }
        NSApp.activate(ignoringOtherApps: true)
        if !panels.contains(where: \.isKeyWindow) { panels.first?.makeKey() }
    }

    func finish(_ area: CGRect?) {
        panels.forEach { $0.orderOut(nil) }
        panels = []
        let done = self.done
        self.done = nil
        done?(area)
    }

    /// The colour the pointer will be, for the box (as Settings has it).
    static var ink: NSColor {
        let s = AppSettings.shared
        switch s.guidePointer {
        case .accent: return .controlAccentColor
        case .notch: return .white
        case .custom: return NSColor(hex: s.guidePointerHex) ?? .systemOrange
        }
    }
}

private final class PickerPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        contentView = PickerView(frame: NSRect(origin: .zero, size: screen.frame.size), screen: screen)
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { GuideAreaPicker.shared.finish(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { GuideAreaPicker.shared.finish(nil) } else { super.keyDown(with: event) }
    }
}

private final class PickerView: NSView {
    /// The dim around the box, as four plain rectangles, and the box itself all but clear: a fully
    /// clear spot in a window lets clicks through to the app below, so nothing here is fully clear.
    private let shades = (0..<4).map { _ in CALayer() }
    private let hole = CALayer()
    private let box = CAShapeLayer()
    private let sizePill = CALayer()
    private let sizeText = CATextLayer()
    private let hint = CALayer()
    private let hintText = CATextLayer()
    private let screenFrame: NSRect
    private var start: NSPoint?
    private var hovered: NSRect?

    init(frame: NSRect, screen: NSScreen) {
        screenFrame = screen.frame
        super.init(frame: frame)
        wantsLayer = true
        let scale = screen.backingScaleFactor
        let ink = GuideAreaPicker.ink

        for shade in shades { shade.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor }
        hole.backgroundColor = NSColor.black.withAlphaComponent(0.012).cgColor
        box.fillColor = nil
        box.strokeColor = ink.cgColor
        box.lineWidth = 2
        box.shadowColor = (AppSettings.shared.guidePointer == .notch || Ink.luminance(ink) > 0.45 ? NSColor.black : ink).cgColor
        box.shadowRadius = 8
        box.shadowOpacity = 0.9
        box.shadowOffset = .zero

        for (pill, text) in [(sizePill, sizeText), (hint, hintText)] {
            pill.backgroundColor = NSColor(white: 0.06, alpha: 0.88).cgColor
            pill.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            pill.borderWidth = 0.5
            text.foregroundColor = NSColor.white.cgColor
            text.alignmentMode = .center
            text.contentsScale = scale
            pill.addSublayer(text)
        }
        sizeText.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        sizeText.fontSize = 11
        sizePill.cornerRadius = 9
        sizePill.isHidden = true
        hintText.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        hintText.fontSize = 12.5
        hintText.string = "Drag over what you're asking about, or click a window  ·  Esc to cancel"
        hint.cornerRadius = 15

        for l in shades + [hole, box, sizePill, hint] { layer?.addSublayer(l); l.contentsScale = scale }
        layoutHint(screen: screen)
        render(nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    /// Under the notch (or the top middle), out of the way of the box.
    private func layoutHint(screen: NSScreen) {
        let size = (hintText.string as? String ?? "").size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .medium)])
        let w = ceil(size.width) + 28, h: CGFloat = 30
        let top = bounds.height - max(screen.safeAreaInsets.top, 24) - 14
        hint.frame = CGRect(x: (screen.notchCenterX - screen.frame.minX) - w / 2, y: top - h, width: w, height: h)
        hintText.frame = CGRect(x: 0, y: (h - 16) / 2 - 1, width: w, height: 16)
    }

    private func render(_ rect: NSRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let cut = rect.flatMap { $0.width > 1 && $0.height > 1 ? $0.intersection(bounds) : nil } ?? CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0)
        shades[0].frame = CGRect(x: 0, y: cut.maxY, width: bounds.width, height: bounds.maxY - cut.maxY)
        shades[1].frame = CGRect(x: 0, y: 0, width: bounds.width, height: cut.minY)
        shades[2].frame = CGRect(x: 0, y: cut.minY, width: cut.minX, height: cut.height)
        shades[3].frame = CGRect(x: cut.maxX, y: cut.minY, width: bounds.width - cut.maxX, height: cut.height)
        hole.frame = cut
        if let rect, rect.width > 1, rect.height > 1 {
            box.path = CGPath(rect: rect, transform: nil)
            box.isHidden = false
        } else {
            box.isHidden = true
        }
        if let rect, start != nil, rect.width > 1 {
            sizeText.string = "\(Int(rect.width)) × \(Int(rect.height))"
            let w: CGFloat = 86, h: CGFloat = 20
            var y = rect.minY - h - 8
            if y < 8 { y = rect.minY + 8 }
            sizePill.frame = CGRect(x: min(max(8, rect.midX - w / 2), bounds.width - w - 8), y: y, width: w, height: h)
            sizeText.frame = CGRect(x: 0, y: 3, width: w, height: 14)
            sizePill.isHidden = false
        } else {
            sizePill.isHidden = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    /// Before a drag: the window under the pointer lights up, to take with a click.
    override func mouseMoved(with event: NSEvent) {
        guard start == nil else { return }
        hovered = windowRect(at: convert(event.locationInWindow, from: nil))
        render(hovered)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let p = convert(event.locationInWindow, from: nil)
        render(NSRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y)))
    }

    override func mouseUp(with event: NSEvent) {
        guard let start else { return }
        let p = convert(event.locationInWindow, from: nil)
        self.start = nil
        let dragged = NSRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
        let local = dragged.width >= 12 && dragged.height >= 12 ? dragged : windowRect(at: p)
        guard let local else { return render(nil) }
        GuideAreaPicker.shared.finish(global(local))
    }

    /// The topmost window under a point here, in this view's coordinates.
    private func windowRect(at p: NSPoint) -> NSRect? {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let globalTop = CGPoint(x: screenFrame.minX + p.x, y: mainHeight - (screenFrame.minY + p.y))
        guard let frame = GuideScene.windowFrame(at: globalTop) else { return nil }
        return NSRect(x: frame.minX - screenFrame.minX, y: mainHeight - frame.maxY - screenFrame.minY, width: frame.width, height: frame.height)
            .intersection(bounds)
    }

    /// This view's rect as a global, top-left one.
    private func global(_ r: NSRect) -> CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: screenFrame.minX + r.minX, y: mainHeight - (screenFrame.minY + r.maxY), width: r.width, height: r.height)
    }
}
