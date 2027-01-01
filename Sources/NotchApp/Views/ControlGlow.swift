import AppKit
import QuartzCore

/// How the edge of the screen looks while an AI is in control. There's no "off": it's how they know not
/// to touch anything.
enum ControlGlowStyle: String, CaseIterable, Identifiable {
    /// The search bar's glow, round the whole screen.
    case glow
    /// The same colours as a thin line with a faint bloom.
    case subtle
    /// The search bar's shimmer: white light running along the edge, no colour.
    case shimmer

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// A ring of light around the edge of every display while an AI is working this Mac's mouse, keyboard
/// or windows: hands off until it goes. It goes the moment a step is the person's (a yes, a sign-in, a
/// question), and comes back when the AI carries on.
///
/// Clicks go through it, and Guide's own look at the screen leaves out NotchApp's windows. All Core
/// Animation, at 30 frames a second: nothing re-renders while it turns.
@MainActor
final class ControlGlow {
    static let shared = ControlGlow()

    /// Who can be in control.
    enum Holder: Hashable { case guide, parts, preview }

    private var holders: Set<Holder> = []
    private var windows: [CGDirectDisplayID: GlowWindow] = [:]
    private var screensObserver: NSObjectProtocol?
    private var previewEnd: DispatchWorkItem?

    var isOn: Bool { !holders.isEmpty }

    /// `holder` took control, or let go of it. Saying the same twice does nothing.
    func set(_ holder: Holder, _ on: Bool) {
        let was = isOn
        if on { holders.insert(holder) } else { holders.remove(holder) }
        guard isOn != was else { return }
        DebugHooks.log("ControlGlow: \(isOn ? "on" : "off")")
        isOn ? show() : hide()
    }

    /// Settings: the look picked, for a few seconds.
    func preview() {
        previewEnd?.cancel()
        set(.preview, true)
        show() // On already: in the new look.
        let end = DispatchWorkItem { ControlGlow.shared.set(.preview, false) }
        previewEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: end)
    }

    private func show() {
        if screensObserver == nil {
            // A display connected, or its size changed, along the way.
            screensObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                     object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    let glow = ControlGlow.shared
                    glow.windows.values.forEach { $0.close() }
                    glow.windows = [:]
                    if glow.isOn { glow.show() }
                }
            }
        }
        for screen in NSScreen.screens {
            let style = AppSettings.shared.controlGlow
            if let old = windows[screen.displayID], old.style != style {
                old.close()
                windows[screen.displayID] = nil
            }
            let window = windows[screen.displayID] ?? GlowWindow(frame: screen.frame, style: style)
            windows[screen.displayID] = window
            window.fadeIn()
        }
    }

    private func hide() {
        for (id, window) in windows {
            window.fadeOut { [weak self] in
                // Gone altogether, not kept see-through over the screen (unless it's back on).
                guard let self, !self.isOn, self.windows[id] === window else { return }
                window.close()
                self.windows[id] = nil
            }
        }
    }
}

/// One display's glow.
@MainActor
final class GlowWindow {
    let panel: NSPanel
    private let root = CALayer()
    let style: ControlGlowStyle
    /// A soft bloom and a crisp line, their colours turning opposite ways, as round the search bar.
    private var gradients: [(layer: CAGradientLayer, period: Double, direction: Double)] = []

