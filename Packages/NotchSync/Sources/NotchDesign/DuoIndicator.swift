import SwiftUI

/// The Duo: a status ring open at the bottom, a bolt cut into its top while charging, a glyph in
/// the middle, and four dots that carry the circle on across the opening. NotchApp's Duo Glance on
/// the Mac and the battery in NotchApp Pocket both draw this one.
///
/// Its measures copy the "Duo" indicator in Droppy's iPhone app exactly: taken from its screenshot
/// (a 123 px ring), then tuned by rendering this view at that scale and diffing it against the
/// screenshot pixel by pixel. iOS/scripts/duo-check has the scripts; the mean error left is 1.0 for
/// the arc, 2.0 for the bolt and 0.2 for the dots, of 255: the screenshot's own compression.
///
/// Layout: the view is the ring's square (its outer width, both ways). The bolt rises a little
/// above it and the dots reach a hair below, as in Droppy's.
public struct DuoIndicator<Middle: View>: View, Animatable {
    /// 0…1 of the arc filled, from its bottom-left end, clockwise.
    public var level: Double
    public var charging: Bool
    public var fill: Color
    /// The four dots, left to right: a colour lights one, nil leaves it grey.
    public var dots: [Color?]
    public var track: Color
    public var unlitDot: Color
    public var bolt: Color
    public var geometry: DuoGeometry
    /// The middle, given how many points one px of the 123 px reference is (Droppy's Wi-Fi is a
    /// bold 48 px glyph: `.font(.system(size: 48 * k, weight: .bold))`).
    private let middle: (CGFloat) -> Middle

    public init(level: Double, charging: Bool, fill: Color, dots: [Color?] = [],
                track: Color = DuoColors.grey, unlitDot: Color = DuoColors.grey, bolt: Color = DuoColors.boltGrey,
                geometry: DuoGeometry = .measured, @ViewBuilder middle: @escaping (CGFloat) -> Middle) {
        self.level = level
        self.charging = charging
        self.fill = fill
        self.dots = dots
        self.track = track
        self.unlitDot = unlitDot
        self.bolt = bolt
        self.geometry = geometry
        self.middle = middle
    }

    nonisolated public var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    /// The reference ring's outer width.
    public static var reference: CGFloat { DuoGeometry.reference }
    private static var boltSymbol: Int { 1 }

    public var body: some View {
        GeometryReader { geo in
            let g = geometry
            let side = min(geo.size.width, geo.size.height)
            let k = side / Self.reference
            // Room around the ring for the bolt above and the dots below, so nothing is clipped. A
            // whole number of points: a fraction would shift what's placed against what's drawn.
            let pad = (side * 0.12).rounded(.up)
            let centre = CGPoint(x: geo.size.width / 2 + pad, y: geo.size.height / 2 + pad)
            ZStack(alignment: .topLeading) {
                Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
                    let from = 360 - g.end, to = g.end + 360
                    let style = StrokeStyle(lineWidth: g.stroke * k, lineCap: .round)
                    let boltCentre = CGPoint(x: centre.x + g.boltDX * k, y: centre.y - g.boltAbove * k)
                    context.drawLayer { layer in
                        layer.stroke(Self.arc(centre, g.midRadius * k, from, to), with: .color(track), style: style)
                        let filled = (to - from) * min(1, max(0, level))
                        if filled > 0.01 {
                            layer.stroke(Self.arc(centre, g.midRadius * k, from, from + filled), with: .color(fill), style: style)
                        }
                        if charging {
                            // The bolt's room, punched out of the arc.
                            layer.blendMode = .destinationOut
                            let r = g.knockRadius * k
                            layer.fill(Path(ellipseIn: CGRect(x: boltCentre.x - r, y: boltCentre.y + g.knockDY * k - r,
                                                              width: r * 2, height: r * 2)), with: .color(.black))
                        }
                    }
                    if charging, let boltImage = context.resolveSymbol(id: Self.boltSymbol) {
                        // Drawn here, at exact coordinates like the arc: a placed view is rounded to
                        // whole pixels and can land a pixel off the cut-out made for it.
                        context.draw(boltImage, at: boltCentre, anchor: .center)
                    }
                    for (i, offset) in g.dotOffsets.enumerated() {
                        let d = g.dotDiameter * k
                        let rect = CGRect(x: centre.x + offset.x * k - d / 2, y: centre.y + offset.y * k - d / 2, width: d, height: d)
                        context.fill(Path(ellipseIn: rect), with: .color((i < dots.count ? dots[i] : nil) ?? unlitDot))
                    }
                } symbols: {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: g.boltSize * k, weight: g.boltWeight))
                        .foregroundStyle(bolt)
                        .tag(Self.boltSymbol)
                }
                middle(k)
                    .position(centre)
            }
            .frame(width: geo.size.width + pad * 2, height: geo.size.height + pad * 2)
            .offset(x: -pad, y: -pad)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// An arc from `a` to `b`, degrees from the top, clockwise.
    private static func arc(_ centre: CGPoint, _ radius: CGFloat, _ a: Double, _ b: Double) -> Path {
        Path { path in
            path.addArc(center: centre, radius: radius, startAngle: .degrees(a - 90), endAngle: .degrees(b - 90), clockwise: false)
        }
    }
}

/// Droppy's green and greys, measured from its screenshot: on black, and on iOS's light grouped
/// background.
/// Every measure, in px of the 123 px reference ring.
public struct DuoGeometry: Sendable {
    /// The reference ring's outer width, px.
    public static let reference: CGFloat = 123
    public var midRadius: CGFloat = 56.63
    public var stroke: CGFloat = 9.555
    /// Where the arc ends at the bottom, degrees from the top, clockwise (mirrored on the left).
    public var end: Double = 119.89
    /// While charging, a circle around the bolt is cut out of the arc (its ends there are
    /// concave, not round): its radius, and its centre's offset below the bolt's.
    public var knockRadius: CGFloat = 16.75
    public var knockDY: CGFloat = 1
    public var boltSize: CGFloat = 26.08
    public var boltWeight: Font.Weight = .semibold
    /// The bolt's centre, above the ring's (and right of it: the glyph isn't quite symmetric).
    public var boltAbove: CGFloat = 53.76
    public var boltDX: CGFloat = 0.1
    public var dotDiameter: CGFloat = 11.91
    /// From the ring's centre: on its own circle, about 21° apart.
    public var dotOffsets: [CGPoint] = [CGPoint(x: -29.43, y: 48.47), CGPoint(x: -10.5, y: 56.5),
                                        CGPoint(x: 10.55, y: 56.45), CGPoint(x: 29.5, y: 48.43)]
    public static let measured = DuoGeometry()
    public init() {}
}

public enum DuoColors {
    public static let green = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)
    public static let grey = adaptive(dark: (65, 65, 65), light: (182, 181, 186))
    public static let boltGrey = adaptive(dark: (136, 136, 136), light: (116, 116, 118))
    /// On a dark background whatever the system's look (the notch).
    public static let greyOnBlack = Color(red: 65 / 255, green: 65 / 255, blue: 65 / 255)
    public static let boltGreyOnBlack = Color(red: 136 / 255, green: 136 / 255, blue: 136 / 255)

    private static func adaptive(dark: (Double, Double, Double), light: (Double, Double, Double)) -> Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
        #endif
    }
}
