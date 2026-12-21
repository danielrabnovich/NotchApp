import SwiftUI
import UniformTypeIdentifiers

/// Live system stats: CPU, GPU, memory, power, disk and network, each with a short history graph.
/// Which cards show is up to the user (right-click a card, or Settings › Stats).
/// Values change every second and the notch rasterises on the CPU, so nothing here animates
/// between readings: figures change in place (rolling digits cost ~20% CPU with six cards open, and
/// made the fast-changing rates hard to read).
struct StatsView: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @EnvironmentObject private var settings: AppSettings
    @State private var expanded: StatKind?
    /// Settings › Stats draws the page to edit in place: cards drag to rearrange and have a button to
    /// take them off; clicking one doesn't open it.
    var editing = false
    @State private var dragging: StatKind?
    @State private var hovered: StatKind?

    private var shown: [StatKind] { StatKind.shown(settings) }

    var body: some View {
        let shown = shown
        let layout = StatsLayout(count: shown.count)
        HStack(spacing: 4) {
            ForEach(shown) { kind in
                let mode = mode(for: kind)
                // Rules between the columns rather than a box around each.
                if kind != shown.first { SectionDivider().padding(.vertical, 10) }
                card(kind, mode: mode)
                    .frame(width: mode == .compact ? layout.compactWidth : nil)
                    .frame(maxWidth: mode == .compact ? layout.compactWidth : .infinity)
                    .modifier(EditableCard(kind: kind, editing: editing, canRemove: shown.count > 1,
                                           dragging: $dragging, hovered: $hovered,
                                           move: { move($0, before: $1) }, remove: { setShown($0, false) }))
                    .contextMenu { menu(shown) }
            }
        }
        .environment(\.statsLayout, layout)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: shown)
        // A card turned off while open: nothing's expanded any more.
        .onChange(of: shown) { _, now in
            if let expanded, !now.contains(expanded) { toggle(expanded) }
        }
        .onAppear {
            monitor.viewerAppeared()
            // Opened from a Glance: show its card.
            if !editing, let kind = monitor.pendingCard, kind != expanded { toggle(kind) }
        }
        .onDisappear {
            monitor.viewerDisappeared()
            if expanded?.listsApps == true { monitor.detailDisappeared() }
        }
        .onChange(of: monitor.debugExpand) { _, command in
            guard !editing else { return }
            let kind = StatKind(rawValue: String(command.prefix { $0 != "#" }))
            if kind != expanded { toggle(kind ?? expanded) }
        }
    }

    private func mode(for kind: StatKind) -> CardMode {
        guard let expanded else { return .normal }
        return expanded == kind ? .expanded : .compact
    }

    @ViewBuilder private func card(_ kind: StatKind, mode: CardMode) -> some View {
        let tap = { if !editing { toggle(kind) } }
        switch kind {
        case .cpu: CPUCard(mode: mode, onTap: tap)
        case .gpu: GPUCard(mode: mode, onTap: tap)
        case .memory: MemoryCard(mode: mode, onTap: tap)
        case .power: PowerCard(mode: mode, onTap: tap)
        case .disk: DiskStatCard(mode: mode, onTap: tap)
        case .network: NetworkStatCard(mode: mode, onTap: tap)
        }
    }

    /// Right-click: which cards show, in their order.
    @ViewBuilder private func menu(_ shown: [StatKind]) -> some View {
        ForEach(StatKind.arranged(settings)) { kind in
            Toggle(kind.title, isOn: Binding(get: { shown.contains(kind) }, set: { setShown(kind, $0) }))
                .disabled(shown == [kind])
        }
        if !editing {
            Divider()
            Button("Arrange Cards…") {
                SettingsRouter.shared.pane = .stats
                SettingsWindowController.shared.show()
            }
        }
    }

    private func setShown(_ kind: StatKind, _ on: Bool) {
        hovered = nil
        StatKind.setShown(kind, on, in: settings)
    }

    /// Puts the dragged card where the one under it is, live, as the selection bar's editor does.
    private func move(_ kind: StatKind, before target: StatKind) {
        var list = StatKind.arranged(settings)
        guard kind != target, let from = list.firstIndex(of: kind), let to = list.firstIndex(of: target) else { return }
        list.remove(at: from)
        list.insert(kind, at: to)
        settings.statsOrder = list.map(\.rawValue)
    }

    /// Expands a card (or collapses it if it is already expanded). Per-app usage is only
    /// sampled while a card that lists apps is open.
    private func toggle(_ kind: StatKind?) {
        let next = kind == expanded ? nil : kind
        let wasListing = expanded?.listsApps == true
        withAnimation(Motion.pane.animation) { expanded = next }
        let isListing = next?.listsApps == true
        if isListing && !wasListing { monitor.detailAppeared() }
        if wasListing && !isListing { monitor.detailDisappeared() }
    }
}

enum StatKind: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, power, disk, network
    var id: String { rawValue }
    var listsApps: Bool { self == .cpu || self == .memory || self == .power || self == .disk }

    /// Every card in the user's order; any the order doesn't name (new in an update) at the end.
    @MainActor static func arranged(_ settings: AppSettings) -> [StatKind] {
        var list: [StatKind] = []
        for raw in settings.statsOrder { if let kind = StatKind(rawValue: raw), !list.contains(kind) { list.append(kind) } }
        return list + allCases.filter { !list.contains($0) }
    }

    /// The cards turned on, in order. Never none: the last one can't be turned off.
    @MainActor static func shown(_ settings: AppSettings) -> [StatKind] {
        let hidden = Set(settings.statsHidden)
        let cards = arranged(settings).filter { !hidden.contains($0.rawValue) }
        return cards.isEmpty ? [.cpu] : cards
    }

    @MainActor static func setShown(_ kind: StatKind, _ on: Bool, in settings: AppSettings) {
        var hidden = settings.statsHidden.filter { $0 != kind.rawValue }
        if !on {
            guard shown(settings) != [kind] else { return }
            hidden.append(kind.rawValue)
        }
        settings.statsHidden = hidden
    }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .power: "Power"
        case .disk: "Disk"
        case .network: "Network"
        }
    }

    /// Three letters, for when five or six cards share the page.
    var short: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "RAM"
        case .power: "PWR"
        case .disk: "SSD"
        case .network: "NET"
        }
    }

    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "cube.transparent"
        case .memory: "memorychip"
        case .power: "bolt.fill"
        case .disk: "internaldrive"
        case .network: "network"
        }
    }

    var tint: Color {
        switch self {
        case .cpu: StatsPalette.cpu
        case .gpu: StatsPalette.gpu
        case .memory: StatsPalette.memory
        case .power: StatsPalette.power
        case .disk: StatsPalette.disk
        case .network: StatsPalette.network
        }
    }
}

