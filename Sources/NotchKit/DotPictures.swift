import CoreGraphics
import Foundation

/// Where the dots go for each picture that stays put. (The globe turns as a whole: see `DotField`.)
extension DotField {
    typealias Put = (_ p: SIMD2<Float>, _ color: Color, _ alpha: Float, _ size: Float) -> Void

    private static let cream = Color(0xFFE9CC), moonlight = Color(0xDCE4FF), blush = Color(0xF7C9F0), mist = Color(0xC9D6EA)

    /// Seeds in a sunflower, from the middle out.
    private static func seed(_ k: Int, of n: Int, radius: Float) -> SIMD2<Float> {
        let d = ((Float(k) + 0.5) / Float(max(1, n))).squareRoot() * radius, a = Float(k) * 2.399963
        return [cos(a) * d, sin(a) * d]
    }

    private static func disc(_ center: SIMD2<Float>, _ radius: Float, dots: Int, size: Float = 0.7, alpha: Float = 1, _ put: Put, _ color: (SIMD2<Float>) -> Color) {
        for k in 0..<max(1, dots) {
            let s = seed(k, of: max(1, dots), radius: radius)
            put(center + s, color(s), alpha, size)
        }
    }

    private static func ring(_ center: SIMD2<Float>, _ radius: Float, dots: Int, _ color: Color, alpha: Float = 1, size: Float = 0.5, _ put: Put) {
        for i in 0..<dots {
            let a = Float(i) / Float(dots) * 2 * .pi
            put(center + [cos(a) * radius, sin(a) * radius], color, alpha, size)
        }
    }

