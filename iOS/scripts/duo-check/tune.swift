import AppKit
import SwiftUI

struct Pixels {
    let w: Int, h: Int
    var data: [UInt8]
    init(_ cg: CGImage, w: Int = 220, h: Int = 250) {
        self.w = w; self.h = h
        data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    func at(_ x: Int, _ y: Int) -> (Double, Double, Double) { let i = (y * w + x) * 4; return (Double(data[i]), Double(data[i + 1]), Double(data[i + 2])) }
}

@main struct Tune {
    static var reference: [Bool: Pixels] = [:]

    @MainActor static func render(_ g: DuoGeometry, dark: Bool) -> Pixels {
        let bg = dark ? Color.black : Color(red: 242 / 255, green: 241 / 255, blue: 246 / 255)
        let view = ZStack(alignment: .topLeading) {
            bg
            DuoIndicator(level: 1, charging: true, fill: DuoColors.green, geometry: g) { k in
                Image(systemName: "wifi").font(.system(size: 48 * k, weight: .bold)).symbolRenderingMode(.monochrome)
                    .foregroundStyle(dark ? Color.white : Color.black)
            }
            .frame(width: 123, height: 123)
            .offset(x: 51, y: 98.97) // the ring's centre where Droppy's is: 112.5, 160.47
        }
        .frame(width: 220, height: 250)
        .environment(\.colorScheme, dark ? .dark : .light)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let r = ImageRenderer(content: view); r.scale = 1
        return Pixels(r.cgImage!)
    }

    static func part(_ x: Int, _ y: Int) -> String? {
        guard y > 80 else { return nil }
        if y < 125 && abs(x - 112) < 14 { return "bolt" }
        if y > 195 { return "dots" }
        if abs(x - 112) < 32 && y > 135 && y < 185 { return "glyph" }
        return "arc"
    }

    @MainActor static func errors(_ g: DuoGeometry, dark: Bool = true) -> [String: Double] {
        let mine = render(g, dark: dark), theirs = reference[dark]!
        var sums: [String: (Double, Int)] = [:]
        for y in 0..<250 { for x in 0..<220 {
            guard let p = part(x, y) else { continue }
            let a = mine.at(x, y), b = theirs.at(x, y)
            sums[p, default: (0, 0)].0 += (abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)) / 3
            sums[p, default: (0, 0)].1 += 1
        } }
        return sums.mapValues { $0.0 / Double($0.1) }
    }

    @MainActor static func main() {
        let dir = CommandLine.arguments[1]
        _ = NSApplication.shared
        for dark in [true, false] {
            let src = NSImage(contentsOfFile: "\(dir)/crop-\(dark ? "dark" : "light").png")!
            var r = CGRect(origin: .zero, size: src.size)
            reference[dark] = Pixels(src.cgImage(forProposedRect: &r, context: nil, hints: nil)!)
        }
        var g = DuoGeometry.measured
        // Each measure, the part it's judged by, and its first step.
        typealias Knob = (name: String, part: String, step: Double, get: (DuoGeometry) -> Double, set: (inout DuoGeometry, Double) -> Void)
        let knobs: [Knob] = [
            ("midRadius", "arc", 0.5, { Double($0.midRadius) }, { $0.midRadius = CGFloat($1) }),
            ("stroke", "arc", 0.5, { Double($0.stroke) }, { $0.stroke = CGFloat($1) }),
            ("knockRadius", "arc", 1, { Double($0.knockRadius) }, { $0.knockRadius = CGFloat($1) }),
            ("knockDY", "arc", 1, { Double($0.knockDY) }, { $0.knockDY = CGFloat($1) }),
            ("end", "arc", 1, { $0.end }, { $0.end = $1 }),
            ("boltSize", "bolt", 2, { Double($0.boltSize) }, { $0.boltSize = CGFloat($1) }),
            ("boltAbove", "bolt", 1, { Double($0.boltAbove) }, { $0.boltAbove = CGFloat($1) }),
            ("boltDX", "bolt", 0.5, { Double($0.boltDX) }, { $0.boltDX = CGFloat($1) }),
            ("dotDiameter", "dots", 0.5, { Double($0.dotDiameter) }, { $0.dotDiameter = CGFloat($1) }),
        ]
        var boltBest = (30.0, Font.Weight.regular, Double.infinity)
        for w in [Font.Weight.light, .regular, .medium, .semibold, .bold] {
            for s in stride(from: 20.0, through: 36.0, by: 0.5) {
                for above in stride(from: 52.0, through: 55.0, by: 0.5) {
                    var t = g; t.boltSize = CGFloat(s); t.boltWeight = w; t.boltAbove = CGFloat(above)
                    let e = errors(t)["bolt"]!
                    if e < boltBest.2 { boltBest = (s, w, e); g.boltAbove = CGFloat(above) }
                }
            }
        }
        g.boltSize = CGFloat(boltBest.0); g.boltWeight = boltBest.1
        print("bolt weight \(g.boltWeight) size \(g.boltSize) above \(g.boltAbove) error \(String(format: "%.3f", boltBest.2))")
        var steps = knobs.map(\.step)
        for round in 0..<8 {
            for (i, knob) in knobs.enumerated() {
                var current = errors(g)[knob.part]!
                for direction in [1.0, -1.0] {
                    while true {
                        var t = g; knob.set(&t, knob.get(g) + direction * steps[i])
                        let e = errors(t)[knob.part]!
                        if e < current - 0.0005 { g = t; current = e } else { break }
                    }
                }
            }
            steps = steps.map { $0 / 2 }
            let e = errors(g)
            print("round \(round): " + e.map { String(format: "%@ %.3f", $0.key, $0.value) }.sorted().joined(separator: "  "))
        }
        let light = errors(g, dark: false)
        print("light check: " + light.map { String(format: "%@ %.3f", $0.key, $0.value) }.sorted().joined(separator: "  "))
        print(String(format: """
        midRadius %.3f stroke %.3f knockRadius %.3f end %.3f knockDY \(g.knockDY)
        boltSize %.3f boltAbove %.3f boltDX %.3f dotDiameter %.3f
        """, g.midRadius, g.stroke, Double(g.knockRadius), g.end, g.boltSize, g.boltAbove, g.boltDX, g.dotDiameter))
    }
}