private enum CardMode {
    case normal, expanded, compact
}

/// Sizes that follow how many cards share the page.
struct StatsLayout {
    var count = 4

    /// Five or six cards: three-letter names (RAM, PWR, SSD, NET) and a little less padding.
    var dense: Bool { count >= 5 }
    /// The tiles beside an expanded card: as wide as the others leave room for. Below 70 points
    /// they keep just a short name, the figure and the graph.
    var compactWidth: CGFloat {
        switch count - 1 {
        case ...3: 78
        case 4: 60
        default: 50
        }
    }
    var narrow: Bool { compactWidth < 70 }
    /// Width of the summary column inside an expanded card.
    var summaryWidth: CGFloat { dense ? 122 : 138 }
}

private struct StatsLayoutKey: EnvironmentKey {
    static let defaultValue = StatsLayout()
}

extension EnvironmentValues {
    var statsLayout: StatsLayout {
        get { self[StatsLayoutKey.self] }
        set { self[StatsLayoutKey.self] = newValue }
    }
}

enum StatsPalette {
    static let cpu = Color(red: 0.30, green: 0.62, blue: 1.00)
    static let cpuSystem = Color(red: 1.00, green: 0.36, blue: 0.42)
    /// The fastest cluster ("Super" cores on M5, "Performance" before).
    static let cpuFast = Color(red: 1.00, green: 0.55, blue: 0.18)
    static let gpu = Color(red: 0.74, green: 0.47, blue: 1.00)
    static let memory = Color(red: 0.32, green: 0.86, blue: 0.56)
    static let memoryWired = Color(red: 1.00, green: 0.78, blue: 0.30)
    static let memoryCompressed = Color(red: 1.00, green: 0.45, blue: 0.62)
    static let power = Color(red: 1.00, green: 0.62, blue: 0.22)
    static let disk = Color(red: 0.96, green: 0.50, blue: 0.86)
    static let diskWrite = Color(red: 1.00, green: 0.78, blue: 0.94)
    static let network = Color(red: 0.24, green: 0.84, blue: 0.78)
    static let networkUp = Color(red: 0.62, green: 0.66, blue: 1.00)

    static func temperature(_ celsius: Double) -> Color {
        switch celsius {
        case ..<60: Color(red: 0.40, green: 0.88, blue: 0.55)
        case ..<80: Color(red: 1.00, green: 0.80, blue: 0.30)
        default: Color(red: 1.00, green: 0.38, blue: 0.35)
        }
    }
}

// MARK: - Cards

private struct CPUCard: View {
    let mode: CardMode
    let onTap: () -> Void
    @EnvironmentObject private var monitor: SystemMonitor

    var body: some View {
        let s = monitor.snapshot
        StatCard(kind: .cpu, value: percent(s.cpuTotal), unit: "%", temperature: s.cpuTemp, mode: mode, onTap: onTap) {
            Sparkline(values: monitor.cpuHistory, under: monitor.cpuSystemHistory,
                      color: StatsPalette.cpu, underColor: StatsPalette.cpuSystem)
        } footer: {
            CoreBars(loads: s.cores, fast: monitor.performanceCores)
                .frame(height: 22)
        } detail: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    MiniStat(label: "User", value: percent(s.cpuUser) + "%", color: StatsPalette.cpu)
                    MiniStat(label: "System", value: percent(s.cpuSystem) + "%", color: StatsPalette.cpuSystem)
                    MiniStat(label: "Idle", value: percent(1 - s.cpuTotal) + "%", color: .white.opacity(0.6))
                    MiniStat(label: "Load", value: s.loadAverage.first.map { String(format: "%.1f", $0) } ?? "–", color: .white)
                }
                VStack(spacing: 3) {
                    MeterRow(label: monitor.clusterNames.fast, value: clusterLoad(s, fast: true), color: StatsPalette.cpuFast, labelWidth: 72)
                    MeterRow(label: monitor.clusterNames.other, value: clusterLoad(s, fast: false), color: StatsPalette.cpu, labelWidth: 72)
                }
                AppList(apps: s.topCPU, limit: 4, empty: "Measuring…") { app in
                    String(format: app.cpu < 0.1 ? "%.1f%%" : "%.0f%%", app.cpu * 100)
                }
            }
        }
    }

    private func clusterLoad(_ s: SystemSnapshot, fast: Bool) -> Double {
        let loads = s.cores.indices.filter { (monitor.performanceCores[safe: $0] ?? false) == fast }.map { s.cores[$0] }
        return loads.isEmpty ? 0 : loads.reduce(0, +) / Double(loads.count)
    }
}

