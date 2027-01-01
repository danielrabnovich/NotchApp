import AppKit
import QuartzCore

/// Where Guide points: a control's frame (outlined exactly), or a spot (ringed), with a short label.
/// Global screen coordinates, origin at the main display's top left (as Accessibility gives them).
struct GuideTarget: Equatable {
    var rect: CGRect?
    var point: CGPoint
    var label: String
}

/// Guide's pointer: it flies out of the notch along an arc to what's being talked about, outlines
/// it, and names it. One clear, click-through window per display, above menus so it can point into
/// an open one. It shows in screen shares (handy when showing someone else); Guide's own look at
/// the screen leaves out NotchApp's windows. All Core Animation: nothing here re-renders SwiftUI.
@MainActor
final class GuideOverlay {
    static let shared = GuideOverlay()

    private var windows: [CGDirectDisplayID: OverlayWindow] = [:]
    /// Where the pointer is now (Cocoa coordinates), and on which display.
    private var at: (display: CGDirectDisplayID, point: NSPoint)?
    private var hideWork: DispatchWorkItem?
    private var clickMonitor: Any?

    var isShowing: Bool { at != nil }

    /// Flies the pointer to `target`.
    func point(at target: GuideTarget) {
        hideWork?.cancel()
        DebugHooks.log("Guide: pointing at \(Int(target.point.x)),\(Int(target.point.y)) \(target.label)")
        let cocoa = Self.cocoa(target.point)
        guard let screen = NSScreen.screens.first(where: { NSPointInRect(cocoa, $0.frame) }) ?? NSScreen.main else { return }
        let id = screen.displayID
        // Moving to another display: the old one's pointer goes.
        if let at, at.display != id { windows[at.display]?.fadeOut() }
        let window = windows[id] ?? OverlayWindow(screen: screen)
        windows[id] = window
        window.reposition(on: screen)

        // From the last spot on this display, else out of the notch (or the top middle).
        let start = at?.display == id ? at!.point : NSPoint(x: screen.notchCenterX, y: screen.frame.maxY - screen.notchSize.height + 2)
        let rect = target.rect.map { Self.cocoa($0) }
        // On a control, the tip rests on its right edge, so the arrow doesn't cover its name.
        let tip = rect.map { NSPoint(x: $0.maxX - 3, y: $0.midY) } ?? cocoa
        window.fly(from: start, to: tip, outline: rect, label: target.label)
        at = (id, tip)
        watchClicks()
    }

    /// Marks the area they dragged over (global, top-left), dashed, until Guide's done with it.
    func mark(_ area: CGRect) {
        hideWork?.cancel()
        let cocoa = Self.cocoa(area)
        let center = NSPoint(x: cocoa.midX, y: cocoa.midY)
        guard let screen = NSScreen.screens.first(where: { NSPointInRect(center, $0.frame) }) ?? NSScreen.main else { return }
        let window = windows[screen.displayID] ?? OverlayWindow(screen: screen)
        windows[screen.displayID] = window
        window.reposition(on: screen)
        window.mark(cocoa)
    }

    /// Settings' "Show Me": the pointer, in the colour picked, at the middle of the main screen.
    func demo() {
        guard let screen = NSScreen.screens.first else { return }
        let size = screen.frame.size
        point(at: GuideTarget(rect: CGRect(x: size.width / 2 - 70, y: size.height / 2 - 16, width: 140, height: 32),
                              point: CGPoint(x: size.width / 2, y: size.height / 2), label: "Like this"))
        hide(after: 2.4)
    }

    /// Fades out after `delay` (now, by default).
    func hide(after delay: TimeInterval = 0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hideNow() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func hideNow() {
        windows.values.forEach { $0.fadeOut() }
        at = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    /// A click anywhere means the step's done (or they've moved on): the pointer gets out of the way.
    private func watchClicks() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { GuideOverlay.shared.hide(after: 0.15) }
        }
    }

    /// Accessibility's top-left coordinates, as Cocoa's bottom-left ones.
    static func cocoa(_ p: CGPoint) -> NSPoint {
        NSPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
    }

    static func cocoa(_ r: CGRect) -> NSRect {
        NSRect(x: r.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - r.maxY, width: r.width, height: r.height)
    }
}

