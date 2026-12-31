import IOSurface
import NotchKit
import SwiftUI

/// The answer to what's being typed, as it's typed: the number on the left, and a picture of it in
/// dots on the right that turns into the next one as the question changes.
struct LiveCardView: View {
    let card: LiveCard
    let selected: Bool
    let copied: Bool
    var onScreen = true

    static let height: CGFloat = 104
    /// Concentric with the list's surface around it.
    private static let radius = SuggestionList.radius - SuggestionList.inset
    /// The dots' end of the card.
    static let pictureWidth: CGFloat = 230

    var body: some View {
        // Once a minute is enough for the words; the dots keep their own seconds.
        TimelineView(.everyMinute) { context in
            content(at: context.date)
        }
        .frame(height: Self.height)
    }

    private func content(at now: Date) -> some View {
        let title = card.title(at: now), detail = card.detail(at: now)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        return ZStack(alignment: .leading) {
            DotsView(card: card, onScreen: onScreen)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(copied ? "Copied" : "Copy")
                    if !copied { KeyCap(text: "↩", onAccent: true) }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .opacity(card.isAnswer && (selected || copied) ? 1 : 0)
                Spacer(minLength: 0)
                Text(title)
                    .font(.system(size: 38, weight: .semibold))
                    .tracking(-0.8)
                    .contentTransition(still ? .opacity : .numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .contentTransition(.opacity)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(.white)
            .padding(.leading, 14)
            .padding(.trailing, Self.pictureWidth)
            .padding(.top, 9)
            .padding(.bottom, 11)
            .animation(still ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.15), value: title)
            .animation(.easeOut(duration: 0.2), value: detail)
        }
        .background { background(at: now) }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(.white.opacity(card.isAnswer && selected ? 0.4 : 0.1), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAddTraits(card.isAnswer ? .isButton : [])
    }

    /// Deep, so the card belongs to the black notch, and a colour for each kind of question.
    private func background(at now: Date) -> some View {
        let colors: (UInt32, UInt32) = switch card {
        case .globe: (0x16306B, 0x0B1738)
        case .clock: card.isNight(at: now) ? (0x1A1B4B, 0x090A20) : (0x9C5216, 0x43200C)
        case .bill: (0x0F4A36, 0x072419)
        }
        return RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
            .fill(LinearGradient(colors: [Color(rgb: colors.0), Color(rgb: colors.1)], startPoint: .topTrailing, endPoint: .bottomLeading))
            .animation(.easeInOut(duration: 0.35), value: colors.0)
    }
}

private extension Color {
    init(rgb: UInt32) {
        let c = DotField.Color(rgb)
        self.init(.sRGB, red: Double(c.r), green: Double(c.g), blue: Double(c.b))
    }
}

extension LiveCard {
    private func local(_ now: Date) -> (seconds: Int, zone: TimeZone)? {
        guard case let .clock(_, zone, _) = self else { return nil }
        let there = Int(now.timeIntervalSince1970.rounded(.down)) + zone.secondsFromGMT(for: now)
        return ((there % 86_400 + 86_400) % 86_400, zone)
    }

    func isNight(at now: Date) -> Bool {
        guard let hour = local(now).map({ $0.seconds / 3600 }) else { return false }
        return hour < 7 || hour >= 19
    }

    func picture(at now: Date) -> DotField.Picture {
        func at(_ place: Place?) -> SIMD2<Double>? { place.map { [$0.latitude, $0.longitude] } }
        switch self {
        case let .globe(from, to, _): return .globe(from: at(from), to: at(to))
        case .clock: return .clock(seconds: local(now)?.seconds ?? 0, night: isNight(at: now))
        case let .bill(_, _, people, tip): return .shares(count: people, tip: tip / (100 + tip))
        }
    }
}

/// The dots, in a layer of their own. Draws only while they're moving: a settled card costs nothing
/// (a clock moves once a second, for its second hand).
private struct DotsView: NSViewRepresentable {
    let card: LiveCard
    let onScreen: Bool