private struct GPUCard: View {
    let mode: CardMode
    let onTap: () -> Void
    @EnvironmentObject private var monitor: SystemMonitor
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let s = monitor.snapshot
        let info = monitor.gpuInfo
        StatCard(kind: .gpu, value: s.gpu.map(percent) ?? "–", unit: "%", temperature: s.gpuTemp, mode: mode, onTap: onTap) {
            Sparkline(values: monitor.gpuHistory, color: StatsPalette.gpu)
        } footer: {
            VStack(spacing: 3) {
                DetailRow(icon: "bolt.fill", label: "Power", value: s.gpuPower.map(watts) ?? "–")
                DetailRow(icon: "memorychip", label: "Memory", value: s.gpuMemory.map(gigabytes) ?? "–")
            }
        } detail: {
            VStack(alignment: .leading, spacing: 7) {
                Text([info.model, info.cores.map { "\($0)-core GPU" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                VStack(spacing: 5) {
                    MeterRow(label: "Device", value: s.gpu ?? 0, color: StatsPalette.gpu)
                    MeterRow(label: "Renderer", value: s.gpuRenderer ?? 0, color: StatsPalette.gpu)
                    MeterRow(label: "Tiler", value: s.gpuTiler ?? 0, color: StatsPalette.gpu)
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    MiniStat(label: "Hottest", value: s.gpuTempMax.map(settings.formatTemperature) ?? "–",
                             color: s.gpuTempMax.map(StatsPalette.temperature) ?? .white)
                    MiniStat(label: "Average", value: s.gpuTemp.map(settings.formatTemperature) ?? "–",
                             color: s.gpuTemp.map(StatsPalette.temperature) ?? .white)
                    MiniStat(label: "Power", value: s.gpuPower.map(watts) ?? "–", color: .white)
                }
            }
        }
    }
}

private struct MemoryCard: View {
    let mode: CardMode
    let onTap: () -> Void
    @EnvironmentObject private var monitor: SystemMonitor

    var body: some View {
        let m = monitor.snapshot.memory
        let total = Double(max(m.total, 1))
        StatCard(kind: .memory, value: percent(Double(m.used) / total), unit: "%", mode: mode, onTap: onTap) {
            Sparkline(values: monitor.memoryHistory, color: StatsPalette.memory)
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                SegmentBar(segments: [
                    (Double(m.app) / total, StatsPalette.memory),
                    (Double(m.wired) / total, StatsPalette.memoryWired),
                    (Double(m.compressed) / total, StatsPalette.memoryCompressed),
                ])
                .frame(height: 5)
                // The pressure's name when there's room, just its dot when not (six cards).
                ViewThatFits(in: .horizontal) {
                    usage(m, label: true)
                    usage(m, label: false)
                }
            }
        } compactNote: {
            // How much is in use, tinted by memory pressure (it was only a coloured dot).
            let color = PressureDot.color(m.pressure)
            Text("\(gigabytes(m.used, digits: 1)) GB")
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 5)
                .frame(height: 16)
                .background(Capsule().fill(color.opacity(0.16)))
                .help("\(gigabytes(m.used, digits: 1)) of \(gigabytes(m.total, digits: 0)) GB in use")
        } detail: {
            VStack(alignment: .leading, spacing: 7) {
                // Centered, so a long label ("Compressed") has room on both sides.
                HStack(spacing: 4) {
                    MiniStat(label: "App", value: gigabytes(m.app, digits: 1), color: StatsPalette.memory, centered: true)
                    MiniStat(label: "Wired", value: gigabytes(m.wired, digits: 1), color: StatsPalette.memoryWired, centered: true)
                    MiniStat(label: "Compressed", value: gigabytes(m.compressed, digits: 1), color: StatsPalette.memoryCompressed, centered: true)
                    MiniStat(label: "Cached", value: gigabytes(m.cached, digits: 1), color: .white.opacity(0.6), centered: true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        SectionLabel("Top apps")
                        Spacer()
                        SectionLabel("Swap \(gigabytes(m.swapUsed))")
                    }
                    AppList(apps: monitor.snapshot.topMemory, limit: 4, empty: "Measuring…") { gigabytes($0.memory) }
                }
            }
        }
    }

    private func usage(_ m: MemoryReading, label: Bool) -> some View {
        HStack(spacing: 4) {
            Text("\(gigabytes(m.used, digits: 1)) / \(gigabytes(m.total, digits: 0)) GB")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
            PressureDot(level: m.pressure, showsLabel: label)
        }
    }
}

private struct PowerCard: View {
    let mode: CardMode
    let onTap: () -> Void
    @EnvironmentObject private var monitor: SystemMonitor
    /// Where the power goes: by part (CPU, GPU, display…), by app now, or by app over the last
    /// hour. Remembered.
    @AppStorage("stats.powerBy") private var by: PowerBy = .parts
    @ObservedObject private var history = PowerHistory.shared

