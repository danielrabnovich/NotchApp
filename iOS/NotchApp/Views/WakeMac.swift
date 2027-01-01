import NotchSync
import SwiftUI

/// The top of the Mac tab while the Mac sleeps (or while it's being woken): a night sky, what
/// can wake it, and Wake Mac. Waking turns the moon to a sunrise; done, the sun is up.
struct AsleepCard: View {
    let mac: SyncMac
    @State private var waker = MacWaker.shared
    @State private var showHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                SkyGlyph(phase: waker.phase)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title3.weight(.bold)).foregroundStyle(.white)
                        .contentTransition(.opacity)
                    Text(detail)
                        .font(.subheadline).foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
            }
            actions
        }
        .padding(NP.padding + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NightSky(dawn: dawn).clipShape(.rect(cornerRadius: NP.radius, style: .continuous)) }
        .overlay {
            RoundedRectangle(cornerRadius: NP.radius, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.6), value: waker.phase)
        .sheet(isPresented: $showHelp) { WakeHelp(mac: mac).presentationDetents([.large]) }
        .sensoryFeedback(trigger: waker.phase) { _, phase in
            switch phase {
            case .awake: .success
            case .failed: .warning
            default: nil
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var dawn: Double {
        switch waker.phase {
        case .idle, .failed: 0
        case .waking: 0.55
        case .awake: 1
        }
    }

    private var title: String {
        switch waker.phase {
        case .waking: "Waking \(mac.name)…"
        case .awake: "\(mac.name) is awake"
        case .failed(.unreachable): "Can't reach home from here"
        case .failed(.onBattery): "It's asleep on battery"
        case .failed(.didNotWake): "It didn't wake"
        case .failed(.unknown): "Can't wake it from here yet"
        case .idle: "\(mac.name) is asleep"
        }
    }

    private var detail: String {
        let info = mac.wake
        switch waker.phase {
        case .waking:
            return waker.via.map { "Asking \($0) to wake it." } ?? "Knocking on its network."
        case .awake:
            return "It answered. Everything you send now reaches it right away."
        case .failed(.unreachable):
            return "Your phone has no way to its home network right now. Set up a route home once, and Wake works from anywhere."
        case .failed(.onBattery):
            return "A MacBook only wakes from the network while it's plugged in. It'll pick up what you send when it next wakes."
        case .failed(.didNotWake):
            return "Its network was reached, but it didn't come. Check that it's plugged in and that Wake for network access is on."
        case .failed(.unknown):
            return "Update NotchApp on the Mac: it then says how to wake it."
        case .idle:
            let since = info?.asleepSince.map { "Since \($0.formatted(date: .omitted, time: .shortened))" } ?? "Asleep"
            if mac.battery != nil, !mac.pluggedIn, !mac.charging, info?.onBattery == false {
                return "\(since), on battery: it won't wake from the network until it's plugged in."
            }
            if let proxy = info?.proxies.first { return "\(since). \(proxy) can wake it." }
            return "\(since)."
        }
    }

    @ViewBuilder private var actions: some View {
        switch waker.phase {
        case .waking(let since):
            HStack {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text("\(Int(context.date.timeIntervalSince(since)))s")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                        .contentTransition(.numericText())
                }
                Spacer()
                Button("Stop") { waker.reset() }
                    .buttonStyle(.glass).controlSize(.small)
            }
        case .awake:
            EmptyView()
        default:
            HStack(spacing: 10) {
                Button {
                    Haptics.send()
                    Task { await waker.wake(mac) }
                } label: {
                    Label(isFailed ? "Try Again" : "Wake Mac", systemImage: "sun.max.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.85)) // white on teal is under 2:1
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.glassProminent)
                .tint(NP.awake)
                .accessibilityIdentifier("wake.mac")
                Button {
                    showHelp = true
                } label: {
                    Image(systemName: "questionmark").font(.body.weight(.semibold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("How waking works")
            }
        }
    }

    private var isFailed: Bool { if case .failed = waker.phase { true } else { false } }
}

/// The moon, a sunrise while it's being woken, the sun once it's up.
private struct SkyGlyph: View {
    let phase: MacWaker.Phase
    @State private var pulse = false

    var body: some View {
        ZStack {
            if case .waking = phase {
                ForEach(0..<2) { ring in
                    Circle()
                        .stroke(Color.yellow.opacity(0.5), lineWidth: 1.5)
                        .scaleEffect(pulse ? 1.9 : 1)
                        .opacity(pulse ? 0 : 0.8)
                        .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false).delay(Double(ring) * 0.8), value: pulse)
                }
            }
            Circle().fill(.white.opacity(0.1))
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .symbolRenderingMode(.multicolor)
                .foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 52, height: 52)
        .onAppear { pulse = true }
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch phase {
        case .waking: "sun.horizon.fill"
        case .awake: "sun.max.fill"
        default: "moon.zzz.fill"
        }
    }

    private var color: Color {
        switch phase {
        case .waking, .awake: .yellow
        default: Color(red: 0.86, green: 0.88, blue: 1)
        }
    }
}

/// Deep blue with a scatter of stars, warming toward dawn as `dawn` goes from 0 to 1.
private struct NightSky: View {
    var dawn: Double

    /// Fixed, so the stars stay put between redraws.
    private static let stars: [(x: Double, y: Double, r: Double, a: Double)] = {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        return (0..<34).map { _ in (next(), next() * 0.85, 0.5 + next() * 1.1, 0.25 + next() * 0.6) }
    }()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.11, blue: 0.30), Color(red: 0.04, green: 0.04, blue: 0.12)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.clear, Color(red: 1, green: 0.55, blue: 0.25).opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
                .opacity(dawn)
            Canvas { context, size in
                for star in Self.stars {
                    let rect = CGRect(x: star.x * size.width, y: star.y * size.height, width: star.r * 2, height: star.r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(star.a * (1 - dawn * 0.8))))
                }
            }
        }
    }
}