    func makeNSView(context: Context) -> DotsLayerView { DotsLayerView() }
    func updateNSView(_ view: DotsLayerView, context: Context) { view.show(card, onScreen: onScreen) }
    static func dismantleNSView(_ view: DotsLayerView, coordinator: ()) { view.stop() }
}

final class DotsLayerView: NSView {
    private let field = DotField()
    private var card: LiveCard?
    private var onScreen = true
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var second: Timer?
    /// Drawn into in turn and shown as they are: a new image for every frame was copied to the
    /// window server each time, three times the work of drawing it.
    private var surfaces: [IOSurface] = []
    private var shown: IOSurface?
    private var scale: CGFloat = 2

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.actions = ["contents": NSNull()]
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ card: LiveCard, onScreen: Bool) {
        self.card = card
        self.onScreen = onScreen
        refresh()
    }

    /// Drawing now, rather than settled.
    var isMoving: Bool { link != nil }

    func stop() {
        link?.invalidate()
        link = nil
        second?.invalidate()
        second = nil
    }

    override func layout() {
        super.layout()
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { refresh() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    /// Points the dots at the card as it is now, and gets them moving if they aren't there.
    private func refresh() {
        guard let card, window != nil, onScreen, bounds.width > 0 else { stop(); return }
        let wanted = window?.backingScaleFactor ?? 2
        let width = Int((bounds.width * wanted).rounded()), height = Int((bounds.height * wanted).rounded())
        var redraw = false
        if surfaces.first?.width != width || surfaces.first?.height != height {
            scale = wanted
            surfaces = (0..<3).compactMap { _ in Self.surface(width: width, height: height) }
            redraw = true
        }
        let room = CGRect(x: bounds.width - LiveCardView.pictureWidth, y: 6, width: LiveCardView.pictureWidth - 14, height: bounds.height - 12)
        let picture = card.picture(at: Date())
        let ticked = link == nil && !redraw && Self.isTick(from: field.picture, to: picture)
        let changed = field.show(picture, in: room, from: CGPoint(x: bounds.width / 2, y: 0))
        if case .clock = card { tick() } else { second?.invalidate(); second = nil }
        guard changed || redraw else { return }
        if window?.screen == nil || ticked {
            // On no display, so nothing would move them (pictures drawn for a test). Or only the second
            // hand has moved, which steps on like a watch's: springing there took 30 drawings a second.
            field.finish()
            draw()
        } else if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            field.finish()
            let fade = CATransition()
            fade.duration = 0.2
            layer?.add(fade, forKey: "fade")
            draw()
        } else if link == nil {
            last = 0
            link = displayLink(target: self, selector: #selector(frame(_:)))
            link?.add(to: .main, forMode: .common)
        }
    }

    /// The second hand, on the second.
    private func tick() {
        guard second == nil else { return }
        let now = Date().timeIntervalSince1970
        let timer = Timer(fire: Date(timeIntervalSince1970: now.rounded(.down) + 1.005), interval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        second = timer
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let moving = field.step(last == 0 ? 1.0 / 60 : now - last)
        last = now
        draw()
        if !moving {
            link.invalidate()
            self.link = nil
        }
    }

    private func draw() {
        // One the window server has finished with, and never the one on screen.
        let free = surfaces.filter { $0 !== shown }
        guard let next = free.first(where: { !$0.isInUse }) ?? free.first else { return }
        next.lock(options: [], seed: nil)
        field.draw(into: next.baseAddress.assumingMemoryBound(to: UInt8.self), width: next.width, height: next.height,
                   rowBytes: next.bytesPerRow, scale: Float(scale))
        // A picture of the window can't include a surface, so one drawn for a test gets an image.
        layer?.contents = window?.screen == nil ? Self.image(next) : next
        next.unlock(options: [], seed: nil)
        shown = next
    }

    private static func surface(width: Int, height: Int) -> IOSurface? {
        let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])
        if let surface, let colors = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, colors)
        }
        return surface
    }

    private static func image(_ surface: IOSurface) -> CGImage? {
        CGContext(data: surface.baseAddress, width: surface.width, height: surface.height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
    }

    /// The same clock, a second or so later.
    private static func isTick(from old: DotField.Picture?, to new: DotField.Picture) -> Bool {
        guard case let .clock(before, wasNight)? = old, case let .clock(after, night) = new, wasNight == night else { return false }
        return (1...2).contains(after - before)
    }
}
