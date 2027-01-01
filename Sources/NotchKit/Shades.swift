import Foundation

/// A colour's lightness as it's seen, for its tints and shades and for how well text reads on it.
public enum Shades {
    /// Eleven steps, 50 to 950, as design systems number them: the same hue at each lightness.
    public static let names = ["50", "100", "200", "300", "400", "500", "600", "700", "800", "900", "950"]
    private static let steps = [0.975, 0.945, 0.89, 0.815, 0.735, 0.655, 0.575, 0.495, 0.41, 0.33, 0.24]

    public static func of(_ rgb: UInt32) -> [UInt32] {
        let (l, a, b) = lab(rgb)
        let near = nearest(l)
        return steps.enumerated().map { i, step in
            if i == near { return rgb }
            // Less colour towards white and black, where there's less room for it.
            let fade = 1 - pow(abs(step - 0.6) / 0.46, 2.2)
            return fitted(step, a * max(0.08, fade), b * max(0.08, fade))
        }
    }

    /// Which step a colour sits at.
    public static func nearest(_ rgb: UInt32) -> Int { nearest(lab(rgb).0) }
    private static func nearest(_ l: Double) -> Int { steps.indices.min { abs(steps[$0] - l) < abs(steps[$1] - l) } ?? 5 }

    /// WCAG's contrast, 1 to 21.
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func luminance(_ rgb: UInt32) -> Double {
        let (r, g, b) = linear(rgb)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// The nearest colour to `rgb` that reads at `ratio` on `ground`: as it is, only lighter or darker.
    static func passing(_ rgb: UInt32, on ground: UInt32, ratio: Double) -> UInt32? {
        let (l, a, b) = lab(rgb)
        for step in 1...400 {
            for way in [-1.0, 1] {
                let to = l + way * Double(step) / 400
                guard (0...1).contains(to) else { continue }
                let c = fitted(to, a, b)
                if contrast(c, ground) >= ratio { return c }
            }
        }
        return nil
    }

    static func hex(_ rgb: UInt32) -> String { String(format: "#%06X", rgb) }

    static func oklch(_ rgb: UInt32) -> String {
        let (l, a, b) = lab(rgb), c = (a * a + b * b).squareRoot()
        let h = c < 0.002 ? 0 : (atan2(b, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return String(format: "oklch(%.1f%% %.3f %.0f)", l * 100, c, h)
    }

    // MARK: - Oklab

    private static func linear(_ rgb: UInt32) -> (Double, Double, Double) {
        func one(_ v: UInt32) -> Double {
            let c = Double(v & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return (one(rgb >> 16), one(rgb >> 8), one(rgb))
    }

    private static func lab(_ rgb: UInt32) -> (Double, Double, Double) {
        let (r, g, b) = linear(rgb)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let x = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let y = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let z = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (x, y, z)
    }

    /// Back again, with less colour until a screen can show it.
    private static func fitted(_ l: Double, _ a: Double, _ b: Double) -> UInt32 {
        var k = 1.0
        while k > 0 {
            let parts = channels(l, a * k, b * k)
            if parts.allSatisfy({ (-0.001...1.001).contains($0) }) { return pack(parts) }
            k -= 0.04
        }
        return pack(channels(l, 0, 0))
    }

    private static func channels(_ l: Double, _ a: Double, _ b: Double) -> [Double] {
        let x = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let y = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let z = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        let red = 4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z
        let green = -1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z
        let blue = -0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z
        return [red, green, blue]
    }

    private static func pack(_ parts: [Double]) -> UInt32 {
        parts.reduce(0) { all, v in
            let c = min(1, max(0, v)), s = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
            return all << 8 | UInt32((s * 255).rounded())
        }
    }
}
