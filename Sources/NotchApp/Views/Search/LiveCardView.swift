import IOSurface
import NotchKit
import SwiftUI

/// The answer to what's being typed, as it's typed: the number on the left, and a picture of it in
/// dots on the right that turns into the next one as the question changes.
struct LiveCardView: View {
    let card: LiveCard
    let selected: Bool
    /// What Return does: "Copy", "Start", "Again".
    var hint = "Copy"
    /// Return does it, rather than only a click.
    var key = true
    let copied: Bool
    var onScreen = true

    static let height: CGFloat = 104
    /// Code and the like: as tall as the notch has room for over one row.
    static let tallHeight: CGFloat = 138
    static func height(of card: LiveCard) -> CGFloat { card.isTall ? tallHeight : height }
    /// Concentric with the list's surface around it.
    private static let radius = SuggestionList.radius - SuggestionList.inset
    /// The dots' end of the card.
    static let pictureWidth: CGFloat = 230
    /// Less of it in a narrow chat, where the words need the room more.
    static func pictureWidth(in width: CGFloat) -> CGFloat { min(pictureWidth, width * 0.45) }

    var body: some View {
        // Once a minute is enough for the words; the dots keep their own seconds.
        Group {
            if counting {
                TimelineView(.periodic(from: .now, by: 1)) { content(at: $0.date) }
            } else {
                TimelineView(.everyMinute) { content(at: $0.date) }
            }
        }
        .frame(height: Self.height(of: card))
    }

    /// Ticking: its digits change at once, as a clock's do.
    private var counting: Bool { if case .timer(_, _?, _, _) = card { true } else { false } }

    private func content(at now: Date) -> some View {
        let title = card.title(at: now), detail = card.detail(at: now, keyed: false)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        return GeometryReader { room in
          if case .drawn(let drawn) = card, let face = drawn.face {
            FaceCard(card: drawn, face: face, colors: Self.colors(drawn.hue), hint: { AnyView(action(ink: $0)) }, width: room.size.width)
                .frame(width: room.size.width, height: room.size.height)
                .foregroundStyle(.white)
                .transition(.opacity)
          } else { ZStack(alignment: .leading) {
            DotsView(card: card, onScreen: onScreen)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                action()
                Spacer(minLength: 0)
                Text(title)
                    .font(.system(size: 38, weight: .semibold))
                    .tracking(-0.8)
                    .contentTransition(still || counting ? .identity : .numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                HStack(spacing: 10) {
                    Text(detail)
                        .contentTransition(.opacity)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // What they're worth is said whole: the sum is in the bar as well.
                    if let key = card.key { legend(key) }
                }
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white)
            .padding(.leading, 14)
            .padding(.trailing, Self.pictureWidth(in: room.size.width))
            .padding(.top, 9)
            .padding(.bottom, 11)
            .animation(counting ? nil : still ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.15), value: title)
            .animation(.easeOut(duration: 0.2), value: detail)
          } }
        }
        .background { background(at: now) }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(.white.opacity(card.leads && selected ? 0.4 : 0.1), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(card.detail(at: now))")
        .accessibilityAddTraits(card.isAnswer ? .isButton : [])
    }

    /// What Return does, in the corner.
    private func action(ink: Color = .white) -> some View {
        HStack(spacing: 5) {
            Text(copied ? "Copied" : hint)
            if !copied, key { KeyCap(text: "↩", onAccent: true, ink: ink) }
        }
        .foregroundStyle(ink)
        .font(.system(size: 11, weight: .medium))
        .opacity(card.leads && (selected || copied) ? 0.85 : 0)
    }

    private func legend(_ key: Counting.Key) -> some View {
        HStack(spacing: 7) {
            ForEach(key.dots, id: \.size) { dot in
                HStack(spacing: 3.5) {
                    Circle().fill(Color(rgb: 0x7FE3D4)).frame(width: [9, 6.5, 4.5][dot.size], height: [9, 6.5, 4.5][dot.size])
                    Text(dot.name)
                }
            }
        }
        .fixedSize()
        .layoutPriority(1)
    }