    private static func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, wide: Int = 1, gap: Float = 0.9, _ color: Color, alpha: Float = 1, size: Float = 0.6, _ put: Put) {
        let along = b - a, far = (along * along).sum().squareRoot()
        guard far > 0.01 else { return }
        let across = SIMD2<Float>(-along.y, along.x) / far, n = max(1, Int(far / gap))
        for row in 0..<wide {
            let side = (Float(row) - Float(wide - 1) / 2) * 0.85
            for i in 0...n { put(a + along * (Float(i) / Float(n)) + across * side, color, alpha, size) }
        }
    }

    /// The columns that give `n` squares the most room.
    private static func grid(_ n: Int, _ w: Float, _ h: Float) -> (columns: Int, side: Float) {
        var best = (columns: 1, side: Float(0))
        for columns in 1...max(1, n) {
            let rows = (n + columns - 1) / columns
            let side = min(w / Float(columns), h / Float(rows))
            if side > best.side { best = (columns, side) }
        }
        return best
    }

    /// `n` small discs in rows, each in its own colour.
    private static func cells(_ n: Int, columns: Int? = nil, in area: CGRect, budget: Int = 3600, fill: Float = 0.8, _ put: Put, _ look: (Int) -> (Color, Float)) {
        let w = Float(area.width), h = Float(area.height), fit = grid(n, w, h)
        let columns = columns ?? fit.columns, rows = (n + columns - 1) / columns
        // A few are big, and a year's worth are a dot each.
        let side = min(n <= 12 ? 44 : 16, min(w / Float(columns), h / Float(rows)))
        let r = side / 2 * fill, each = side < 9.5 ? 1 : max(1, min(260, min(budget / max(1, n), Int(r * r * 0.9) + 1)))
        let left = Float(area.midX) - side * Float(columns - 1) / 2, top = Float(area.midY) - side * Float(rows - 1) / 2
        for i in 0..<n {
            let (color, alpha) = look(i), center = SIMD2<Float>(left + Float(i % columns) * side, top + Float(i / columns) * side)
            let size: Float = each == 1 ? min(2, max(0.5, r * 0.62)) : 0.68
            for k in 0..<each { put(center + (each == 1 ? .zero : seed(k, of: each, radius: r)), color, alpha, size) }
        }
    }

    private static let tones = [Color(0x7FE3D4), accent, cream, Color(0x8FA8FF), blush]

    /// Things to count: `n` dots in rows, one dot for each however few there are.
    private static func units(_ n: Int, columns: Int? = nil, in area: CGRect, _ put: Put, _ look: (Int) -> (Color, Float)) {
        guard n > 0 else { return }
        let w = Float(area.width), h = Float(area.height), columns = columns ?? grid(n, w, h).columns, rows = (n + columns - 1) / columns
        let side = min(15, min(w / Float(columns), h / Float(rows)))
        let corner = SIMD2<Float>(Float(area.midX) - side * Float(columns - 1) / 2, Float(area.midY) - side * Float(rows - 1) / 2)
        for i in 0..<n {
            let (color, alpha) = look(i)
            put(corner + SIMD2<Float>(Float(i % columns), Float(i / columns)) * side, color, alpha, max(0.5, side * (side < 4 ? 0.33 : 0.37)))
        }
    }

    static func lay(_ picture: Picture, in area: CGRect, _ put: @escaping Put) {
        let middle = SIMD2<Float>(Float(area.midX), Float(area.midY)), w = Float(area.width), h = Float(area.height)
        let r = min(w, h) / 2 - 4, left = Float(area.minX), top = Float(area.minY)
        switch picture {
        case .globe, .clock, .shares: break

        case let .pie(share, first, rest):
            let (a, b) = (Color(first), Color(rest))
            disc(middle, r, dots: 1100, size: 0.8, put) { s in
                // From the top, round to the right.
                let turn = atan2(s.x, -s.y) / (2 * .pi), at = turn < 0 ? turn + 1 : turn
                return Double(at) < share ? a : b
            }

        case let .array(rows, columns):
            units(rows * columns, columns: columns, in: area, put) { i in ((i / columns + i % columns) % 2 == 0 ? Color(0x7FE3D4) : Color(0x4FB8AB), 1) }

        case let .count(parts, taken, below):
            let all = parts.reduce(0, +), ends = parts.indices.map { parts[...$0].reduce(0, +) }
            units(all, in: area, put) { i in
                (below ? accent : tones[(ends.firstIndex { i < $0 } ?? 0) % tones.count], i >= all - taken ? 0.22 : 1)
            }

        case let .places(parts, taken, below):
            // A row (or more) for each size, biggest first, each part in its colour.
            let rows = [100, 10, 1].map { worth in parts.enumerated().flatMap { i, n in Array(repeating: i, count: worth == 100 ? n / 100 : n / worth % 10) } }
            // As big as fits.
            var scale: Float = 1
            func lines(_ k: Int) -> (each: Int, lines: Int, step: Float) {
                let step = [24, 15.5, 10][k] * scale, each = max(1, Int(w / step))
                return (each, (rows[k].count + each - 1) / each, step)
            }
            func high() -> Float { (0..<3).reduce(0) { $0 + Float(lines($1).lines) * lines($1).step } }
            while high() > h, scale > 0.1 { scale *= 0.94 }
            let wide = (0..<3).map { Float(min(rows[$0].count, lines($0).each)) * lines($0).step }.max() ?? 0
            var y = middle.y - high() / 2
            for k in 0..<3 {
                let (each, count, step) = lines(k)
                for (i, part) in rows[k].enumerated() {
                    let p = SIMD2<Float>(middle.x - wide / 2 + (Float(i % each) + 0.5) * step, y + (Float(i / each) + 0.5) * step)
                    let gone = taken && part == parts.count - 1
                    put(p, below ? accent : gone ? tones[0] : tones[part % tones.count], gone ? 0.22 : 1, step * 0.42)
                }
                y += Float(count) * step
            }

        case let .piles(n, each, left):
            // A square patch for each, as far as they go, and the rest beside them in the accent.
            let boxes = n + (left > 0 ? 1 : 0), fit = grid(boxes, w, h), inner = fit.side * 0.84
            let across = max(1, Int(Float(max(each, left)).squareRoot().rounded(.up))), step = min(11, inner / Float(across))
            let lines = (boxes + fit.columns - 1) / fit.columns
            for box in 0..<boxes {
                let many = box < n ? each : left
                let inRow = box / fit.columns == lines - 1 ? boxes - (lines - 1) * fit.columns : fit.columns
                let center = middle + [(Float(box % fit.columns) - Float(inRow - 1) / 2) * fit.side, (Float(box / fit.columns) - Float(lines - 1) / 2) * fit.side]
                for i in 0..<many {
                    let p = SIMD2<Float>(Float(i % across) - Float(across - 1) / 2, Float(i / across) - Float(across - 1) / 2) * step
                    put(center + p, box < n ? tones[0] : accent, 1, max(0.5, step * 0.38))
                }
            }

        case .line(let value):
            // From nought to the next round number past it.
            let size = abs(value), power = size > 0 ? pow(10, log10(size).rounded(.down)) : 1
            let end = [1, 2, 5, 10].map { $0 * power }.first { $0 >= size } ?? size
            let inset: Float = 9, from = value < 0 ? left + w - inset : left + inset, way: Float = value < 0 ? -1 : 1, long = w - inset * 2
            let y = middle.y + 8, at = from + way * long * Float(end > 0 ? size / end : 0)
            line([from, y], [from + way * long, y], gap: 1.6, mist, alpha: 0.6, size: 0.5, put)
            for i in 0...10 { line([from + way * long * Float(i) / 10, y + 5], [from + way * long * Float(i) / 10, y + (i % 5 == 0 ? 15 : 10)], mist, alpha: 0.7, size: 0.5, put) }
            line([from, y], [at, y], wide: 5, gap: 0.9, Color(0x7FE3D4), size: 0.7, put)
            disc([at, y], 8, dots: 220, size: 0.75, put) { _ in accent }

        case let .days(total, done):
            units(total, in: area, put) { i in i < done ? (blush, 0.28) : i == done ? (accent, 1) : (blush, 1) }

        case let .picked(index, of, _):
            // Too many to show each: it stands where it would among four hundred.
            let n = min(of, 400), at = of > n ? Int(Double(index) / Double(of) * Double(n)) : index
            cells(n, in: area, put) { i in i == at ? (accent, 1) : (blush, n > 30 ? 0.35 : 0.5) }

        case let .rulers(a, b):
            // The same length, cut into one kind of unit above and the other below.
            for (row, units) in [a, b].enumerated() {
                let y = Float(area.midY) + (row == 0 ? -13 : 13), color = row == 0 ? Color(0x7FE3D4) : accent
                var step = 1.0
                while units / step > 60 { step *= 10 }
                while units / step < 1, step > 1e-6 { step /= 10 }
                line([left, y], [left + w, y], wide: 2, gap: 1, color, put)
                var i = 0
                while Double(i) * step <= units * 1.0001 {
                    let x = left + w * Float(Double(i) * step / max(units, 1e-12)), long: Float = i % 10 == 0 ? 15 : i % 5 == 0 ? 11 : 7
                    line([x, y], [x, y + (row == 0 ? -long : long)], wide: i % 10 == 0 ? 2 : 1, color, put)
                    i += 1
                }
            }

        case let .thermometer(level):
            let bulb = middle + [0, h / 2 - 15], high = Float(min(1, max(0, level))), tube = h - 34
            ring(bulb, 12.5, dots: 90, mist, size: 0.5, put)
            disc(bulb, 9.5, dots: 260, size: 0.75, put) { _ in accent }
            line(bulb + [-5.5, -11], bulb + [-5.5, -11 - tube], mist, size: 0.5, put)
            line(bulb + [5.5, -11], bulb + [5.5, -11 - tube], mist, size: 0.5, put)
            line(bulb + [0, -9], bulb + [0, -11 - tube * high], wide: 7, accent, size: 0.7, put)
            for i in 0...10 { line(bulb + [10, -11 - tube * Float(i) / 10], bulb + [i % 5 == 0 ? 19 : 15, -11 - tube * Float(i) / 10], mist, alpha: 0.6, size: 0.5, put) }

        case let .band(busy, from, to, now):
            let high: Float = 34, y = Float(area.midY) - 4, free = Color(0xC7BCFF), columns = Int(w / 2.6), rows = Int(high / 2.6)
            for c in 0..<columns {
                let t = (Double(c) + 0.5) / Double(columns), hour = from + t * (to - from), x = left + w * Float(t)
                let taken = busy.contains { $0.x <= hour && $0.y > hour }, gone = now.map { hour < $0 } ?? false
                for row in 0..<rows {
                    let p = SIMD2<Float>(x, y + (Float(row) - Float(rows - 1) / 2) * 2.6)
                    put(p, taken ? accent : free, gone ? 0.25 : taken ? 1 : 0.5, taken ? 0.95 : 0.6)
                }
            }
            for hour in stride(from: from.rounded(.up), through: to, by: 1) {
                let x = left + w * Float((hour - from) / (to - from)), long = hour.truncatingRemainder(dividingBy: 6) == 0
                line([x, y + high / 2 + 4], [x, y + high / 2 + (long ? 12 : 7)], free, alpha: long ? 0.9 : 0.5, size: 0.5, put)
            }
            if let now {
                let x = left + w * Float((now - from) / (to - from))
                line([x, y - high / 2 - 7], [x, y + high / 2 + 3], wide: 2, .init(0xFFFFFF), put)
            }

        case .clocks(let faces):
            let n = Float(max(1, faces.count)), each = min(w / n, h), radius = each / 2 - 4
            for (i, seconds) in faces.enumerated() {
                let center = middle + [(Float(i) - (n - 1) / 2) * each, 0], hour = seconds / 3600, day = hour >= 7 && hour < 19
                let color = day ? cream : Color(0x7F8FD8)
                ring(center, radius, dots: Int(radius * 6), color, size: 0.55, put)
                for mark in 0..<12 {
                    let a = Float(mark) / 12 * 2 * .pi, out = SIMD2<Float>(sin(a), -cos(a))
                    line(center + out * (radius - (mark % 3 == 0 ? 6 : 4)), center + out * (radius - 2), color, size: 0.5, put)
                }
                for (turn, long, wide) in [(Float(seconds) / 43_200, Float(0.5), 3), (Float(seconds % 3600) / 3600, Float(0.78), 2)] {
                    let a = turn * 2 * .pi
                    line(center, center + SIMD2<Float>(sin(a), -cos(a)) * radius * long, wide: wide, color, size: 0.6, put)
                }
                disc(center, 2, dots: 14, put) { _ in accent }
            }

        case let .drain(total, left):
            // A dot for each second, up to what there's room for; they go from the outside in.
            let n = max(40, min(1400, total)), kept = total <= 0 ? 0 : Int((Double(left) / Double(total) * Double(n)).rounded(.up))
            for k in 0..<n {
                let p = middle + seed(k, of: n, radius: r), size: Float = n < 200 ? 1.5 : 0.85
                put(p, k >= kept - max(1, n / 60) && k < kept ? accent : blush, k < kept ? 1 : 0.1, size)
            }

        case let .cell(level, charging):
            let bw = min(150, w - 20), bh: Float = 62, x0 = middle.x - bw / 2 - 3, y0 = middle.y - bh / 2
            box(x0, y0, bw, bh, corner: 12, mist, put)
            line([x0 + bw + 5, middle.y - 9], [x0 + bw + 5, middle.y + 9], wide: 4, mist, put)
            let color = level <= 0.2 && !charging ? accent : Color(0x8CF0B0), columns = Int((bw - 12) / 2.9), rows = Int((bh - 12) / 2.9)
            for c in 0..<columns {
                let full = (Double(c) + 0.5) / Double(columns) <= level
                for row in 0..<rows { put([x0 + 7.4 + Float(c) * 2.9, y0 + 7.4 + Float(row) * 2.9], color, full ? 1 : 0.1, full ? 1 : 0.6) }
            }
            if charging {
                for (a, b) in bolt { line([middle.x - 3, middle.y] + a * 1.2, [middle.x - 3, middle.y] + b * 1.2, wide: 4, .init(0xFFFFFF), put) }
            }

        case let .arc(through):
            let base = middle.y + h / 2 - 18, wide = w / 2 - 14, high = h - 36
            func at(_ t: Float) -> SIMD2<Float> { [middle.x - wide * cos(t * .pi), base - sin(t * .pi) * high] }
            for i in 0...150 {
                let t = Float(i) / 150, passed = through.map { Double(t) <= $0 } ?? false
                put(at(t), cream, passed ? 0.95 : 0.35, 0.6)
            }
            line([left, base], [left + w, base], gap: 1.6, cream, alpha: 0.6, size: 0.5, put)
            if let through {
                let sun = at(Float(through))
                disc(sun, 11, dots: 330, size: 0.8, put) { _ in accent }
                for i in 0..<12 {
                    let a = Float(i) / 12 * 2 * .pi, out = SIMD2<Float>(cos(a), sin(a))
                    line(sun + out * 14, sun + out * 18, accent, put)
                }
            } else {
                // Gone under.
                for k in 0..<330 {
                    let s = seed(k, of: 330, radius: 11)
                    if s.y > 0 { put([middle.x + wide + s.x, base + 2 + s.y], accent, 0.55, 0.7) }
                }
            }

        case .moon(let phase):
            let lit = cos(Float(phase) * 2 * .pi), waxing = phase < 0.5
            for k in 0..<1500 {
                let s = seed(k, of: 1500, radius: r), edge = (max(0, r * r - s.y * s.y)).squareRoot() * lit
                let bright = waxing ? s.x > edge : s.x < -edge
                // A few seas, so it's the moon and not a plate.
                let seas: [(SIMD2<Float>, Float)] = [([-0.3, -0.42], 0.27), ([-0.52, -0.08], 0.26), ([0.2, -0.36], 0.17), ([0.42, -0.12], 0.19), ([-0.28, 0.3], 0.17), ([0.66, -0.3], 0.1)]
                let sea = seas.contains { ((s / r - $0.0) * (s / r - $0.0)).sum() < $0.1 * $0.1 }
                put(middle + s, sea ? Color(0xAEB8DC) : moonlight, bright ? (sea ? 0.75 : 1) : 0.1, 0.8)
            }

        case let .sky(kind, night): sky(kind, night, middle, put)

        case let .coin(heads, _):
            ring(middle, r, dots: 240, cream, size: 0.7, put)
            ring(middle, r - 3, dots: 220, cream, alpha: 0.6, size: 0.5, put)
            let marks: [(SIMD2<Float>, SIMD2<Float>)] = heads ? [([-9, -15], [-9, 15]), ([9, -15], [9, 15]), ([-9, 0], [9, 0])] : [([-12, -15], [12, -15]), ([0, -15], [0, 15])]
            for (a, b) in marks { line(middle + a, middle + b, wide: 6, heads ? accent : Color(0xFFD27A), size: 0.75, put) }

        case let .dice(values, _):
            let fit = grid(values.count, w, h), side = min(66, fit.side), rows = (values.count + fit.columns - 1) / fit.columns, die = side - 8
            for (i, value) in values.enumerated() {
                let row = i / fit.columns, inRow = row == rows - 1 ? values.count - row * fit.columns : fit.columns
                let center = middle + [(Float(i % fit.columns) - Float(inRow - 1) / 2) * side, (Float(row) - Float(rows - 1) / 2) * side]
                box(center.x - die / 2, center.y - die / 2, die, die, corner: die * 0.22, blush, put)
                for spot in pips[max(1, min(6, value)) - 1] {
                    disc(center + spot * die * 0.27, max(1.6, die * 0.09), dots: max(8, Int(die)), put) { _ in accent }
                }
            }

        case .moons(let n):
            let each = min(w / Float(max(1, n)), 42), radius = each / 2 - 3
            for i in 0..<n {
                let center = middle + [(Float(i) - Float(n - 1) / 2) * each, 0]
                for k in 0..<420 {
                    let s = seed(k, of: 420, radius: radius), cut = s - SIMD2<Float>(radius * 0.45, -radius * 0.25)
                    if (cut * cut).sum() > radius * radius * 0.72 { put(center + s, moonlight, 1, 0.75) }
                }
            }

        case .swatch(let hex):
            let c = Color(hex)
            disc(middle, r, dots: 1300, size: 1.25, put) { s in
                // Lighter to the top left and darker to the bottom right, with the colour itself through the middle.
                let shade = (s.x + s.y) / (r * 2), to: Float = shade < 0 ? 1 : 0, much = max(0, abs(shade) - 0.12) * 0.75
                var mixed = c
                (mixed.r, mixed.g, mixed.b) = (c.r + (to - c.r) * much, c.g + (to - c.g) * much, c.b + (to - c.b) * much)
                return mixed
            }

        case let .plot(points, zero):
            let y0 = top + h - 6 - (h - 12) * Float(zero)
            line([left, y0], [left + w, y0], gap: 2.2, mist, alpha: 0.45, size: 0.5, put)
            line([middle.x, top + 2], [middle.x, top + h - 2], gap: 2.2, mist, alpha: 0.45, size: 0.5, put)
            var last: SIMD2<Float>?
            for (i, v) in points.enumerated() {
                guard let v else { last = nil; continue }
                let p = SIMD2<Float>(left + w * Float(i) / Float(max(1, points.count - 1)), top + h - 6 - (h - 12) * Float(v))
                if let last, abs(last.y - p.y) < h * 0.6 { line(last, p, wide: 2, gap: 0.8, accent, size: 0.8, put) } else { put(p, accent, 1, 0.8) }
                last = p
            }

        case .bits(let bits):
            let columns = bits.count > 32 ? 16 : 8
            let rows = (bits.count + columns - 1) / columns, side = min(26, min(w / Float(columns), h / Float(rows)))
            for (i, on) in bits.enumerated() {
                let center = middle + [(Float(i % columns) - Float(columns - 1) / 2) * side, (Float(i / columns) - Float(rows - 1) / 2) * side]
                ring(center, side * 0.38, dots: Int(side * 2), mist, alpha: on ? 1 : 0.45, size: 0.5, put)
                if on { disc(center, side * 0.3, dots: Int(side * side * 0.16), put) { _ in accent } }
            }

        case let .digits(digits, base):
            // Side by side, each on its own piece of the baseline: a nought is only that.
            let n = Float(digits.count), wide = min(34, w / n), across = base > 16 ? 3 : base > 8 ? 2 : 1, high = (base - 2) / across + 1
            let step = min(15, min((wide - 2) / Float(across), (h - 8) / Float(high)))
            let floor = middle.y + step * Float(high) / 2
            for (i, digit) in digits.enumerated() {
                let x = middle.x + (Float(i) - (n - 1) / 2) * wide, side = step * Float(across) / 2
                line([x - side * 0.8, floor + 3], [x + side * 0.8, floor + 3], mist, alpha: 0.6, size: 0.5, put)
                for k in 0..<digit {
                    let p = SIMD2<Float>(x + (Float(k % across) - Float(across - 1) / 2) * step, floor - (Float(k / across) + 0.5) * step)
                    put(p, tones[i % 2 == 0 ? 0 : 3], 1, max(0.5, step * 0.38))
                }
            }

        case .morse(let signal):
            // Dots, dashes three long, a gap after each letter and a wider one after a word.
            let widths: [Character: Float] = [".": 2, "-": 4, " ": 2, "/": 2]
            func wrapped(_ unit: Float) -> [[Character]] {
                var rows: [[Character]] = [[]], used: Float = 0
                for letter in signal.split(separator: " ") {
                    let long = letter.reduce(Float(0)) { $0 + (widths[$1] ?? 0) }
                    if used > 0, (used + long) * unit > w { rows.append([]); used = 0 }
                    if used == 0, letter == "/" { continue }
                    rows[rows.count - 1] += letter + " "
                    used += long + 2
                }
                return rows
            }
            // As big as fits.
            var unit: Float = 9, rows = wrapped(unit)
            while unit > 1.2, Float(rows.count) * unit * 2.4 > h { unit -= 0.2; rows = wrapped(unit) }
            for (row, signs) in rows.enumerated() {
                let long = signs.reduce(Float(0)) { $0 + (widths[$1] ?? 0) } - 3
                var x = middle.x - long * unit / 2
                let y = middle.y + (Float(row) - Float(rows.count - 1) / 2) * unit * 2.4
                for c in signs {
                    if c == "." { disc([x + unit / 2, y], unit * 0.48, dots: max(6, Int(unit * unit * 0.5)), put) { _ in accent } }
                    if c == "-" { line([x + unit * 0.4, y], [x + unit * 2.6, y], wide: max(2, Int(unit * 0.95)), mist, put) }
                    x += (widths[c] ?? 0) * unit
                }
            }
        }
    }

    private static let pips: [[SIMD2<Float>]] = [
        [[0, 0]], [[-1, -1], [1, 1]], [[-1, -1], [0, 0], [1, 1]], [[-1, -1], [1, -1], [-1, 1], [1, 1]],
        [[-1, -1], [1, -1], [0, 0], [-1, 1], [1, 1]], [[-1, -1], [1, -1], [-1, 0], [1, 0], [-1, 1], [1, 1]],
    ]
    private static let bolt: [(SIMD2<Float>, SIMD2<Float>)] = [([4, -15], [-6, 2]), ([-6, 2], [6, -1]), ([6, -1], [-4, 15])]

    private static func box(_ x: Float, _ y: Float, _ w: Float, _ h: Float, corner: Float, _ color: Color, _ put: Put) {
        line([x + corner, y], [x + w - corner, y], color, size: 0.55, put)
        line([x + corner, y + h], [x + w - corner, y + h], color, size: 0.55, put)
        line([x, y + corner], [x, y + h - corner], color, size: 0.55, put)
        line([x + w, y + corner], [x + w, y + h - corner], color, size: 0.55, put)
        let turns: [(SIMD2<Float>, Float)] = [([x + corner, y + corner], .pi), ([x + w - corner, y + corner], 1.5 * .pi), ([x + w - corner, y + h - corner], 0), ([x + corner, y + h - corner], 0.5 * .pi)]
        for (center, from) in turns {
            let n = max(4, Int(corner * 1.7))
            for i in 0...n {
                let a = from + Float(i) / Float(n) * .pi / 2
                put(center + [cos(a) * corner, sin(a) * corner], color, 1, 0.55)
            }
        }
    }

    private static func sky(_ kind: LiveFacts.Weather.Kind, _ night: Bool, _ middle: SIMD2<Float>, _ put: @escaping Put) {
        func sun(_ center: SIMD2<Float>, _ radius: Float, _ put: Put) {
            if night {
                for k in 0..<700 {
                    let s = seed(k, of: 700, radius: radius * 1.25), cut = s - SIMD2<Float>(radius * 0.55, -radius * 0.3)
                    if (cut * cut).sum() > radius * radius * 1.1 { put(center + s, moonlight, 1, 0.8) }
                }
                return
            }
            disc(center, radius, dots: Int(radius * radius * 1.1), size: 0.85, put) { _ in Color(0xFFC94D) }
            for i in 0..<12 {
                let a = Float(i) / 12 * 2 * .pi, out = SIMD2<Float>(cos(a), sin(a))
                line(center + out * (radius + 5), center + out * (radius + 12), wide: 2, Color(0xFFC94D), put)
            }
        }
        let puffs: [(SIMD2<Float>, Float)] = [([-20, 2], 13), ([0, -7], 19), ([21, 1], 14)]
        func covered(_ p: SIMD2<Float>) -> Bool {
            p.y < 15 && (puffs.contains { ((p - $0.0) * (p - $0.0)).sum() < $0.1 * $0.1 } || (abs(p.x) < 21 && p.y > 0))
        }
        /// What's behind a cloud, without what the cloud hides.
        func behind(_ center: SIMD2<Float>, _ s: Float) -> Put {
            { p, color, alpha, size in if !covered((p - center) / (s * 1.06)) { put(p, color, alpha, size) } }
        }
        /// Three puffs on a flat base.
        func cloud(_ center: SIMD2<Float>, _ s: Float, _ color: Color, _ put: Put) {
            for row in 0..<Int(40 * s / 2.2) {
                for column in 0..<Int(76 * s / 2.2) {
                    let p = SIMD2<Float>(Float(column) * 2.2 - 38 * s + (row % 2 == 0 ? 0 : 1.1), Float(row) * 2.2 - 26 * s) / s
                    if covered(p) { put(center + p * s, color, 1, 0.95) }
                }
            }
        }
        let white = Color(0xEEF3FF), grey = Color(0xA9B6CE)
        switch kind {
        case .clear: sun(middle, night ? 30 : 24, put)
        case .partly:
            sun(middle + [20, -14], night ? 20 : 17, behind(middle + [-10, 14], 1))
            cloud(middle + [-10, 14], 1, white, put)
        case .cloud:
            cloud(middle + [22, -12], 0.8, grey, behind(middle + [-8, 10], 1.15))
            cloud(middle + [-8, 10], 1.15, white, put)
        case .rain:
            cloud(middle + [0, -14], 1.1, grey, put)
            for i in 0..<7 {
                let x = Float(i) * 10 - 30, y: Float = i % 2 == 0 ? 10 : 16
                line(middle + [x, y], middle + [x - 5, y + 15], wide: 2, Color(0x6FB4FF), put)
            }
        case .snow:
            cloud(middle + [0, -14], 1.1, white, put)
            for i in 0..<9 { disc(middle + [Float(i) * 9 - 36, [14, 26, 36][i % 3]], 2.4, dots: 16, put) { _ in white } }
        case .storm:
            cloud(middle + [0, -14], 1.1, grey, put)
            for (a, b) in bolt { line(middle + [0, 20] + a * 1.1, middle + [0, 20] + b * 1.1, wide: 4, Color(0xFFC94D), size: 0.75, put) }
        case .fog:
            for i in 0..<6 {
                let y = Float(i) * 11 - 27, shift: Float = i % 2 == 0 ? -7 : 7
                line(middle + [shift - 44, y], middle + [shift + 44, y], wide: 3, gap: 1.6, white, alpha: 0.85 - Float(i) * 0.08, put)
            }
        }
    }
}