/// One display's clear window, and the pointer, outline and label drawn in it.
@MainActor
private final class OverlayWindow {
    private let panel: NSPanel
    private let root = CALayer()
    private let pointer = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let labelBox = CALayer()
    private let labelText = CATextLayer()
    /// The area they picked, dashed.
    private let picked = CAShapeLayer()

    init(screen: NSScreen) {
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Above the menu bar and open menus, so it can point into them.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = root
        root.frame = view.bounds
        panel.contentView = view

        let scale = screen.backingScaleFactor

        for shape in [outline, ring] {
            shape.lineWidth = 2.5
            shape.shadowRadius = 10
            shape.shadowOpacity = 0.9
            shape.shadowOffset = .zero
            shape.opacity = 0
        }

        // A cursor-like arrow, tip at the layer's origin, so its position is where it points.
        let arrow = CGMutablePath()
        arrow.move(to: .zero)
        arrow.addLine(to: CGPoint(x: 0, y: -21))
        arrow.addLine(to: CGPoint(x: 5.2, y: -16))
        arrow.addLine(to: CGPoint(x: 9, y: -24.5))
        arrow.addLine(to: CGPoint(x: 12.4, y: -23))
        arrow.addLine(to: CGPoint(x: 8.7, y: -14.8))
        arrow.addLine(to: CGPoint(x: 15.5, y: -14.8))
        arrow.closeSubpath()
        pointer.path = arrow
        pointer.lineWidth = 1.6
        pointer.lineJoin = .round
        pointer.shadowRadius = 8
        pointer.shadowOpacity = 1
        pointer.shadowOffset = .zero
        pointer.bounds = .zero
        pointer.opacity = 0

        labelBox.backgroundColor = NSColor(white: 0.08, alpha: 0.88).cgColor
        labelBox.borderWidth = 1
        labelBox.cornerRadius = 9
        labelBox.opacity = 0
        labelText.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        labelText.fontSize = 12.5
        labelText.foregroundColor = NSColor.white.cgColor
        labelText.alignmentMode = .center
        labelText.contentsScale = scale
        labelBox.addSublayer(labelText)

        picked.fillColor = nil
        picked.lineWidth = 1.5
        picked.lineDashPattern = [6, 4]
        picked.opacity = 0
        for layer in [picked, outline, ring, labelBox, pointer] { root.addSublayer(layer) }
        for layer in [picked, outline, ring, pointer, labelBox] { layer.contentsScale = scale }
        paint()
    }

    /// The colours picked in Settings, read each time it flies (so a change shows at once).
    private func paint() {
        let s = AppSettings.shared
        let ink: NSColor, edge: NSColor, glow: NSColor
        switch s.guidePointer {
        case .accent: (ink, edge, glow) = (.controlAccentColor, .white, .controlAccentColor)
        // A piece of the notch: black, a white rim, and a dark halo so the rim reads on white too.
        case .notch: (ink, edge, glow) = (.black, .white, .black)
        case .custom:
            let c = NSColor(hex: s.guidePointerHex) ?? .systemOrange
            (ink, edge, glow) = (c, .white, c)
        }
        let line = s.guidePointer == .notch ? NSColor.white : ink
        pointer.fillColor = ink.cgColor
        pointer.strokeColor = edge.cgColor
        pointer.shadowColor = glow.cgColor
        for shape in [outline, ring] {
            shape.strokeColor = line.cgColor
            shape.shadowColor = glow.cgColor
        }
        outline.fillColor = line.withAlphaComponent(s.guidePointer == .notch ? 0.08 : 0.10).cgColor
        ring.fillColor = line.withAlphaComponent(s.guidePointer == .notch ? 0.12 : 0.18).cgColor
        // A pale pointer on a white page: the halo turns dark, so the edge still shows.
        if Ink.luminance(ink) > 0.45 {
            for shape in [pointer, outline, ring] { shape.shadowColor = NSColor.black.cgColor }
        }
        labelBox.borderColor = line.withAlphaComponent(0.7).cgColor
        picked.strokeColor = line.withAlphaComponent(0.8).cgColor
        picked.shadowColor = (s.guidePointer == .notch ? NSColor.black : NSColor.clear).cgColor
        picked.shadowRadius = 3
        picked.shadowOpacity = 0.8
        picked.shadowOffset = .zero
    }

