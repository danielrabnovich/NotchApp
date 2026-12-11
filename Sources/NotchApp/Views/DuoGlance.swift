import CoreAudio
import NotchDesign
import NotchSync
import SwiftUI

/// The Duo Glance: battery, network and volume in one small glyph, after DuoBar by Mike Li
/// (github.com/Mikeli7666/DuoBar, MIT), which brought the iPhone's three-in-one status glyph to
/// the Mac. It's drawn by the shared `DuoIndicator` (NotchDesign), whose measures copy the Duo in
/// Droppy's iPhone app pixel for pixel; NotchApp Pocket draws the same one. This view decides
/// what it shows:
///
/// - Ring: battery charge (green on power, yellow in Low Power Mode, red when low), or how busy
///   the processor is on a Mac without a battery.
/// - Middle: Wi-Fi with its signal, Ethernet, or offline. For a moment after headphones take
///   over the sound, them instead.
/// - Dots: the output volume in quarters; none lit when muted.
struct DuoGlyph: View {
    /// The ring's outer size; everything else scales from it.
    var diameter: CGFloat = 22
    // Observed so it redraws when any of them changes; `current` reads them.
    @ObservedObject private var battery = BatteryMonitor.shared
    @ObservedObject private var network = NetworkMonitor.shared
    @ObservedObject private var audio = AudioOutputManager.shared
    @ObservedObject private var stats = SystemMonitor.shared
    /// Scroll on it to change the volume (off for the copy in a peek).
    var scrollable = true
    /// Headphones that just took over the sound, shown in the middle for a moment.
    @State private var arrived: String?
    /// Plugging in: the ring sweeps up from empty to the charge, once.
    @State private var sweep: Double?
    @State private var sweepID = 0
    @State private var arrivedTask: Task<Void, Never>?

    var body: some View {
        let d = diameter
        let state = Self.current
        DuoFace(state, palette: .notch, level: sweep, arrived: arrived)
            .animation(.easeInOut(duration: 0.5), value: state.level)
            .frame(width: d, height: d)
            .pixelSnapped()
            .overlay { if scrollable { ScrollCatcher(onScroll: Self.scrollVolume) } }
            .onChange(of: state.bolt) { _, plugged in
                // Plugging in: the ring sweeps up from empty to the charge, once. Each plug-in has its
                // own number, so an earlier one's ending can't cut a later one short.
                sweepID += 1
                guard plugged else { sweep = nil; return }
                let id = sweepID
                sweep = 0
                withAnimation(.easeOut(duration: 1.1).delay(0.1)) { sweep = Self.current.level }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if sweepID == id { sweep = nil } }
            }
            .onChange(of: audio.currentID) { _, _ in headphonesArrived() }
            .onDisappear { arrivedTask?.cancel() }
    }

    /// What the Duo shows now, from the Mac's battery, network and sound. NotchApp Pocket draws
    /// the same (MacPresence sends it).
    static var current: DuoState {
        let battery = BatteryMonitor.shared, info = NetworkMonitor.shared.info, audio = AudioOutputManager.shared
        let onPower = battery.isCharging || battery.isPluggedIn
        let level: Double, ring: DuoState.Ring
        if battery.hasBattery {
            level = Double(battery.level) / 100
            ring = battery.lowPowerMode ? .lowPower : onPower ? .charging : battery.level <= 20 ? .low : .normal
        } else {
            level = SystemMonitor.shared.snapshot.cpuTotal
            ring = level > 0.85 ? .cpuHot : level > 0.6 ? .cpuBusy : .normal
        }
        let link: DuoState.Link = switch info.kind {
        case .wifi: .wifi
        case .vpn where info.rssi != nil: .wifi // A VPN over Wi-Fi shows the Wi-Fi's bars.
        case .ethernet: .ethernet
        case .cellular: .hotspot
        case .vpn, .other: .network
        case .offline: .offline
        }
        let v = audio.level
        let dots = audio.muted || v <= 0.005 ? 0 : min(4, max(1, Int((Double(v) * 4).rounded(.up))))
        return DuoState(level: level, cpu: !battery.hasBattery, ring: ring, bolt: battery.hasBattery && onPower, link: link,
                        bars: info.signalQuality.map(bars) ?? 1, dots: dots)
    }

    /// Signal in the Wi-Fi glyph's three steps, as the menu bar draws it.
    static func bars(_ quality: Double) -> Double {
        quality > 0.55 ? 1 : quality > 0.25 ? 0.66 : 0.33
    }

    /// AirPods, Beats or other Bluetooth headphones becoming the output: their glyph for a moment.
    /// Going back to the speakers isn't news.
    private func headphonesArrived() {
        guard let device = audio.current,
              device.transport == kAudioDeviceTransportTypeBluetooth || device.transport == kAudioDeviceTransportTypeBluetoothLE else { return }
        arrivedTask?.cancel()
        arrived = device.icon
        arrivedTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            arrived = nil
        }
    }

    // MARK: - Volume

    /// A trackpad's fine deltas or a wheel's notches, up to raise the volume.
    private static func scrollVolume(_ delta: CGFloat, precise: Bool) {
        guard AudioOutputManager.canSetVolume else { return }
        HUDController.quietUntil = Date().addingTimeInterval(0.8)
        let step = Float(delta) * (precise ? 0.004 : 0.04)
        let v = min(1, max(0, AudioOutputManager.volume + step))
        AudioOutputManager.volume = v
        AudioOutputManager.isMuted = v <= 0.001
        if Int(v * 16) != Int((v - step) * 16) { Haptics.level() }
    }


}

extension DuoGlyph {
    /// What the Glance's tooltip says: "Wi-Fi “Home” · 82% · Volume 40%".
    @MainActor static var summary: String {
        let info = NetworkMonitor.shared.info, battery = BatteryMonitor.shared, audio = AudioOutputManager.shared
        let net: String = switch info.kind {
        case .wifi: info.ssid.map { "Wi-Fi “\($0)”" } ?? "Wi-Fi"
        case .vpn where info.rssi != nil: (info.ssid.map { "Wi-Fi “\($0)”" } ?? "Wi-Fi") + " · VPN"
        case .offline: "Offline"
        default: info.interfaceName.isEmpty ? "Connected" : info.interfaceName
        }
        let ring = battery.hasBattery ? "Battery \(battery.level)%\(battery.isCharging ? ", charging" : "")"
                                      : "CPU \(Int((SystemMonitor.shared.snapshot.cpuTotal * 100).rounded()))%"
        let volume = audio.muted ? "Muted" : "Volume \(Int((audio.level * 100).rounded()))%"
        return [net, ring, volume + (audio.current.map { " on \($0.name)" } ?? "")].joined(separator: " · ")
    }
}

/// Catches scrolling over a view and nothing else: clicks and hovers fall through to SwiftUI.
private struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView(onScroll: onScroll) }
    func updateNSView(_ view: CatcherView, context: Context) { view.onScroll = onScroll }

    final class CatcherView: NSView {
        var onScroll: (CGFloat, Bool) -> Void
        init(onScroll: @escaping (CGFloat, Bool) -> Void) {
            self.onScroll = onScroll
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        // Only a scroll lands here; anything else goes to what's underneath.
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            // Natural scrolling flips the deltas; fingers up on the trackpad, or the wheel turned up,
            // still means louder.
            let dy = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            guard dy != 0 else { return }
            onScroll(dy, event.hasPreciseScrollingDeltas)
        }
    }
}