/// What waking the Mac takes, checked against what the Mac reported, and how to wake it from
/// anywhere. Reached from the Asleep card and from Settings.
struct WakeHelp: View {
    let mac: SyncMac
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let info = mac.wake {
                        Check(ok: info.onPower, title: "Wake for network access",
                              detail: info.onPower
                                  ? (info.onBattery ? "On." : "On while it's plugged in. A MacBook doesn't offer it on battery, so keep it on power when you'll need to wake it.")
                                  : "Off. On the Mac: System Settings › Battery › Options › Wake for network access.")
                        Check(ok: !info.proxies.isEmpty, title: "Something to wake it",
                              detail: info.proxies.isEmpty
                                  ? "No Apple TV or HomePod found on its network. Those answer for a sleeping Mac and wake it; without one, the phone sends a magic packet, which a Mac on Wi‑Fi often ignores."
                                  : "\(Self.list(info.proxies)) \(info.proxies.count == 1 ? "answers" : "answer") for it while it sleeps, and wake it when you tap Wake.")
                        Check(ok: true, title: "On its \(info.interface)",
                              detail: "\(info.address) on the home network.")
                    } else {
                        Check(ok: false, title: "Not set up yet",
                              detail: "Update NotchApp on the Mac. It then tells this iPhone how to wake it.")
                    }
                } header: {
                    Text(mac.name)
                }

                if let info = mac.wake {
                    Section {
                        Step(number: 1, text: "On your \(info.proxies.first.map { "\($0) Apple TV" } ?? "Apple TV"), install Tailscale and sign in with the account this iPhone uses.")
                        Step(number: 2, text: "In Tailscale's settings on the Apple TV, turn on Subnet Router and add \(MacWaker.subnet(info)).")
                        Step(number: 3, text: "In the Tailscale admin console, approve that route for the Apple TV.")
                        Step(number: 4, text: "Keep Tailscale connected on this iPhone. Wake then reaches the Mac from anywhere.")
                    } header: {
                        Text("From anywhere")
                    } footer: {
                        Text("Away from home, nothing on your network is awake to pass the knock on, except the Apple TV. With Tailscale on it, your phone reaches the Mac's home address and the Apple TV wakes it.")
                    }
                }

                Section {
                    Label("“Wake my computer with NotchApp”", systemImage: "mic.fill")
                    Label("Shortcuts, the Action button, or a Control Center control: the Wake My Computer action", systemImage: "square.on.square")
                } header: {
                    Text("Without opening the app")
                }
            }
            .navigationTitle("Waking Your Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        default: names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    private struct Check: View {
        let ok: Bool
        let title: String
        let detail: String

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? NP.calm.ink : NP.now.ink)
                    .font(.body)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.footnote).foregroundStyle(NP.soft)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
    }

    private struct Step: View {
        let number: Int
        let text: String

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(number)")
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(NP.awake.underWords, in: .circle)
                Text(text).font(.subheadline)
            }
            .padding(.vertical, 2)
        }
    }
}
