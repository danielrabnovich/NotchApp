import AppKit
import SwiftUI
import Testing
@testable import NotchApp

/// Words have to read in light mode, dark mode and on any accent colour (WCAG: 4.5:1 for text, 3:1 for a
/// symbol or a bar). Settings was white on white in a popover, and orange on white in half its rows, before.
@MainActor
@Suite struct InkTests {
    private static let modes: [(name: NSAppearance.Name, page: NSColor, card: NSColor)] = [
        (.aqua, NSColor(white: 0.93, alpha: 1), .white), (.darkAqua, NSColor(white: 0.12, alpha: 1), NSColor(white: 0.19, alpha: 1)),
    ]

    private func resolved(_ color: Color, _ mode: NSAppearance.Name) -> NSColor {
        var out = NSColor.clear
        NSAppearance(named: mode)!.performAsCurrentDrawingAppearance { out = NSColor(color).usingColorSpace(.sRGB) ?? .clear }
        return out
    }

    /// `top` seen over `ground`.
    private func over(_ top: NSColor, _ ground: NSColor) -> NSColor {
        let g = ground.usingColorSpace(.sRGB)!
        return g.blended(withFraction: top.alphaComponent, of: top.withAlphaComponent(1)) ?? top
    }

    private func contrast(_ ink: NSColor, _ ground: NSColor) -> Double {
        let a = Ink.luminance(over(ink, ground)), b = Ink.luminance(ground)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test func everyInkReadsOnThePageACardAndItsOwnTint() {
        for (name, ink) in [("soft", Ink.soft), ("good", Ink.good), ("warn", Ink.warn), ("info", Ink.info), ("bad", Ink.bad)] {
            for mode in Self.modes {
                let c = resolved(ink, mode.name)
                for ground in [mode.page, mode.card] {
                    #expect(contrast(c, ground) >= 4.5, "\(name) \(mode.name.rawValue) \(contrast(c, ground))")
                }
                guard name != "soft" else { continue }
                let pill = over(c.withAlphaComponent(0.14), mode.card)
                #expect(contrast(c, pill) >= 4.4, "\(name) on its tint, \(mode.name.rawValue) \(contrast(c, pill))")
            }
        }
    }

    @Test func somebodyElsesColourIsMadeReadable() {
        let picked: [NSColor] = [.systemYellow, .systemOrange, .systemGreen, .systemTeal, .systemPink, .systemBlue, .systemPurple,
                                 .white, .black, Ink.rgb(0x000080), Ink.rgb(0x0000FF), Ink.rgb(0xFFF000)]
        for color in picked {
            for mode in Self.modes {
                #expect(contrast(resolved(Ink.readable(Color(nsColor: color)), mode.name), mode.card) >= 4.5)
                #expect(contrast(resolved(Ink.visible(Color(nsColor: color)), mode.name), mode.card) >= 2.9)
            }
            #expect(contrast(resolved(Ink.onBlack(Color(nsColor: color)), .darkAqua), .black) >= 4.5)
        }
    }

    /// Every accent macOS offers, under a button's words (3:1, as macOS's own white on blue is 4).
    @Test func wordsReadOnEveryAccent() {
        for accent in [0x007AFF, 0xA550A7, 0xF74F9E, 0xFF5257, 0xF7821B, 0xFFC600, 0x62BA46, 0x8C8C8C].map(Ink.rgb) {
            let ratio = contrast(Ink.words(on: accent), accent)
            #expect(ratio >= 3, "\(accent) \(ratio)")
        }
    }

    /// Airy and Clear let a white window through until white words on them were under 2:1. This is the brightest
    /// the shade may get at the foot of an open page, where the last row is (20 points up from the rim).
    @Test func theLastRowReadsOnEveryGlass() {
        for level in AppSettings.GlassLevel.allCases {
            let look = DynamicGlass.Look(level), page: CGFloat = 290
            let stops = DynamicGlass.shade(solid: look.solid, height: page, look: look)
            let at = (page - 20) / page
            let i = stops.firstIndex { $0.location >= at } ?? stops.count - 1
            let shade = NSColor(white: 1 - stops[i].alpha, alpha: 1)
            #expect(contrast(.white, shade) >= 3, "\(level) \(contrast(.white, shade))")
        }
    }

    /// New rows in Settings use `Ink`: the system's grey and its bright colours don't read as text on a light page.
    @Test func settingsUsesInk() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/NotchApp/Settings")
        // These draw the notch itself, which is black in both modes.
        let stages: Set = ["OpeningPreview.swift", "BatteryPane.swift", "HUDPane.swift", "SelectionBarEditor.swift"]
        let faint = [".secondary", ".tertiary", ".orange", ".yellow", ".green"].map { ".foregroundStyle(\($0))" }
        for case let file as URL in try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        where file.pathExtension == "swift" && !stages.contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for style in faint { #expect(!text.contains(style), "\(file.lastPathComponent) has \(style)") }
        }
    }
}