    var body: some View {
        let s = monitor.snapshot
        let peak = max(20, (monitor.powerHistory.max() ?? 0) * 1.2)
        StatCard(kind: .power, value: s.systemPower.map(formatSmall) ?? "–", unit: "W",
                 mode: mode, onTap: onTap) {
            Sparkline(values: monitor.powerHistory.map { $0 / peak }, color: StatsPalette.power)
        } footer: {
            VStack(spacing: 3) {
                if !s.fans.isEmpty {
                    DetailRow(icon: "fan.fill", label: "Fans", value: rpm(s.fans.reduce(0, +) / Double(s.fans.count)))
                }
                if let battery = s.batteryPower {
                    batteryRow(s, battery)
                } else if let cpu = s.cpuPower {
                    DetailRow(icon: "cpu", label: "CPU", value: watts(cpu))
                }
            }
        } compactNote: {
            // What it's running on, like the others' temperature or memory in use.
            if let text = source(s) {
                HStack(spacing: 2) {
                    Image(systemName: text.icon).font(.system(size: 7.5, weight: .bold))
                    Text(text.value)
                }
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(StatsPalette.power)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 5)
                    .frame(height: 16)
                    .background(Capsule().fill(StatsPalette.power.opacity(0.16)))
                    .help(text.help)
            }
        } detail: {
            // Two columns: where the power goes, then the battery and adapter. (The fans are in
            // the footer.)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    PowerBySwitch(by: $by)
                    switch by {
                    case .parts: breakdown(s)
                    case .now: apps(s)
                    case .hour: hour
                    }
                }
                .frame(maxWidth: .infinity)
                // By app, the list takes the battery's column too: app names need the room.
                if by == .parts {
                    ColumnDivider()
                    VStack(alignment: .leading, spacing: 4) {
                        SectionLabel("Battery")
                        if let battery = s.batteryPower {
                            DetailRow(icon: battery >= 0 ? "arrow.down.to.line" : "arrow.up.to.line",
                                      label: battery >= 0 ? "In" : "Out", value: watts(abs(battery)))
                        }
                        if let adapter = s.adapterWatts {
                            DetailRow(icon: "powerplug.fill", label: "Adapter", value: "\(adapter) W")
                        }
                        if let health = s.batteryHealth {
                            DetailRow(icon: "heart.fill", label: "Health", value: percent(health) + "%")
                        }
                        if let cycles = s.batteryCycles {
                            DetailRow(icon: "arrow.triangle.2.circlepath", label: "Cycles", value: "\(cycles)")
                        }
                        TemperatureRow(label: "Temp", celsius: s.batteryTemp)
                    }
                    .frame(width: 104)
                }
            }
        }
    }

    /// Where the power goes: CPU, GPU, display, memory and everything else, as bars of the total.
    @ViewBuilder private func breakdown(_ s: SystemSnapshot) -> some View {
        let parts: [(label: String, icon: String, watts: Double?, color: Color, approx: Bool)] = [
            ("CPU", "cpu", s.cpuPower, StatsPalette.cpu, false),
            ("GPU", "cube.transparent", s.gpuPower, StatsPalette.gpu, false),
            ("Display", "sun.max.fill", s.displayPower, Color(red: 1, green: 0.85, blue: 0.4), false),
            // "RAM": "Memory" doesn't fit beside its watts in this narrow column.
            ("RAM", "memorychip", s.memoryPower, StatsPalette.memory, true),
        ]
        let known = parts.compactMap(\.watts).reduce(0, +)
        let total = max(s.systemPower ?? known, known, 0.1)
        let other = s.systemPower.map { max(0, $0 - known) }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(parts.filter { $0.watts != nil }, id: \.label) { part in
                MeterRow(label: part.label, value: (part.watts ?? 0) / total, color: part.color,
                         text: watts(part.watts ?? 0), bar: false)
                    .help(part.approx ? "Approximate: the memory controller's power, which follows memory traffic" : "")
            }
            if let other {
                MeterRow(label: "Other", value: other / total, color: .white.opacity(0.4), text: watts(other), bar: false)
                    .help("Storage, Wi-Fi, fans, speakers, power conversion and the rest")
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The apps drawing the most on the processor, helpers counted in. macOS keeps no per-app GPU
    /// figure, and system processes (the window server among them) can't be read from an app.
    private func apps(_ s: SystemSnapshot) -> some View {
        AppList(apps: s.topPower, limit: 5, empty: "Measuring…") { appWatts($0.power) }
            .help("Each app's power right now, its helpers included: the processor's, plus its share of the GPU's.")
    }

    /// The last hour, by average watts: which apps warmed the Mac, not who's busy this second.
    @ViewBuilder private var hour: some View {
        let top = history.top(minutes: 60, limit: 5)
        if top.isEmpty {
            Text(history.span == 0 ? "Starts counting now. Back in a minute." : "Nothing drew much.")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
        } else {
            AppList(apps: top.map { AppUsage(pid: $0.pid, name: $0.name, bundlePath: $0.bundlePath, cpu: 0, memory: 0, power: $0.watts) },
                    limit: 5, empty: "") { appWatts($0.power) }
                .help("Average power over the last \(history.span) min, processor and GPU, helpers included.")
        }
    }

    /// An app idling on the efficiency cores draws hundredths of a watt.
    private func appWatts(_ w: Double) -> String { w < 1 ? String(format: "%.2f W", w) : watts(w) }

    /// Charging, the adapter, or the battery's time left: "+12 W", "94 W", "3h 20m".
    private func source(_ s: SystemSnapshot) -> (icon: String, value: String, help: String)? {
        if let battery = s.batteryPower, battery > 0.5 { return ("bolt.fill", "+" + watts(battery), "Charging at \(watts(battery))") }
        if let adapter = s.adapterWatts { return ("powerplug.fill", "\(adapter) W", "On a \(adapter) W adapter") }
        if let minutes = s.batteryMinutesRemaining { return ("battery.75percent", "\(minutes / 60)h \(minutes % 60)m", "Battery time left") }
        return nil
    }

    @ViewBuilder private func batteryRow(_ s: SystemSnapshot, _ battery: Double) -> some View {
        if battery > 0.5 {
            DetailRow(icon: "bolt.batteryblock.fill", label: "Charging", value: "+" + watts(battery))
        } else if let adapter = s.adapterWatts {
            DetailRow(icon: "powerplug.fill", label: "Adapter", value: "\(adapter) W")
        } else if let minutes = s.batteryMinutesRemaining {
            DetailRow(icon: "battery.75percent", label: "Battery", value: "\(minutes / 60)h \(minutes % 60)m")
        } else {
            DetailRow(icon: "battery.75percent", label: "Battery", value: watts(abs(battery)))
        }
    }
}

private struct DiskStatCard: View {
    let mode: CardMode
    let onTap: () -> Void
    @EnvironmentObject private var monitor: SystemMonitor

    var body: some View {
        let s = monitor.snapshot
        let reads = zip(monitor.diskHistory, monitor.diskWriteHistory).map { max(0, $0 - $1) }
        let rate = SteadyRate(monitor.diskHistory)
        // Scaled to the busiest moment in view, at least 1 MB/s: an idle drive is a flat line.
        let peak = max(1_000_000, (monitor.diskHistory.max() ?? 0) * 1.2)
        let startup = s.volumes.first
        StatCard(kind: .disk, value: rate.value, unit: rate.unit, mode: mode, onTap: onTap) {
            Sparkline(values: monitor.diskHistory.map { $0 / peak }, under: monitor.diskWriteHistory.map { $0 / peak },
                      color: StatsPalette.disk, underColor: StatsPalette.diskWrite)
        } footer: {
            if let startup {
                VStack(alignment: .leading, spacing: 5) {
                    SegmentBar(segments: [(used(startup), StatsPalette.disk)])
                        .frame(height: 5)
                    HStack(spacing: 4) {
                        Text("\(capacity(startup.free)) free")
                            .foregroundStyle(.white.opacity(0.55))
                            .fixedSize()
                        Spacer(minLength: 0)
                        Text(percent(used(startup)) + "%")
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize()
                    }
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                }
                .help("\(startup.name): \(capacity(startup.free)) free of \(capacity(startup.total))")
            }
        } compactNote: {
            if let startup {
                Text(capacity(startup.free))
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(StatsPalette.disk)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(height: 16)
                    .background(Capsule().fill(StatsPalette.disk.opacity(0.16)))
                    .help("\(capacity(startup.free)) free on \(startup.name)")
            }
        } detail: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 0) {
                    MiniStat(label: "Read", value: SteadyRate(reads).text, color: StatsPalette.disk)
                    MiniStat(label: "Write", value: SteadyRate(monitor.diskWriteHistory).text, color: StatsPalette.diskWrite)
                    MiniStat(label: "Free", value: startup.map { capacity($0.free) } ?? "–", color: .white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("Top apps")
                    AppList(apps: s.topDisk, limit: s.volumes.count > 1 ? 2 : 4, empty: "Nothing reading or writing") { rateText($0.disk) }
                }
                // Other drives plugged in, how full each is.
                if s.volumes.count > 1 {
                    VStack(spacing: 3) {
                        ForEach(s.volumes.dropFirst().prefix(2), id: \.name) { volume in
                            MeterRow(label: volume.name, value: used(volume), color: StatsPalette.disk,
                                     text: capacity(volume.free) + " free", labelWidth: 64)
                        }
                    }
                }
            }
        }
    }

    private func used(_ v: DiskReader.Volume) -> Double { v.total > 0 ? 1 - Double(v.free) / Double(v.total) : 0 }
}

