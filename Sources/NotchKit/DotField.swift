import CoreGraphics
import Foundation

/// One flock of dots that draws every live card: a globe, a clock, a bill in shares. The same dots
/// fly from one picture to the next, each pulled to its place by its own spring. Worked out and drawn
/// here, into plain memory: a few thousand dots take a fraction of a millisecond, with no GPU renderer
/// to start (SwiftUI's costs its window about 190 MB), and it draws the same in a test.
public final class DotField {
    public struct Color: Sendable, Equatable {
        public var r: Float, g: Float, b: Float
        public init(_ hex: UInt32) {
            (r, g, b) = (Float(hex >> 16 & 0xFF) / 255, Float(hex >> 8 & 0xFF) / 255, Float(hex & 0xFF) / 255)
        }
    }

    public enum Picture: Equatable, Sendable, Codable {
        /// Degrees. `to` on its own is one marked city.
        case globe(from: SIMD2<Double>?, to: SIMD2<Double>?)
        /// Seconds since midnight there.
        case clock(seconds: Int, night: Bool)
        /// `tip`: the share of the whole that's tip, 0–1.
        case shares(count: Int, tip: Double)
        /// A disc with `share` of it in the first colour.
        case pie(Double, UInt32, UInt32)
        case array(rows: Int, columns: Int)
        /// A dot for each one, in a colour for each part; the last `taken` are faint. See `counting`.
        case count([Int], taken: Int, below: Bool)
        /// Big dots, smaller and smallest: how many of each (hundreds, tens and ones of the smallest) in
        /// each part. The last part is faint when it's taken off.
        case places([Int], taken: Bool, below: Bool)
        /// So many equal piles of so many, and what's left over.
        case piles(Int, each: Int, left: Int)
        /// Where a number is, from nought.
        case line(Double)
        /// A dot for each day, the gone ones faint.
        case days(Int, done: Int)
        case picked(Int, of: Int, roll: UInt64)
        /// One length in two units.
        case rulers(Double, Double)
        case thermometer(Double)
        /// A day, in hours: what's taken, and where it is now.
        case band([SIMD2<Double>], from: Double, to: Double, now: Double?)
        /// Seconds since midnight in each place.
        case clocks([Int])
        /// Seconds left of a timer.
        case drain(total: Int, left: Int)
        case cell(Double, charging: Bool)
        /// How far the sun is through its day; nil when it's down.
        case arc(Double?)
        case moon(Double)
        case sky(LiveFacts.Weather.Kind, night: Bool)
        case coin(heads: Bool, roll: UInt64)
        case dice([Int], roll: UInt64)
        case moons(Int)
        case swatch(UInt32)
        /// Heights from 0 to 1, and where nought is.
        case plot([Double?], zero: Double)
        case bits([Bool])
        /// A number in some base: a column for each digit, as many dots high.
        case digits([Int], base: Int)
        case morse(String)

        /// Dots scatter on the way between kinds, and when something's thrown again.
        func scatters(from old: Picture?) -> Bool { old.map { $0.kind != kind || $0.roll != roll } ?? true }

        private var roll: UInt64 {
            switch self {
            case let .picked(_, _, roll), let .coin(_, roll), let .dice(_, roll): roll
            default: 0
            }
        }

        private var kind: Int {
            switch self {
            case .globe: 0
            case .clock: 1
            case .shares: 2
            case .pie: 3
            case .array: 4
            case .days: 5
            case .picked: 6
            case .rulers: 7
            case .thermometer: 8
            case .band: 9
            case .clocks: 10
            case .drain: 11
            case .cell: 12
            case .arc: 13
            case .moon: 14
            case .sky: 15
            case .coin: 16
            case .dice: 17
            case .moons: 18
            case .swatch: 19
            case .plot: 20
            case .bits: 21
            case .morse: 22
            case .count: 23
            case .places: 24
            case .line: 25
            case .piles: 26
            case .digits: 27
            }
        }
    }

    public static let accent = Color(0xFF6A3D)
    static let maxShares = 24
    private static let land: [SIMD3<Float>] = LandDots.all.map { unit(lat: $0.lat, lon: $0.lon) }
    private static let extra = 520 // the line between the cities, and their marks
    public static var count: Int { land.count + extra }