    /// The picked area (Cocoa screen coordinates), dashed, on its own (no pointer yet).
    func mark(_ area: NSRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        paint()
        panel.alphaValue = 1
        let o = local(area.origin)
        picked.path = CGPath(roundedRect: CGRect(origin: o, size: area.size).insetBy(dx: -2, dy: -2), cornerWidth: 6, cornerHeight: 6, transform: nil)
        picked.opacity = 1
        CATransaction.commit()
    }

    func reposition(on screen: NSScreen) {
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        root.frame = NSRect(origin: .zero, size: screen.frame.size)
        panel.orderFrontRegardless()
    }

    /// Screen (Cocoa) coordinates into the window's.
    private func local(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x - panel.frame.minX, y: p.y - panel.frame.minY) }

    func fly(from start: NSPoint, to end: NSPoint, outline target: NSRect?, label: String) {
        let a = local(start), b = local(end)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let distance = hypot(b.x - a.x, b.y - a.y)
        let duration = reduceMotion ? 0 : min(0.95, max(0.45, Double(distance) / 1400))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        paint()
        panel.alphaValue = 1
        pointer.position = b
        pointer.opacity = 1
        outline.opacity = 0
        ring.opacity = 0
        labelBox.opacity = 0
        CATransaction.commit()

        if duration > 0 {
            // An arc, bowed to one side the way a hand moves, not a straight line.
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let bow = min(160, distance * 0.25)
            let nx = -(b.y - a.y) / max(distance, 1), ny = (b.x - a.x) / max(distance, 1)
            let control = CGPoint(x: mid.x + nx * bow, y: mid.y + ny * bow)
            let path = CGMutablePath()
            path.move(to: a)
            path.addQuadCurve(to: b, control: control)
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            move.duration = duration
            move.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            pointer.add(move, forKey: "fly")
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.6
            grow.toValue = 1
            grow.duration = duration
            pointer.add(grow, forKey: "grow")
        }

        // Then the outline (or ring) and the label, once it's there.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration * 0.85) { [weak self] in
            self?.arrive(at: b, outline: target.map { NSRect(origin: self?.local($0.origin) ?? .zero, size: $0.size) }, label: label)
        }
    }

    private func arrive(at p: CGPoint, outline target: NSRect?, label: String) {
        let shape: CAShapeLayer
        let box: CGRect
        if let target, target.width < 900, target.height < 600 {
            shape = outline
            box = target.insetBy(dx: -5, dy: -4)
            outline.path = CGPath(roundedRect: box, cornerWidth: min(10, box.height / 2), cornerHeight: min(10, box.height / 2), transform: nil)
        } else {
            shape = ring
            box = CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44)
            ring.path = CGPath(ellipseIn: box, transform: nil)
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        shape.opacity = 1
        CATransaction.commit()
        let pulse = CABasicAnimation(keyPath: "shadowRadius")
        pulse.fromValue = 4
        pulse.toValue = 14
        pulse.duration = 0.9
        pulse.autoreverses = true
        pulse.repeatCount = 3
        shape.add(pulse, forKey: "pulse")

        placeLabel(label, near: box, tip: p)
    }

    /// The label beside the arrow, else under what's pointed at (above it near the bottom), kept on screen.
    private func placeLabel(_ label: String, near box: CGRect, tip: CGPoint) {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        // A name with no words in it ("1024 × 665") says less than the outline does.
        guard text.contains(where: \.isLetter) else { return }
        labelText.string = text
        let width = min(320, (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width + 22)
        let height: CGFloat = 26
        let bounds = root.bounds
        var x = tip.x + 20
        var y = tip.y - 30 - height / 2
        if x + width > bounds.width - 8 || y < 8 {
            x = min(max(8, box.midX - width / 2), bounds.width - width - 8)
            y = box.minY - height - 10
            if y < 8 { y = box.maxY + 10 }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        labelBox.frame = CGRect(x: x, y: y, width: width, height: height)
        labelText.frame = CGRect(x: 6, y: 5, width: width - 12, height: 17)
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        labelBox.opacity = 1
        CATransaction.commit()
    }

    func fadeOut() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { [panel, weak self] in
            MainActor.assumeIsolated {
                guard panel.alphaValue == 0 else { return }
                panel.orderOut(nil)
                self?.picked.opacity = 0
            }
        })
    }
}