/// The traffic comes from SystemMonitor's tick, with the rest; NetworkMonitor only supplies the
/// connection (refreshed every few seconds) and the ping.
private struct NetworkStatCard: View {
    let mode: CardMode
    let onTap: () -> Void
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var network = NetworkMonitor.shared

    var body: some View {
        let down = SteadyRate(monitor.netDownHistory)
        let up = SteadyRate(monitor.netUpHistory)
        // Scaled to the busiest moment in view, at least 250 KB/s, so a trickle stays low.
        let peak = max(250_000, ((monitor.netDownHistory + monitor.netUpHistory).max() ?? 0) * 1.2)
        let info = network.info
        StatCard(kind: .network, value: down.value, unit: down.unit, mode: mode, onTap: onTap) {
            Sparkline(values: monitor.netDownHistory.map { $0 / peak }, under: monitor.netUpHistory.map { $0 / peak },
                      color: StatsPalette.network, underColor: StatsPalette.networkUp)
        } footer: {
            VStack(spacing: 3) {
                DetailRow(icon: "arrow.up", label: "Up", value: up.text)
                DetailRow(icon: connectionIcon(info), label: connectionName(info), value: signal(info) ?? "")
            }
        } compactNote: {
            HStack(spacing: 2) {
                Image(systemName: "arrow.up").font(.system(size: 7.5, weight: .bold))
                Text(up.value + up.unit.prefix(1))
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(StatsPalette.networkUp)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(Capsule().fill(StatsPalette.networkUp.opacity(0.16)))
            .help("Uploading at \(up.text)")
        } detail: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 0) {
                    MiniStat(label: "Down", value: down.text, color: StatsPalette.network)
                    MiniStat(label: "Up", value: up.text, color: StatsPalette.networkUp)
                    MiniStat(label: "Ping", value: network.internetPing.map { "\(Int($0.rounded())) ms" } ?? "–", color: .white)
                }
                VStack(spacing: 3) {
                    // The network's name only when macOS shares it (Location Services).
                    DetailRow(icon: connectionIcon(info), label: connectionName(info),
                              value: info.ssid ?? (info.kind == .offline ? "Not connected" : "Connected"))
                    if let signal = signal(info) {
                        DetailRow(icon: "dot.radiowaves.left.and.right", label: "Signal",
                                  value: [signal, info.txRateMbps.map { "\(Int($0)) Mbps" }].compactMap { $0 }.joined(separator: " · "))
                    }
                    DetailRow(icon: "number", label: "Address", value: info.localIP ?? "–")
                    DetailRow(icon: "arrow.triangle.branch", label: "Router", value: info.router ?? "–")
                    if let vpn = info.vpn {
                        DetailRow(icon: "lock.fill", label: "VPN", value: info.tailscaleIP ?? vpn)
                    }
                }
            }
        }
        // The connection alone (every 5 s, republished only when it changes): no throughput timer,
        // no lookups of the public address.
        .onAppear { network.setStatsDemand(true) }
        .onDisappear { network.setStatsDemand(false) }
        // Opened: one ping, for the latency figure.
        .onChange(of: mode == .expanded) { _, open in if open { network.ping() } }
    }

    private func connectionIcon(_ info: NetworkMonitor.Info) -> String {
        switch info.kind {
        case .wifi: "wifi"
        case .ethernet: "cable.connector.horizontal"
        case .cellular: "personalhotspot"
        case .vpn: "lock.fill"
        case .other: "network"
        case .offline: "wifi.slash"
        }
    }

    private func connectionName(_ info: NetworkMonitor.Info) -> String {
        switch info.kind {
        case .wifi: "Wi-Fi"
        case .ethernet: "Ethernet"
        case .cellular: "Hotspot"
        case .vpn: "VPN"
        case .other: info.interfaceName.isEmpty ? "Network" : info.interfaceName
        case .offline: "Offline"
        }
    }

    private func signal(_ info: NetworkMonitor.Info) -> String? {
        info.rssi.map { "\($0) dBm" }
    }
}