    private struct Dot {
        var p = SIMD2<Float>.zero, v = SIMD2<Float>.zero
        var color = SIMD3<Float>(1, 1, 1), alpha: Float = 0, size: Float = 0.5
        /// Stiffness: each its own, so they arrive as a swarm and not as a sheet.
        var pull: Float = 120
    }
    private struct Aim {
        var p = SIMD2<Float>.zero, color = SIMD3<Float>(1, 1, 1), alpha: Float = 0, size: Float = 0.5
    }

    private var dots: [Dot]
    private var aims: [Aim]
    public private(set) var picture: Picture?
    /// The part of the card the picture is in (points, top-left origin).
    private var area = CGRect.zero
    private var random = Generator(state: 7)

    // The globe turns as a whole: its middle, size, and how much of the line is drawn.
    private var turn = SIMD2<Float>(0.35, 0.2), turnTo = SIMD2<Float>(0.35, 0.2) // latitude, longitude in radians
    private var radius: Float = 56, radiusTo: Float = 56
    private var line: Float = 0

    public init() {
        dots = Array(repeating: Dot(), count: Self.count)
        aims = Array(repeating: Aim(), count: Self.count)
        for i in dots.indices { dots[i].pull = 70 + 150 * random.unit() }
    }

    /// Shows a picture: the dots set off for it on the next steps. The first come from `source`.
    /// False when it's the one they're already making.
    @discardableResult public func show(_ new: Picture, in area: CGRect, from source: CGPoint) -> Bool {
        guard new != picture || area != self.area else { return false }
        let first = picture == nil, changed = new.scatters(from: picture)
        self.area = area
        if first {
            for i in dots.indices {
                let a = random.unit() * 2 * .pi, d = random.unit().squareRoot() * 26
                dots[i].p = [Float(source.x) + cos(a) * d * 2, Float(source.y) + sin(a) * d]
            }
        } else if changed {
            // A little scatter as they leave.
            for i in dots.indices { dots[i].v += [(random.unit() - 0.5) * 420, (random.unit() - 0.5) * 420] }
        }
        if case let .globe(from, to) = new {
            let ends = [from, to].compactMap { $0 }.map { Self.unit(lat: $0.x, lon: $0.y) }
            let small = Float(min(area.width, area.height)) / 2 - 7
            if ends.count == 2 {
                var middle = ends[0] + ends[1]
                if length(middle) < 0.05 { middle = [ends[0].y, -ends[0].x, 0.2] } // opposite sides of the Earth
                let center = middle / length(middle), straight = asin(max(-1, min(1, center.z)))
                turnTo = Self.angles(center)
                let half = acos(max(-1, min(1, dot(ends[0], ends[1])))) / 2
                // Seen from nearer the equator, so the way there curves instead of lying straight
                // across; less so for cities at the edges, which would go out of sight, or close
                // together, which fill the picture.
                let tilt = min(0.45, max(0, .pi / 2 - half) * 0.6) * min(1, half / 0.3)
                turnTo.x += tilt * (turnTo.x < -0.1 ? 1 : -1)
                // Never so far from the middle of the two that one goes round the back.
                let most = max(0, .pi / 2 - half) * 0.7
                turnTo.x = max(straight - most, min(straight + most, turnTo.x))
                // Close together: nearer, so there's a line to see.
                radiusTo = max(small, min(small * 2.1, small * 0.8 / max(0.05, sin(min(half, .pi / 2)))))
            } else if let one = ends.first {
                turnTo = Self.angles(one)
                radiusTo = small * 1.25
            } else {
                radiusTo = small
            }
            if changed { (radius, line) = (radiusTo, 0); if first || ends.isEmpty { turn = turnTo } }
            if ends.count < 2 { line = 0 }
            // The short way round.
            let away = turnTo.y - turn.y
            turnTo.y -= (away / (2 * .pi)).rounded() * 2 * .pi
        }
        picture = new
        aim()
        return true
    }

