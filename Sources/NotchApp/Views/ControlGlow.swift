import AppKit
import QuartzCore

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

    var isOn: Bool { !holders.isEmpty }

    /// `holder` took control, or let go of it. Saying the same twice does nothing.
    func set(_ holder: Holder, _ on: Bool) {
        let was = isOn
        if on { holders.insert(holder) } else { holders.remove(holder) }
        guard isOn != was else { return }
        DebugHooks.log("ControlGlow: \(isOn ? "on" : "off")")
        isOn ? show() : hide()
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
            let window = windows[screen.displayID] ?? GlowWindow(frame: screen.frame)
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
    private let colors = CAGradientLayer()

    /// Violet, pink, coral, peach, sky: `ThinkingRing`'s colours, around and back to the start.
    private static let palette: [CGColor] = [
        (0.74, 0.51, 0.95), (0.96, 0.45, 0.82), (1.00, 0.40, 0.47), (1.00, 0.73, 0.44), (0.47, 0.77, 0.98), (0.74, 0.51, 0.95),
    ].map { CGColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) }

    init(frame: NSRect) {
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

        // Big enough to cover the corners at any angle.
        let side = hypot(size.width, size.height)
        colors.type = .conic
        colors.colors = Self.palette
        colors.startPoint = CGPoint(x: 0.5, y: 0.5)
        colors.endPoint = CGPoint(x: 0.5, y: 0)
        colors.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        colors.position = CGPoint(x: size.width / 2, y: size.height / 2)
        root.addSublayer(colors)

        let mask = CALayer()
        mask.frame = root.bounds
        mask.contents = Self.edge(size)
        root.mask = mask
    }

    func fadeIn() {
        panel.orderFrontRegardless()
        fade(to: 1, over: 0.45)
        guard colors.animation(forKey: "turn") == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let slow = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 9
        turn.repeatCount = .infinity
        turn.preferredFrameRateRange = slow
        colors.add(turn, forKey: "turn")
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 1
        breathe.toValue = 0.8
        breathe.duration = 1.9
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.preferredFrameRateRange = slow
        colors.add(breathe, forKey: "breathe")
    }

    func fadeOut(then done: @escaping @MainActor () -> Void) {
        fade(to: 0, over: 0.35)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { done() } }
    }

    func close() {
        colors.removeAllAnimations()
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

    /// Where the light shows: brightest at the very edge, falling away softly inward. Drawn once.
    private static func edge(_ size: CGSize) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(origin: .zero, size: size)
        let depth = 36, corner: CGFloat = 14
        c.setBlendMode(.copy)
        // From the edge in: each smaller rounded box is a little clearer than the one around it.
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(all)
        for i in 1...depth {
            let x = Double(i) / 11
            let alpha = i == depth ? 0 : exp(-x * x / 2)
            c.setFillColor(CGColor(gray: 1, alpha: alpha))
            c.addPath(CGPath(roundedRect: all.insetBy(dx: CGFloat(i), dy: CGFloat(i)), cornerWidth: corner, cornerHeight: corner, transform: nil))
            c.fillPath()
        }
        return c.makeImage()
    }
}