    /// Deep, so the card belongs to the black notch, and a colour for each kind of question.
    private func background(at now: Date) -> some View {
        let colors: (UInt32, UInt32) = switch card {
        case .globe: (0x16306B, 0x0B1738)
        case .clock: card.isNight(at: now) ? (0x1A1B4B, 0x090A20) : (0x9C5216, 0x43200C)
        case .bill: (0x0F4A36, 0x072419)
        case .timer: (0x4A1F47, 0x210C22)
        case .drawn(let drawn): Self.colors(drawn.hue)
        }
        return RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
            .fill(LinearGradient(colors: [Color(rgb: colors.0), Color(rgb: colors.1)], startPoint: .topTrailing, endPoint: .bottomLeading))
            .animation(.easeInOut(duration: 0.35), value: colors.0)
    }
}

extension LiveCardView {
    fileprivate static func colors(_ hue: DrawnCard.Hue) -> (UInt32, UInt32) {
        switch hue {
        case .blue: (0x16306B, 0x0B1738)
        case .night: (0x1A1B4B, 0x090A20)
        case .amber: (0x9C5216, 0x43200C)
        case .green: (0x0F4A36, 0x072419)
        case .violet: (0x35256E, 0x170F35)
        case .teal: (0x0C4A50, 0x062327)
        case .plum: (0x4A1F47, 0x210C22)
        case .slate: (0x2A3550, 0x121828)
        case .red: (0x6B1F1F, 0x2C0D0D)
        case .sky: (0x1D5A8C, 0x0C2A47)
        case .neutral: (0x2B2B30, 0x141416)
        }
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

    /// As it is now, for good: a reply in a chat keeps the time it was asked at. Nil for a timer, which goes on.
    func settled(at now: Date = Date()) -> DrawnCard? {
        let hue: DrawnCard.Hue
        switch self {
        case .drawn(let card): return card
        case .timer: return nil
        case .globe: hue = .blue
        case .clock: hue = isNight(at: now) ? .night : .amber
        case .bill: hue = .green
        }
        return DrawnCard(title(at: now), detail(at: now), picture(at: now), hue, copy: copy)
    }

    func picture(at now: Date) -> DotField.Picture {
        func at(_ place: Place?) -> SIMD2<Double>? { place.map { [$0.latitude, $0.longitude] } }
        switch self {
        case let .globe(from, to, _): return .globe(from: at(from), to: at(to))
        case .clock: return .clock(seconds: local(now)?.seconds ?? 0, night: isNight(at: now))
        case let .bill(_, _, people, tip): return .shares(count: people, tip: tip / (100 + tip))
        case let .timer(total, _, _, _): return .drain(total: Int(total), left: secondsLeft(at: now))
        case .drawn(let card): return card.picture
        }
    }
}

/// The dots, in a layer of their own. Draws only while they're moving: a settled card costs nothing
/// (a clock or a timer moves once a second).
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
        let end = LiveCardView.pictureWidth(in: bounds.width)
        let room = CGRect(x: bounds.width - end, y: 6, width: end - 14, height: bounds.height - 12)
        let picture = card.picture(at: Date())
        let ticked = link == nil && !redraw && Self.isTick(from: field.picture, to: picture)
        let changed = field.show(picture, in: room, from: CGPoint(x: bounds.width / 2, y: 0))
        switch card {
        case .clock, .timer(_, _?, _, _): tick()
        default: second?.invalidate(); second = nil
        }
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

    /// The same clock or timer, a second or so later.
    private static func isTick(from old: DotField.Picture?, to new: DotField.Picture) -> Bool {
        if case let .drain(before, had)? = old, case let .drain(total, left) = new { return before == total && (1...2).contains(had - left) }
        guard case let .clock(before, wasNight)? = old, case let .clock(after, night) = new, wasNight == night else { return false }
        return (1...2).contains(after - before)
    }
}