    /// Moves everything on by `seconds`. False once it's all where it belongs.
    @discardableResult public func step(_ seconds: Double) -> Bool {
        guard let picture else { return false }
        let dt = Float(min(seconds, 1.0 / 30))
        var moving = false
        if case let .globe(from, to) = picture {
            let ease = 1 - exp(-dt * 6.5)
            let before = turn, size = radius, drawn = line
            turn += (turnTo - turn) * ease
            radius += (radiusTo - radius) * ease
            if from != nil, to != nil { line = min(1, line + dt * 2.2) }
            if length(turnTo - turn) < 0.001 { turn = turnTo }
            if abs(radiusTo - radius) < 0.05 { radius = radiusTo }
            if turn != before || radius != size || line != drawn { moving = true; aim() }
        }
        let settle = 1 - exp(-dt * 9)
        dots.withUnsafeMutableBufferPointer { dots in
            aims.withUnsafeBufferPointer { aims in
                for i in dots.indices {
                    var d = dots[i]
                    let a = aims[i], off = a.p - d.p
                    d.v += (off * d.pull - d.v * (2 * d.pull.squareRoot() * 0.86)) * dt
                    d.p += d.v * dt
                    d.color += (a.color - d.color) * settle
                    d.alpha += (a.alpha - d.alpha) * settle
                    d.size += (a.size - d.size) * settle
                    let tint = a.color - d.color
                    let still = abs(tint.x) + abs(tint.y) + abs(tint.z) < 0.03 && abs(off.x) + abs(off.y) < 0.12 && abs(d.v.x) + abs(d.v.y) < 1.5 && abs(a.alpha - d.alpha) < 0.01
                    if still {
                        (d.p, d.v, d.alpha, d.color, d.size) = (a.p, .zero, a.alpha, a.color, a.size)
                    } else if a.alpha > 0.01 || d.alpha > 0.01 {
                        moving = true
                    }
                    dots[i] = d
                }
            }
        }
        return moving
    }

    /// Straight to where it ends up, for Reduce Motion.
    public func finish() {
        (turn, radius, line) = (turnTo, radiusTo, 1)
        aim()
        for i in dots.indices {
            let a = aims[i]
            (dots[i].p, dots[i].v, dots[i].alpha, dots[i].color, dots[i].size) = (a.p, .zero, a.alpha, a.color, a.size)
        }
    }

    // MARK: - Where they go

    private func aim() {
        guard let picture else { return }
        var used = 0
        func put(_ p: SIMD2<Float>, _ color: Color, alpha: Float = 1, size: Float = 0.7) {
            guard used < aims.count else { return }
            // Spread over the flock, so a small picture is made of dots from all over the last one.
            aims[used * 2_903 % aims.count] = Aim(p: p, color: [color.r, color.g, color.b], alpha: alpha, size: size)
            used += 1
        }
        let middle = SIMD2<Float>(Float(area.midX), Float(area.midY))
        switch picture {
        case let .globe(from, to): globe(from, to, middle)
            return
        case let .clock(seconds, night):
            let r = Float(min(area.width, area.height)) / 2 - 5
            let face = Color(night ? 0xDCE4FF : 0xFFE9CC)
            func hand(_ turn: Double, from a: Float, to b: Float, wide: Int, _ color: Color, step: Float = 0.9) {
                let angle = Float(turn * 2 * .pi), along = SIMD2<Float>(sin(angle), -cos(angle)), across = SIMD2<Float>(cos(angle), sin(angle))
                for row in 0..<wide {
                    let side = (Float(row) - Float(wide - 1) / 2) * 0.8
                    for d in stride(from: a, through: b, by: step) { put(middle + along * d + across * side, color, size: 0.62) }
                }
            }
            for i in 0..<330 {
                let a = Float(i) / 330 * 2 * .pi
                put(middle + [cos(a) * r, sin(a) * r], face, alpha: 0.75, size: 0.5)
            }
            for i in 0..<12 { hand(Double(i) / 12, from: r - (i % 3 == 0 ? 11 : 8), to: r - 4, wide: i % 3 == 0 ? 2 : 1, face) }
            let s = Double(seconds)
            hand(s / 43_200, from: -3, to: r * 0.52, wide: 4, face)
            hand((s / 3600).truncatingRemainder(dividingBy: 1), from: -3, to: r * 0.76, wide: 3, face)
            hand((s / 60).truncatingRemainder(dividingBy: 1), from: -8, to: r * 0.84, wide: 1, Self.accent, step: 0.7)
            for i in 0..<24 { let a = Float(i) * 2.4, d = Float(i).squareRoot() * 0.6; put(middle + [cos(a) * d, sin(a) * d], Self.accent) }
            if night {
                // Stars, the same ones each time, thinning out towards the words.
                var sky = Generator(state: 41)
                for _ in 0..<150 {
                    let x = Float(area.midX) + (sky.unit() - 0.62) * 420, y = Float(area.midY) + (sky.unit() - 0.5) * Float(area.height + 10)
                    let near = length(SIMD2<Float>(x, y) - middle) < r + 5
                    put([x, y], face, alpha: near ? 0 : 0.12 + 0.4 * sky.unit(), size: 0.35 + 0.35 * sky.unit())
                }
            }
        case let .shares(count, tip):
            let n = max(1, min(Self.maxShares, count))
            // The most room for each: one row, two, or more.
            var best = (r: Float(0), columns: 1)
            for columns in 1...n {
                let rows = (n + columns - 1) / columns
                let r = min(Float(area.width) / Float(columns), Float(area.height) / Float(rows)) / 2
                if r > best.r { best = (r, columns) }
            }
            let rows = (n + best.columns - 1) / best.columns
            let r = best.r - (n > 6 ? 2 : 4)
            let each = min(1_300 / n, Int(r * r * 0.34))
            let mint = Color(0x9FF0C4)
            for i in 0..<(each * n) {
                let share = i % n, k = i / n
                let row = share / best.columns
                let inRow = row == rows - 1 ? n - row * best.columns : best.columns
                let center = middle + [(Float(share % best.columns) - Float(inRow - 1) / 2) * best.r * 2, (Float(row) - Float(rows - 1) / 2) * best.r * 2]
                // Seeds in a sunflower. The rim is the tip: as much of the disc as the tip is of the bill.
                let d = (Float(k) + 0.5).squareRoot() / Float(each).squareRoot() * r, a = Float(k) * 2.399963
                put(center + [cos(a) * d, sin(a) * d], Double(k) >= Double(each) * (1 - tip) ? Self.accent : mint, size: n > 6 ? 0.6 : 0.8)
            }
        default: Self.lay(picture, in: area) { put($0, $1, alpha: $2, size: $3) }
        }
        // The rest wait where the others are, unseen, ready for a bigger picture.
        guard used > 0 else { return }
        for i in used..<aims.count {
            var spare = aims[(i - used) % used * 2_903 % aims.count]
            spare.alpha = 0
            aims[i * 2_903 % aims.count] = spare
        }
    }