/// In Settings › Stats: the card drags to a new place (the others make way as it passes) and shows
/// a button to take it off while the pointer is over it. Elsewhere, nothing.
private struct EditableCard: ViewModifier {
    let kind: StatKind
    let editing: Bool
    let canRemove: Bool
    @Binding var dragging: StatKind?
    @Binding var hovered: StatKind?
    let move: (StatKind, StatKind) -> Void
    let remove: (StatKind) -> Void

    func body(content: Content) -> some View {
        if editing {
            content
                .opacity(dragging == kind ? 0.3 : 1)
                .overlay(alignment: .topTrailing) {
                    if hovered == kind, dragging == nil, canRemove {
                        Button { remove(kind) } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 15))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color(white: 0.3))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                        .help("Take \(kind.title) off the Stats page")
                        .accessibilityLabel("Remove \(kind.title)")
                    }
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    // A drag let go outside the window never reports a drop: the next hover ends it.
                    if inside, dragging != nil, NSEvent.pressedMouseButtons == 0 { dragging = nil }
                    withAnimation(.easeOut(duration: 0.12)) { hovered = inside ? kind : (hovered == kind ? nil : hovered) }
                }
                .onDrag {
                    dragging = kind
                    return NSItemProvider(object: kind.rawValue as NSString)
                }
                .onDrop(of: [.text], delegate: Reorder(target: kind, dragging: $dragging, move: move))
                .help("Drag to move \(kind.title)")
        } else {
            content
        }
    }

    private struct Reorder: DropDelegate {
        let target: StatKind
        @Binding var dragging: StatKind?
        let move: (StatKind, StatKind) -> Void

        func dropEntered(info: DropInfo) {
            guard let dragging, dragging != target else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { move(dragging, target) }
        }

        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

        func performDrop(info: DropInfo) -> Bool {
            dragging = nil
            return true
        }
    }
}

// MARK: - Building blocks

/// A stat card in one of three sizes: the normal summary; expanded to show details beside
/// the summary; or a slim live tile while another card is expanded. Clicking toggles.
private struct StatCard<Graph: View, Footer: View, Note: View, Detail: View>: View {
    let kind: StatKind
    let value: String
    let unit: String
    var temperature: Double?
    let mode: CardMode
    let onTap: () -> Void
    @ViewBuilder var graph: Graph
    @ViewBuilder var footer: Footer
    @ViewBuilder var compactNote: Note
    @ViewBuilder var detail: Detail

    @State private var hovering = false
    @Environment(\.statsLayout) private var layout

    private var tint: Color { kind.tint }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if mode == .compact {
                compactFace
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
            } else {
                HStack(alignment: .top, spacing: 10) {
                    summary
                        .frame(width: mode == .expanded ? layout.summaryWidth : nil)
                        .frame(maxWidth: mode == .expanded ? layout.summaryWidth : .infinity)
                    if mode == .expanded {
                        ColumnDivider()
                            .transition(.opacity)
                        detail
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(x: 12))
                                    .animation(.easeOut(duration: 0.25).delay(0.12)),
                                removal: .opacity.animation(.easeOut(duration: 0.08))))
                    }
                }
                .transition(.opacity.animation(.easeOut(duration: 0.15)))
            }
        }
        .padding(.horizontal, mode == .compact ? (layout.narrow ? 5 : 7) : (layout.dense ? 8 : 10))
        .padding(.top, 8)
        .padding(.bottom, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // No box: a soft highlight under the pointer (each column is a button), a wash of its
        // colour while it's open.
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(mode == .expanded ? AnyShapeStyle(tint.opacity(0.08)) : AnyShapeStyle(.white.opacity(hovering ? 0.05 : 0)))
        )
        .animation(.easeOut(duration: 0.12), value: hovering)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        .help(mode == .expanded ? "Click to collapse" : "Click for details")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                NotchSectionLabel(title: layout.dense ? kind.short : kind.title, symbol: kind.icon, tint: tint)
                    .fixedSize()
                Spacer(minLength: 2)
                // Six cards: the reading without its thermometer.
                if let temperature { TemperaturePill(celsius: temperature, compact: layout.dense) }
            }
            .frame(height: 16)

            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                Text(unit)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 2)

            graph
                .frame(minHeight: 24, maxHeight: .infinity)
                .padding(.top, 4)
                .padding(.bottom, 8)

            footer
        }
    }

    /// Icon, value and graph only, for the narrow tiles beside an expanded card.
    private var compactFace: some View {
        VStack(alignment: .leading, spacing: layout.narrow ? 3 : 4) {
            // Named in full when there's room, then the three letters, then just the symbol. With
            // five or six cards, three letters throughout, so the row of tiles reads alike.
            // The narrowest tiles (five or six cards) all take the coloured three letters, whether or
            // not one would squeeze its symbol in: a row of tiles should read alike.
            Group {
                if layout.narrow {
                    Text(kind.short)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tint)
                        .fixedSize()
                } else {
                    ViewThatFits(in: .horizontal) {
                        NotchSectionLabel(title: layout.dense ? kind.short : kind.title, symbol: kind.icon, tint: tint)
                            .fixedSize()
                        NotchSectionLabel(title: kind.short, symbol: kind.icon, tint: tint)
                            .fixedSize()
                        Text(kind.short)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                            .fixedSize()
                    }
                }
            }
            .frame(height: 16)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: layout.narrow ? 15 : 20, weight: .semibold, design: .rounded).monospacedDigit())
                // The narrowest tiles shorten a rate's unit ("KB/s" to "K") so the figure stays whole.
                Text(layout.narrow && unit.hasSuffix("B/s") ? " " + unit.prefix(1) : unit)
                    .font(.system(size: layout.narrow ? 8 : 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            graph
                .frame(maxHeight: .infinity)
            Group {
                if let temperature {
                    TemperaturePill(celsius: temperature, compact: true)
                } else {
                    // Left out where it won't fit whole: a squeezed figure reads as a glitch.
                    ViewThatFits(in: .horizontal) {
                        compactNote
                        Color.clear.frame(width: 0)
                    }
                }
            }
            .frame(height: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private extension StatCard where Note == EmptyView {
    init(kind: StatKind, value: String, unit: String, temperature: Double? = nil,
         mode: CardMode, onTap: @escaping () -> Void,
         @ViewBuilder graph: () -> Graph, @ViewBuilder footer: () -> Footer, @ViewBuilder detail: () -> Detail) {
        self.init(kind: kind, value: value, unit: unit, temperature: temperature,
                  mode: mode, onTap: onTap, graph: graph, footer: footer, compactNote: { EmptyView() }, detail: detail)
    }
}

private struct ColumnDivider: View {
    var body: some View {
        Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
    }
}

/// How the power card splits the total.
enum PowerBy: String { case parts, now, hour }

/// The power card's ways to split the total, as its column's heading: PARTS · NOW · HOUR, the
/// one showing brighter. A click on any picks it.
private struct PowerBySwitch: View {
    @Binding var by: PowerBy

    var body: some View {
        // Never wrapped: the Parts column is narrow, and a word broken mid-way reads as a bug.
        HStack(spacing: 5) {
            label("Parts", .parts, help: "CPU, GPU, display, memory and the rest")
            label("Now", .now, help: "Which apps draw the most right now")
            label("Hour", .hour, help: "Which apps drew the most over the last hour")
        }
    }

    private func label(_ text: String, _ value: PowerBy, help: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.4)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.white.opacity(by == value ? 0.95 : 0.5))
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { by = value } }
            .accessibilityAddTraits(.isButton)
            .help(help)
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white.opacity(0.5))
    }
}

