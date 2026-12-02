import Foundation

/// What a Duo shows: NotchApp's Duo Glance works it out from the Mac's battery, network and sound,
/// draws it, and sends it to NotchApp Pocket, which draws the same thing (`DuoFace`, NotchDesign).
public struct DuoState: Codable, Sendable, Equatable {
    /// What the ring's colour means.
    public enum Ring: String, Codable, Sendable {
        /// On power: green, with the bolt.
        case charging
        /// Low Power Mode: yellow.
        case lowPower
        /// 20% or less, on battery: red.
        case low
        case normal
        /// A Mac without a battery shows how busy the processor is: amber when busy, red when flat out.
        case cpuBusy, cpuHot
    }

    /// The middle: how the Mac is connected.
    public enum Link: String, Codable, Sendable {
        case wifi, ethernet, hotspot, network, offline
    }

    /// 0…1: the charge, or the processor's load on a Mac without a battery (`cpu`).
    public var level: Double
    public var cpu: Bool
    public var ring: Ring
    /// The bolt in the ring's top: on power, with a battery.
    public var bolt: Bool
    public var link: Link
    /// Wi-Fi's signal in the glyph's three steps (0.33, 0.66, 1).
    public var bars: Double
    /// The volume in quarters, 0…4 (0 when muted).
    public var dots: Int

    public init(level: Double, cpu: Bool = false, ring: Ring, bolt: Bool, link: Link, bars: Double = 1, dots: Int) {
        self.level = level
        self.cpu = cpu
        self.ring = ring
        self.bolt = bolt
        self.link = link
        self.bars = bars
        self.dots = dots
    }

    /// The same, rounded so it only changes when the picture would (for syncing): the charge in
    /// steps of 5%, the processor's load in quarters.
    public var forSync: DuoState {
        var s = self
        let step = cpu ? 0.25 : 0.05
        s.level = (level / step).rounded() * step
        return s
    }
}