    private func globe(_ from: SIMD2<Double>?, _ to: SIMD2<Double>?, _ middle: SIMD2<Float>) {
        let (sinLat, cosLat, sinLon, cosLon) = (sin(turn.x), cos(turn.x), sin(turn.y), cos(turn.y))
        /// Turned so the middle faces us: x right, y down, z towards us.
        func seen(_ u: SIMD3<Float>) -> SIMD3<Float> {
            let x = u.y * cosLon - u.x * sinLon, z = u.x * cosLon + u.y * sinLon
            return [x, -(u.z * cosLat - z * sinLat), z * cosLat + u.z * sinLat]
        }
        let light = SIMD3<Float>(0x8F / 255, 0xB6 / 255, 1), size = min(0.95, 0.62 * radius / 56)
        let land = Self.land
        for i in land.indices {
            let s = seen(land[i])
            aims[i] = Aim(p: middle + [s.x, s.y] * radius, color: light * (0.72 + 0.28 * s.z), alpha: s.z > 0 ? min(1, 0.25 + s.z * 2.2) : 0, size: size)
        }
        let start = land.count, accent = SIMD3<Float>(Self.accent.r, Self.accent.g, Self.accent.b)
        for i in start..<aims.count { aims[i] = Aim(p: middle, color: accent, alpha: 0, size: 0.6) }
        /// A city: a filled dot in a ring of dots.
        func mark(_ place: SIMD2<Double>, at first: Int) {
            let s = seen(Self.unit(lat: place.x, lon: place.y)), p = middle + [s.x, s.y] * radius
            for i in 0..<60 {
                let ring = i >= 38
                let a = ring ? Float(i - 38) / 22 * 2 * .pi : Float(i) * 2.4, d = ring ? 6.2 : Float(i).squareRoot() * 0.42
                aims[first + i] = Aim(p: p + [cos(a) * d, sin(a) * d], color: accent, alpha: s.z > -0.02 ? 1 : 0, size: ring ? 0.55 : 0.7)
            }
        }
        if let from { mark(from, at: start) }
        if let to { mark(to, at: start + 60) }
        guard let from, let to else { return }
        // The way between them, lifted off the ground, drawn out from the first.
        let a = Self.unit(lat: from.x, lon: from.y), b = Self.unit(lat: to.x, lon: to.y)
        let angle = acos(max(-1, min(1, dot(a, b)))), n = aims.count - start - 120
        guard angle > 0.0005, sin(angle) > 0.0005 else { return }
        for i in 0..<n {
            let t = Float(i) / Float(n - 1) * line
            let on = (a * sin((1 - t) * angle) + b * sin(t * angle)) / sin(angle)
            let s = seen(on) * (1 + 0.16 * angle / .pi * 4 * t * (1 - t))
            aims[start + 120 + i] = Aim(p: middle + [s.x, s.y] * radius, color: accent, alpha: s.z > -0.05 ? 1 : 0, size: 0.72)
        }
    }