/// Area graph of recent values (0…1), newest at the right edge. An optional second
/// series is drawn underneath, e.g. system time inside total CPU.
private struct Sparkline: View {
    let values: [Double]
    var under: [Double]? = nil
    let color: Color
    var underColor: Color = .clear
    /// How many readings span the width (the network keeps more than the others).
    var length = SystemMonitor.historyLength

    // Shapes, not a Canvas: the first Canvas in the notch starts SwiftUI's GPU renderer for its
    // window (~190 MB for a few seconds, ~10 MB for good). See `Graph`.
    var body: some View {
        ZStack {
            Graph { r in Path { $0.move(to: CGPoint(x: 0, y: r.height * 0.5)); $0.addLine(to: CGPoint(x: r.width, y: r.height * 0.5)) } }
                .stroke(.white.opacity(0.07), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            Graph { r in Path { $0.move(to: CGPoint(x: 0, y: r.height - 0.5)); $0.addLine(to: CGPoint(x: r.width, y: r.height - 0.5)) } }
                .stroke(.white.opacity(0.1), lineWidth: 1)
            series(values, color: color, line: true)
            if let under { series(under, color: underColor, line: false) }
        }
    }

    @ViewBuilder private func series(_ values: [Double], color: Color, line: Bool) -> some View {
        let length = length
        if values.count > 1 {
            // A gradient clipped to the area, not a shape filled with one: SwiftUI draws a shape's
            // gradient fill with its GPU renderer (the ~190 MB start-up `Graph` avoids).
            LinearGradient(colors: [color.opacity(line ? 0.45 : 0.7), color.opacity(line ? 0.02 : 0.25)],
                           startPoint: .top, endPoint: .bottom)
                .clipShape(Graph { r in Self.area(Self.points(values, in: r, length: length), bottom: r.height) })
            if line {
                Graph { r in Path { $0.addLines(Self.points(values, in: r, length: length)) } }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                Graph { r in
                    guard let last = Self.points(values, in: r, length: length).last else { return Path() }
                    return Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5))
                }
                .fill(color)
            }
        }
    }

    nonisolated private static func points(_ values: [Double], in r: CGRect, length: Int) -> [CGPoint] {
        let step = r.width / CGFloat(length - 1)
        return values.enumerated().map { i, v in
            CGPoint(x: r.width - CGFloat(values.count - 1 - i) * step, y: r.height * (1 - CGFloat(min(1, max(0, v)))))
        }
    }

    nonisolated private static func area(_ points: [CGPoint], bottom: CGFloat) -> Path {
        var area = Path()
        area.addLines(points)
        area.addLine(to: CGPoint(x: points.last!.x, y: bottom))
        area.addLine(to: CGPoint(x: points.first!.x, y: bottom))
        area.closeSubpath()
        return area
    }
}

/// One thin bar per logical core, fastest cluster in a brighter hue.
private struct CoreBars: View {
    let loads: [Double]
    let fast: [Bool]

    var body: some View {
        GeometryReader { geo in
            let n = max(loads.count, 1)
            let spacing: CGFloat = n > 16 ? 1.5 : 2
            let width = max(1.5, (geo.size.width - spacing * CGFloat(n - 1)) / CGFloat(n))
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(loads.indices, id: \.self) { i in
                    let color = fast[safe: i] == true ? StatsPalette.cpuFast : StatsPalette.cpu
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: width / 2).fill(.white.opacity(0.08))
                        RoundedRectangle(cornerRadius: width / 2)
                            .fill(color.gradient)
                            .frame(height: max(width, geo.size.height * min(1, loads[i])))
                    }
                    .frame(width: width)
                }
            }
        }
    }
}

private struct SegmentBar: View {
    let segments: [(Double, Color)]

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1) {
                ForEach(segments.indices, id: \.self) { i in
                    Rectangle()
                        .fill(segments[i].1)
                        .frame(width: max(0, geo.size.width * min(1, segments[i].0)))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(0.1))
            .clipShape(Capsule())
        }
    }
}

private struct DetailRow: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        // Where a narrow card can't fit the label and the figure, the figure keeps its place and
        // the icon says what it is.
        ViewThatFits(in: .horizontal) {
            row(labelled: true)
            row(labelled: false)
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .lineLimit(1)
    }

    private func row(labelled: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .semibold))
                .frame(width: 11)
                .foregroundStyle(.white.opacity(0.4))
            if labelled {
                Text(label)
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize()
            }
            Spacer(minLength: 2)
            Text(value)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
        }
        .help(labelled ? "" : label)
    }
}

