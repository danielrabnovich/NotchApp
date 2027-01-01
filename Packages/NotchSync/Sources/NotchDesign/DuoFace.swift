import NotchSync
import SwiftUI

/// A Duo drawn from its state: the ring's colour for what it means, the connection in the middle
/// (Wi-Fi with its bars, Ethernet, a hotspot, offline), and the volume in the dots. The Duo Glance
/// draws the Mac's own; NotchApp Pocket draws the same state, synced, so the two are one picture.
public struct DuoFace: View {
    /// Where it's drawn: on the notch's black, or on a phone's light or dark surface.
    public enum Palette: Sendable { case notch, adaptive }

    public var state: DuoState
    public var palette: Palette
    /// Overrides the ring's level (the plug-in sweep).
    public var level: Double?
    /// Shown in the middle instead of the connection (headphones that just took over the sound).
    public var arrived: String?
    @Environment(\.colorScheme) private var scheme

    public init(_ state: DuoState, palette: Palette, level: Double? = nil, arrived: String? = nil) {
        self.state = state
        self.palette = palette
        self.level = level
        self.arrived = arrived
    }

    public var body: some View {
        DuoIndicator(level: level ?? state.level, charging: state.bolt, fill: ringColor,
                     dots: (0..<4).map { $0 < state.dots ? glyph : nil },
                     track: palette == .notch ? DuoColors.greyOnBlack : DuoColors.grey,
                     unlitDot: palette == .notch ? DuoColors.greyOnBlack : DuoColors.grey,
                     bolt: palette == .notch ? DuoColors.boltGreyOnBlack : DuoColors.boltGrey) { k in
            middle(k)
        }
        .animation(.easeOut(duration: 0.15), value: state.dots)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: state.bolt)
    }

    /// White on the notch (as its other glyphs), the text colour on a phone.
    private var glyph: Color { palette == .notch ? .white.opacity(0.92) : .primary }

    private var ringColor: Color {
        // On a light page the same hues, deeper: yellow on white is 1.3:1.
        let light = palette == .adaptive && scheme == .light
        return switch state.ring {
        case .charging: light ? Color(red: 0, green: 0.62, blue: 0.23) : DuoColors.green
        case .lowPower: light ? Color(red: 0.64, green: 0.53, blue: 0) : Color(red: 1, green: 0.84, blue: 0.04)
        case .low: Color(red: 1, green: 0.27, blue: 0.23)
        case .cpuHot: light ? Color(red: 0.94, green: 0.33, blue: 0.3) : Color(red: 1, green: 0.38, blue: 0.35)
        case .cpuBusy: light ? Color(red: 0.75, green: 0.48, blue: 0) : Color(red: 1, green: 0.7, blue: 0.3)
        case .normal: glyph
        }
    }

    /// `k`: points per px of the 123 px reference, where Droppy's Wi-Fi is a bold 48 px glyph.
    @ViewBuilder private func middle(_ k: CGFloat) -> some View {
        let size = 48 * k
        Group {
            if let arrived {
                Image(systemName: arrived)
                    .font(.system(size: 44 * k, weight: .semibold))
                    .foregroundStyle(Color(red: 0.25, green: 0.6, blue: 1))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                Group {
                    switch state.link {
                    case .wifi:
                        Image(systemName: "wifi", variableValue: state.bars).font(.system(size: size, weight: .bold))
                    case .ethernet:
                        Image(systemName: "cable.connector.horizontal").font(.system(size: size * 0.95, weight: .semibold))
                    case .hotspot:
                        Image(systemName: "personalhotspot").font(.system(size: size * 0.9, weight: .semibold))
                    case .network:
                        Image(systemName: "network").font(.system(size: size * 0.9, weight: .semibold))
                    case .offline:
                        Image(systemName: "wifi.slash").font(.system(size: size, weight: .bold)).opacity(0.5)
                    }
                }
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(glyph)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: arrived)
    }
}