    // MARK: - Drawing

    /// Draws over what's in `pixels` (premultiplied BGRA, top row first), cleared first.
    public func draw(into pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int, rowBytes: Int, scale: Float) {
        memset(pixels, 0, rowBytes * height)
        dots.withUnsafeBufferPointer { dots in
            for dot in dots where dot.alpha > 0.01 {
                let x = dot.p.x * scale, y = dot.p.y * scale, r = dot.size * scale
                guard x > -4, y > -4, x < Float(width) + 4, y < Float(height) + 4 else { continue }
                let reach = r + 0.5
                let x0 = max(0, Int((x - reach).rounded(.down))), x1 = min(width - 1, Int((x + reach).rounded(.down)))
                let y0 = max(0, Int((y - reach).rounded(.down))), y1 = min(height - 1, Int((y + reach).rounded(.down)))
                guard x0 <= x1, y0 <= y1 else { continue }
                for py in y0...y1 {
                    let row = pixels + py * rowBytes, dy = Float(py) + 0.5 - y
                    for px in x0...x1 {
                        let dx = Float(px) + 0.5 - x
                        let cover = min(1, reach - (dx * dx + dy * dy).squareRoot()) * dot.alpha
                        guard cover > 0.004 else { continue }
                        let q = row + px * 4, keep = 1 - cover
                        q[0] = UInt8(min(255, Float(q[0]) * keep + dot.color.z * cover * 255))
                        q[1] = UInt8(min(255, Float(q[1]) * keep + dot.color.y * cover * 255))
                        q[2] = UInt8(min(255, Float(q[2]) * keep + dot.color.x * cover * 255))
                        q[3] = UInt8(min(255, Float(q[3]) * keep + cover * 255))
                    }
                }
            }
        }
    }

    /// How much a place faces us once the globe has turned: 1 in the middle, 0 at the edge, less
    /// behind it.
    func facing(_ place: SIMD2<Double>) -> Float {
        let u = Self.unit(lat: place.x, lon: place.y)
        return (u.x * cos(turnTo.y) + u.y * sin(turnTo.y)) * cos(turnTo.x) + u.z * sin(turnTo.x)
    }

    /// The space the dots to be seen take up.
    var extent: CGRect {
        dots.reduce(CGRect.null) { box, dot in
            dot.alpha < 0.05 ? box : box.union(CGRect(x: CGFloat(dot.p.x), y: CGFloat(dot.p.y), width: 0.01, height: 0.01))
        }
    }

    // MARK: - Sums

    static func unit(lat: Double, lon: Double) -> SIMD3<Float> {
        let a = lat * .pi / 180, o = lon * .pi / 180
        return [Float(cos(a) * cos(o)), Float(cos(a) * sin(o)), Float(sin(a))]
    }

    /// The latitude and longitude to face, short of the poles so north stays up.
    private static func angles(_ u: SIMD3<Float>) -> SIMD2<Float> { [max(-1.1, min(1.1, asin(u.z))), atan2(u.y, u.x)] }

    /// Small and the same every time.
    private struct Generator {
        var state: UInt64
        mutating func unit() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 24)
        }
    }
}

private func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
private func length(_ a: SIMD3<Float>) -> Float { (a * a).sum().squareRoot() }
private func length(_ a: SIMD2<Float>) -> Float { (a * a).sum().squareRoot() }