private struct TemperaturePill: View {
    let celsius: Double
    var compact = false
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let color = StatsPalette.temperature(celsius)
        HStack(spacing: 2) {
            if !compact {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 8, weight: .bold))
            }
            Text(settings.formatTemperature(celsius))
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
        }
        // "160°" whole, never "16…".
        .fixedSize()
        .foregroundStyle(color)
        .padding(.horizontal, compact ? 4 : 5)
        .frame(height: 16)
        .background(Capsule().fill(color.opacity(0.16)))
    }
}

private struct PressureDot: View {
    let level: Int
    var showsLabel = true

    static func color(_ level: Int) -> Color {
        switch level {
        case 4: Color(red: 1, green: 0.38, blue: 0.35)
        case 2: Color(red: 1, green: 0.8, blue: 0.3)
        default: StatsPalette.memory
        }
    }

    var body: some View {
        let color = Self.color(level)
        let label = level == 4 ? "Critical" : level == 2 ? "Warning" : "Normal"
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            if showsLabel {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color.opacity(0.9))
            }
        }
        .help("Memory pressure")
    }
}

private struct MiniStat: View {
    let label: String
    let value: String
    let color: Color
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 0) {
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color == .white ? .white : color)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

/// Label, thin meter and value on one line.
private struct MeterRow: View {
    let label: String
    let value: Double
    let color: Color
    var text: String? = nil
    var labelWidth: CGFloat = 50
    /// Without the bar, just the label and the number (where the column's too narrow for one).
    var bar = true

    var body: some View {
        HStack(spacing: 5) {
            Text(label)
                .foregroundStyle(.white.opacity(0.5))
                .minimumScaleFactor(0.8)
                .frame(width: bar ? labelWidth : nil, alignment: .leading)
                .layoutPriority(bar ? 0 : 1)
            if bar {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.08))
                        Capsule().fill(color.gradient)
                            .frame(width: max(3, geo.size.width * min(1, max(0, value))))
                    }
                }
                .frame(height: 4)
            } else {
                Spacer(minLength: 4)
            }
            Text(text ?? percent(value) + "%")
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 26, alignment: .trailing)
                // The same size as the rows around it: the bar gives up the room, not the number.
                .fixedSize()
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .lineLimit(1)
    }
}

private struct TemperatureRow: View {
    let label: String
    let celsius: Double?
    var icon = "thermometer.medium"
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .semibold))
                .frame(width: 11)
                .foregroundStyle(.white.opacity(0.4))
            Text(label).foregroundStyle(.white.opacity(0.5))
            Spacer(minLength: 2)
            Text(celsius.map(settings.formatTemperature) ?? "–")
                .foregroundStyle(celsius.map(StatsPalette.temperature) ?? .white.opacity(0.85))
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .lineLimit(1)
    }
}

/// Top apps with their icons; helpers are already folded into their parent app.
private struct AppList: View {
    let apps: [AppUsage]
    let limit: Int
    let empty: String
    let value: (AppUsage) -> String

    var body: some View {
        VStack(spacing: 3) {
            if apps.isEmpty {
                Text(empty)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(apps.prefix(limit)) { app in
                HStack(spacing: 5) {
                    AppIcon(bundlePath: app.bundlePath, size: 12)
                    Text(app.name)
                        .foregroundStyle(.white.opacity(0.75))
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                    Text(value(app))
                        .foregroundStyle(.white.opacity(0.9))
                        .layoutPriority(1)
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .lineLimit(1)
            }
        }
    }
}

// MARK: - Formatting

/// A transfer rate that holds still enough to read: the last three seconds averaged, in a unit
/// chosen by the busiest moment of the last ten (so a burst doesn't flip it between KB/s and MB/s
/// and back), never below KB/s, and always three figures or so: "0.4", "64.2", "512".
struct SteadyRate {
    let value: String
    let unit: String
    var text: String { "\(value) \(unit)" }

    init(_ history: [Double]) {
        let recent = history.suffix(3)
        let now = recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count)
        let scale = max(now, history.suffix(10).max() ?? 0)
        let units: [(String, Double)] = [("KB/s", 1e3), ("MB/s", 1e6), ("GB/s", 1e9)]
        // The largest unit the recent peak reaches 1 of (at 950, the next: "0.95 MB/s" reads better than "950").
        let (unit, divisor) = units.last { scale >= $0.1 * 0.95 } ?? units[0]
        let v = now / divisor
        self.unit = unit
        self.value = v >= 99.95 ? "\(Int(v.rounded()))" : String(format: "%.1f", v)
    }
}

private func percent(_ v: Double) -> String { "\(Int((min(1, max(0, v)) * 100).rounded()))" }
private func watts(_ v: Double) -> String { "\(formatSmall(v)) W" }
private func rpm(_ v: Double) -> String { v >= 1000 ? String(format: "%.1fk rpm", v / 1000) : "\(Int(v)) rpm" }
private func gigabytes(_ bytes: UInt64) -> String { gigabytes(bytes, digits: 1) + " GB" }
private func rateText(_ bytesPerSecond: Double) -> String { let r = formatRate(bytesPerSecond); return "\(r.value) \(r.unit)" }
/// Disk sizes the way Finder gives them (powers of 1000): "412 GB", "1.2 TB".
private func capacity(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_000_000_000
    return gb >= 1000 ? formatSmall(gb / 1000) + " TB" : (gb >= 10 ? "\(Int(gb.rounded())) GB" : formatSmall(gb) + " GB")
}
private func gigabytes(_ bytes: UInt64, digits: Int) -> String {
    String(format: "%.\(digits)f", Double(bytes) / 1_073_741_824)
}

extension View {
    /// Digits that roll to their new value, for figures that change now and then (Home, Agents).
    /// Not on the Stats page, whose readings change every second.
    /// (The live activities beside the notch change in place instead: less to catch the eye.)
    func rollingNumber<V: Equatable>(_ value: V) -> some View {
        contentTransition(.numericText())
            .animation(.snappy(duration: 0.35), value: value)
    }
}
