import AppKit
import SwiftUI

/// RGBA, 8-bit sRGB, rows from the top.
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

@main struct Harness {
    @MainActor static func render(dark: Bool) -> CGImage {
        let bg = dark ? Color.black : Color(red: 242 / 255, green: 241 / 255, blue: 246 / 255)
        let view = ZStack(alignment: .topLeading) {
            bg
            DuoIndicator(level: 1, charging: true, fill: DuoColors.green) { k in
                Image(systemName: "wifi").font(.system(size: 48 * k, weight: .bold)).symbolRenderingMode(.monochrome)
                    .foregroundStyle(dark ? Color.white : Color.black)
            }
            .frame(width: 123, height: 123)
            .offset(x: 51, y: 98.97) // the ring's centre where Droppy's is: 112.5, 160.47
        }
        .frame(width: 220, height: 250)
        .environment(\.colorScheme, dark ? .dark : .light)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.cgImage!
    }

    @MainActor static func main() {
        let dir = CommandLine.arguments[1]
        _ = NSApplication.shared
        for dark in [true, false] {
            let mine = Pixels(render(dark: dark))
            let src = NSImage(contentsOfFile: "\(dir)/crop-\(dark ? "dark" : "light").png")!
            var r = CGRect(origin: .zero, size: src.size)
            let theirs = Pixels(src.cgImage(forProposedRect: &r, context: nil, hints: nil)!)
            var out = [UInt8](repeating: 255, count: 660 * 250 * 4)
            var total = 0.0, n = 0, bad = 0
            var parts: [String: (Double, Int)] = [:]
            for y in 0..<250 { for x in 0..<220 {
                let a = mine.at(x, y), b = theirs.at(x, y)
                let d = (abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)) / 3
                for (col, c) in [(0, a), (220, b), (440, (min(255, d * 4), 0.0, 0.0))] {
                    let i = (y * 660 + col + x) * 4
                    out[i] = UInt8(c.0); out[i + 1] = UInt8(c.1); out[i + 2] = UInt8(c.2)
                }
                guard y > 80 else { continue }
                total += d; n += 1; if d > 40 { bad += 1 }
                let part = y < 125 && abs(x - 112) < 14 ? "bolt" : y > 195 ? "dots" : (abs(x - 112) < 32 && y > 135 && y < 185) ? "glyph" : "arc"
                parts[part, default: (0, 0)].0 += d; parts[part, default: (0, 0)].1 += 1
            } }
            print(dark ? "dark " : "light", String(format: "mean %.2f  >40: %d  ", total / Double(n), bad)
                  + parts.map { String(format: "%@ %.2f", $0.key, $0.value.0 / Double($0.value.1)) }.sorted().joined(separator: "  "))
            let ctx = CGContext(data: &out, width: 660, height: 250, bitsPerComponent: 8, bytesPerRow: 660 * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/compare-\(dark ? "dark" : "light").png"))
        }
    }
}