    private static let colors: [CGColor] = SearchGlow.palette.map { CGColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
    /// Two white lights with tails. Never quite dark between them, so the edge always reads as lit.
    private static let shimmer: [CGColor] = [0.3, 0.3, 0.6, 1, 0.3, 0.3, 0.6, 1, 0.3].map { CGColor(gray: 1, alpha: $0) }

    init(frame: NSRect, style: ControlGlowStyle) {
        self.style = style
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // Over apps and the menu bar, under the notch (and Guide's strip, with its Stop button).
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none

        let size = frame.size
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer = root
        panel.contentView = view
        root.frame = view.bounds
        root.opacity = 0

        do {
            // Light alone is lost over a white window: a soft shade under it, stronger under the white one.
            let shade = CALayer()
            shade.frame = root.bounds
            shade.backgroundColor = CGColor(gray: 0, alpha: style == .shimmer ? 0.45 : 0.3)
            shade.mask = Self.mask(size) { exp(-$0 * $0 / 128) }
            root.addSublayer(shade)
        }
        // How bright the light is at each point in from the edge.
        let bloom: (Double) -> Double, line: (Double) -> Double
        switch style {
        case .glow: bloom = { 0.8 * exp(-$0 * $0 / 200) + 0.16 * exp(-$0 / 16) }; line = { $0 < 3 ? 1 : 0 }
        case .subtle: bloom = { 0.35 * exp(-$0 * $0 / 60) }; line = { $0 < 2 ? 0.85 : 0 }
        case .shimmer: bloom = { 0.5 * exp(-$0 * $0 / 90) }; line = { $0 < 2 ? 1 : 0 }
        }
        // The shimmer's two turn together, so the soft light stays with the bright one.
        add(bloom, size, period: style == .shimmer ? 8 : 14, direction: style == .shimmer ? -1 : 1, from: 0)
        add(line, size, period: style == .shimmer ? 8 : 10, direction: -1, from: style == .shimmer ? 0 : 2 * .pi / 3)
    }

    private func add(_ light: (Double) -> Double, _ size: CGSize, period: Double, direction: Double, from angle: Double) {
        let masked = CALayer()
        masked.frame = root.bounds
        masked.mask = Self.mask(size, light)
        let gradient = CAGradientLayer()
        // Big enough to cover the corners at any angle.
        let side = hypot(size.width, size.height)
        gradient.type = .conic
        gradient.colors = style == .shimmer ? Self.shimmer : Self.colors
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: size.width / 2, y: size.height / 2)
        gradient.setValue(angle, forKeyPath: "transform.rotation.z")
        masked.addSublayer(gradient)
        root.addSublayer(masked)
        gradients.append((gradient, period, direction))
    }

    func fadeIn() {
        panel.orderFrontRegardless()
        fade(to: 1, over: 0.45)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let slow = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        for (gradient, period, direction) in gradients where gradient.animation(forKey: "turn") == nil {
            let angle = gradient.value(forKeyPath: "transform.rotation.z") as? Double ?? 0
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = angle
            turn.toValue = angle + direction * 2 * .pi
            turn.duration = period
            turn.repeatCount = .infinity
            turn.preferredFrameRateRange = slow
            gradient.add(turn, forKey: "turn")
        }
    }

    func fadeOut(then done: @escaping @MainActor () -> Void) {
        fade(to: 0, over: 0.35)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { done() } }
    }

    func close() {
        gradients.forEach { $0.layer.removeAllAnimations() }
        panel.orderOut(nil)
    }

    private func fade(to opacity: Float, over duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = root.presentation()?.opacity ?? root.opacity
        fade.toValue = opacity
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        root.opacity = opacity
        root.add(fade, forKey: "fade")
    }

    /// Where the light shows: `light` is how bright it is, that many points in from the edge. Drawn once.
    private static func mask(_ size: CGSize, _ light: (Double) -> Double) -> CALayer {
        let mask = CALayer()
        mask.frame = CGRect(origin: .zero, size: size)
        mask.contents = image(size, light)
        return mask
    }

    private static func image(_ size: CGSize, _ light: (Double) -> Double) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(origin: .zero, size: size)
        let depth = 60, corner: CGFloat = 14
        c.setBlendMode(.copy)
        c.setFillColor(CGColor(gray: 1, alpha: light(0)))
        c.fill(all)
        // From the edge in: each smaller rounded box over the one around it.
        for i in 1...depth {
            c.setFillColor(CGColor(gray: 1, alpha: i == depth ? 0 : min(1, light(Double(i)))))
            c.addPath(CGPath(roundedRect: all.insetBy(dx: CGFloat(i), dy: CGFloat(i)), cornerWidth: corner, cornerHeight: corner, transform: nil))
            c.fillPath()
        }
        return c.makeImage()
    }
}
