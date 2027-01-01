import AppKit
import SwiftUI

/// Colours for words and small symbols in the windows that follow the Mac's light or dark (Settings,
/// Your Data, the welcome window), each readable (4.5:1) on the page, on a card and on a 14% tint of
/// itself. The system's own green, orange and yellow are made for fills: as text on white they're
/// under 2.5, and its secondary grey is under 4. Stronger still with Increase Contrast.
///
/// In the notch, which is always black, the plain colours are right.
enum Ink {
    /// Anything that explains: a line under a title, a footer, a hint, a time.
    static let soft = ink(light: NSColor(white: 0, alpha: 0.62), dark: NSColor(white: 1, alpha: 0.62),
                          strong: (NSColor(white: 0, alpha: 0.8), NSColor(white: 1, alpha: 0.82)))
    /// Allowed, ready, in use, done.
    static let good = ink(light: rgb(0x0F6B34), dark: rgb(0x3DD968), strong: (rgb(0x0A4F26), rgb(0x6BE98D)))
    /// Needs something from you, or might not work.
    static let warn = ink(light: rgb(0x944600), dark: rgb(0xFF9F3D), strong: (rgb(0x6E3300), rgb(0xFFBE7A)))
    static let info = ink(light: rgb(0x0A57BC), dark: rgb(0x80BDFF), strong: (rgb(0x063F8B), rgb(0x9CCBFF)))
    /// Wrong, or deletes something.
    static let bad = ink(light: rgb(0xBE141B), dark: rgb(0xFF9690), strong: (rgb(0x8F0C12), rgb(0xFFA39E)))

    /// Words on the Mac's accent colour: white, as macOS has it, but black on yellow, orange and green.
    static let onAccent = Color(nsColor: NSColor(name: nil) { appearance in
        var ink = NSColor.white
        appearance.performAsCurrentDrawingAppearance { ink = words(on: .controlAccentColor) }
        return ink
    })
    static func words(on accent: NSColor) -> NSColor { luminance(accent) > 0.3 ? NSColor(white: 0, alpha: 0.85) : .white }

    /// The fill of an icon tile with a white symbol on it: the colour itself, darkened at the same hue only as
    /// far as white needs to show (3:1), which is not at all for most, and a good deal for yellow and cyan.
    static func tile(_ tint: Color) -> LinearGradient {
        let shade = { (extra: CGFloat) in
            Color(nsColor: NSColor(name: nil) { appearance in
                var out = NSColor.gray
                appearance.performAsCurrentDrawingAppearance {
                    let base = (NSColor(tint).usingColorSpace(.sRGB) ?? .gray).withAlphaComponent(1)
                    var black: CGFloat = 0
                    out = base
                    while luminance(out) > 0.3, black < 0.9 {
                        black += 0.04
                        out = base.blended(withFraction: black, of: .black) ?? base
                    }
                    out = out.blended(withFraction: extra, of: .black) ?? out
                }
                return out
            })
        }
        return LinearGradient(colors: [shade(0), shade(0.12)], startPoint: .top, endPoint: .bottom)
    }

    /// A colour somebody else picked (an app's, a speaker's, the accent), as words in a window that follows the
    /// Mac: the same hue, darker in light mode or lighter in dark, only as far as it takes to read.
    static func readable(_ color: Color) -> Color {
        adapting(color) { c, dark in dark ? lifted(c, to: 0.32) : sunk(c, to: 0.155) }
    }

    /// The same, as a bar or a block that only has to be seen (3:1).
    static func visible(_ color: Color) -> Color {
        adapting(color) { c, dark in dark ? lifted(c, to: 0.2) : sunk(c, to: 0.27) }
    }

    /// Somebody else's colour on the black notch: a navy calendar or a near-black accent is lifted until it reads.
    static func onBlack(_ color: NSColor) -> NSColor { lifted(color, to: 0.19) }
    static func onBlack(_ color: Color) -> Color { Color(nsColor: onBlack(NSColor(color))) }

    private static func adapting(_ color: Color, _ change: @escaping @Sendable (NSColor, Bool) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            var out = NSColor.gray
            appearance.performAsCurrentDrawingAppearance {
                out = change(NSColor(color).usingColorSpace(.sRGB) ?? .gray, appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            }
            return out
        })
    }

    private static func lifted(_ color: NSColor, to floor: Double) -> NSColor { blended(color, with: .white) { luminance($0) >= floor } }
    private static func sunk(_ color: NSColor, to ceiling: Double) -> NSColor { blended(color, with: .black) { luminance($0) <= ceiling } }

    /// The colour itself if it will do; otherwise with as little white or black in it as will.
    private static func blended(_ color: NSColor, with other: NSColor, until fine: (NSColor) -> Bool) -> NSColor {
        guard let base = color.usingColorSpace(.sRGB) else { return color }
        for step in 0...25 {
            let c = base.blended(withFraction: CGFloat(step) / 25, of: other) ?? base
            if fine(c) { return c }
        }
        return other
    }

    /// How bright a colour looks, 0 to 1 (WCAG's relative luminance).
    static func luminance(_ color: NSColor) -> Double {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    /// A colour that's one thing in light and another in dark.
    static func ink(light: NSColor, dark: NSColor, strong: (light: NSColor, dark: NSColor)? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if let strong, NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast { return isDark ? strong.dark : strong.light }
            return isDark ? dark : light
        })
    }

    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
