import Combine
import Foundation

/// One reading of every sensor.
struct SystemSnapshot {
    var cpuUser = 0.0
    var cpuSystem = 0.0
    var cores: [Double] = []
    var cpuTemp: Double?
    var cpuTempMax: Double?
    var cpuPower: Double?
    var loadAverage: [Double] = []

    var gpu: Double?
    var gpuMemory: UInt64?
    var gpuRenderer: Double?
    var gpuTiler: Double?
    var gpuTemp: Double?
    var gpuTempMax: Double?
    var gpuPower: Double?

    var memory = MemoryReading()

    var systemPower: Double?
    /// The whole chip (SMC PHPC: tracks CPU + GPU + the rest of the SoC; CPU is this less the GPU
    /// where IOReport doesn't report CPU energy, as on M5).
    var packagePower: Double?
    /// The display backlight (SMC PDBR: 8 W at full brightness, 0.2 W dim on a 14" MacBook Pro).
    var displayPower: Double?
    /// Roughly the memory system (SMC PPMC, which follows memory traffic; not an exact DRAM reading).
    var memoryPower: Double?
    var batteryPower: Double?
    var adapterWatts: Int?
    var batteryMinutesRemaining: Int?
    var batteryHealth: Double?
    var batteryCycles: Int?
    var batteryTemp: Double?
    var fans: [Double] = []
    var fanMax: [Double] = []

    /// Per-app usage; only filled while a card's detail side is showing.
    var topCPU: [AppUsage] = []
    var topMemory: [AppUsage] = []
    var topPower: [AppUsage] = []
    var topDisk: [AppUsage] = []

    /// Bytes per second in and out over the network (every interface but tunnels).
    var netDown = 0.0
    var netUp = 0.0
    /// Bytes per second read from and written to the drives.
    var diskRead = 0.0
    var diskWrite = 0.0
    /// The startup disk first, then any other drives plugged in.
    var volumes: [DiskReader.Volume] = []

    var cpuTotal: Double { cpuUser + cpuSystem }
}

/// Samples CPU, GPU, memory, temperatures, fans and power for the Stats tab.
/// Ticks quickly while a stats view is on screen and slowly otherwise, so the graphs
/// already have history when the notch opens.
@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    static let historyLength = 48

    @Published private(set) var snapshot = SystemSnapshot()
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var cpuSystemHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published private(set) var powerHistory: [Double] = []
    @Published private(set) var diskHistory: [Double] = []
    @Published private(set) var diskWriteHistory: [Double] = []
    @Published private(set) var netDownHistory: [Double] = []
    @Published private(set) var netUpHistory: [Double] = []
    /// Debug hook: "<card>#<nonce>" expands that card (anything else collapses).
    @Published var debugExpand = ""

    /// Asks the Stats tab to open a card (a Glance was clicked); it picks this up as it appears.
    func requestCard(_ kind: StatKind) {
        debugExpand = "\(kind.rawValue)#\(Date().timeIntervalSince1970)"
    }

    /// A card asked for in the last couple of seconds, if any.
    var pendingCard: StatKind? {
        let parts = debugExpand.split(separator: "#")
        guard parts.count == 2, let at = Double(parts[1]), Date().timeIntervalSince1970 - at < 2 else { return nil }
        return StatKind(rawValue: String(parts[0]))
    }

    /// Whether each core is in the fastest cluster, for colouring the core bars.
    let performanceCores = CPULoadReader.performanceCores()
    /// Names of the fastest and other clusters, e.g. "Super" / "Performance" on M5, "Performance" / "Efficiency" before.
    let clusterNames: (fast: String, other: String) = (sysctlString("hw.perflevel0.name") ?? "Performance",
                                                       sysctlString("hw.perflevel1.name") ?? "Efficiency")
    let gpuInfo = GPUReader.info()

    private let queue = DispatchQueue(label: "com.notchapp.sensors", qos: .utility)
    private let sampler = Sampler()
    private var timer: DispatchSourceTimer?
    private var viewers = 0
    private var detailViewers = 0
    /// Stats are pinned beside the closed notch: keep sampling (every 2s) even with the Stats tab off.
    private var liveDemand = false
    private var cancellables = Set<AnyCancellable>()

    func start() {
        AppSettings.shared.$statsEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                DispatchQueue.main.async { self?.reschedule(enabled: enabled) }
            }
            .store(in: &cancellables)
        // Nobody to show it to while the Mac is locked or its displays sleep.
        Presence.shared.$away
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.reschedule(enabled: AppSettings.shared.statsEnabled) } }
            .store(in: &cancellables)
    }

    func setLiveDemand(_ wanted: Bool) {
        guard wanted != liveDemand else { return }
        liveDemand = wanted
        reschedule(enabled: AppSettings.shared.statsEnabled)
    }

    func viewerAppeared() {
        viewers += 1
        if viewers == 1 { reschedule(enabled: AppSettings.shared.statsEnabled) }
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { reschedule(enabled: AppSettings.shared.statsEnabled) }
    }

    /// A card listing apps was expanded; per-app stats are only gathered while one is showing.
    func detailAppeared() {
        detailViewers += 1
        if detailViewers == 1 { reschedule(enabled: AppSettings.shared.statsEnabled) }
    }

    func detailDisappeared() {
        detailViewers = max(0, detailViewers - 1)
        if detailViewers == 0 { reschedule(enabled: AppSettings.shared.statsEnabled) }
    }

    private func reschedule(enabled: Bool) {
        timer?.cancel()
        timer = nil
        guard enabled || liveDemand, !Presence.shared.away else { return }
        // Nothing showing stats: a slow trickle that just keeps the graphs' history going.
        let interval: Double = viewers > 0 ? 1 : liveDemand ? 2 : 10
        let details = viewers > 0 && detailViewers > 0
        // Only a Glance watching (the rings: CPU, GPU, memory): the sensors (SMC temperatures, fans,
        // power, the battery) every fifth tick, as when nothing shows stats; they barely move in 2 s.
        let fullEvery = viewers > 0 ? 1 : 5
        var tick = 0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(viewers > 0 ? 100 : 500))
        t.setEventHandler { [sampler] in
            defer { tick += 1 }
            let s = sampler.sample(details: details, sensors: tick % fullEvery == 0)
            DispatchQueue.main.async { MainActor.assumeIsolated { SystemMonitor.shared.apply(s) } }
        }
        t.resume()
        timer = t
    }

    /// Debug (`homeshot`): a fixed reading in place of the live ones, so shots repeat exactly.
    private var previewing = false

    func preview(_ s: SystemSnapshot?) {
        previewing = s != nil
        if let s { snapshot = s }
    }

    private func apply(_ s: SystemSnapshot) {
        guard !previewing else { return }
        snapshot = s
        push(&cpuHistory, s.cpuTotal)
        push(&cpuSystemHistory, s.cpuSystem)
        push(&gpuHistory, s.gpu ?? 0)
        push(&memoryHistory, s.memory.total > 0 ? Double(s.memory.used) / Double(s.memory.total) : 0)
        if let power = s.systemPower { push(&powerHistory, power) }
        push(&diskHistory, s.diskRead + s.diskWrite)
        push(&diskWriteHistory, s.diskWrite)
        push(&netDownHistory, s.netDown)
        push(&netUpHistory, s.netUp)
    }

    private func push(_ history: inout [Double], _ value: Double) {
        history.append(value)
        if history.count > Self.historyLength { history.removeFirst(history.count - Self.historyLength) }
    }
}

/// Owns the readers; only used on the monitor's serial queue.
private final class Sampler: @unchecked Sendable {
    private let cpu = CPULoadReader()
    private let smc = SMCReader()
    private let energy = EnergyReader()
    private let processes = ProcessReader()
    private let disk = DiskReader()
    /// The network's byte counters at the last sample. Read here, on the same tick as the rest, rather
    /// than from NetworkMonitor's own timer: two timers out of step redraw the notch twice a second.
    private var lastNet: (time: UInt64, down: UInt64, up: UInt64)?
    /// Volumes change slowly and reading them touches every mounted one: every 30 s at most.
    private var volumesRead: UInt64 = 0
    private lazy var keys = TemperatureKeys(smc: smc)

    init() {
        // Both readers report deltas, so take a baseline now to avoid a zero first sample.
        _ = cpu.sample()
        _ = energy?.sample()
        _ = disk.sample()
    }

    private let gpuShare = GPUShare()

    /// The last full reading, whose sensor values a light one carries over.
    private var last = SystemSnapshot()

    func sample(details: Bool, sensors: Bool = true) -> SystemSnapshot {
        var s = sensors ? SystemSnapshot() : last

        let cores = cpu.sample()
        s.cores = cores.map { $0.user + $0.system }
        if !cores.isEmpty {
            s.cpuUser = cores.map(\.user).reduce(0, +) / Double(cores.count)
            s.cpuSystem = cores.map(\.system).reduce(0, +) / Double(cores.count)
        }

        if let gpu = GPUReader.sample() {
            s.gpu = gpu.usage
            s.gpuRenderer = gpu.renderer
            s.gpuTiler = gpu.tiler
            s.gpuMemory = gpu.memory
        }
        s.memory = MemoryReader.sample()
        if let io = disk.sample() { s.diskRead = io.read; s.diskWrite = io.write }
        let (down, up) = NetworkMonitor.byteCounters()
        let netTime = DispatchTime.now().uptimeNanoseconds
        if let lastNet, netTime > lastNet.time {
            let seconds = Double(netTime - lastNet.time) / 1e9
            // Counters reset when an interface goes away: a zero rather than a spike.
            s.netDown = down >= lastNet.down ? Double(down - lastNet.down) / seconds : 0
            s.netUp = up >= lastNet.up ? Double(up - lastNet.up) / seconds : 0
        }
        lastNet = (netTime, down, up)
        let now = DispatchTime.now().uptimeNanoseconds
        if volumesRead == 0 || now - volumesRead > 30_000_000_000 {
            s.volumes = DiskReader.volumes()
            last.volumes = s.volumes
            volumesRead = now
        } else {
            s.volumes = last.volumes
        }

        // A light reading stops here: the load and memory are fresh, and the two sensors the rings'
        // readout shows (the CPU's temperature, the power drawn); the rest as last read.
        guard sensors else {
            if let smc {
                let cpuTemps = valid(keys.cpu.compactMap { smc.value($0) })
                if let t = average(cpuTemps) { s.cpuTemp = t; s.cpuTempMax = cpuTemps.max() }
                if let power = smc.value("PSTR") { s.systemPower = power }
            }
            s.topCPU = []; s.topMemory = []; s.topPower = []; s.topDisk = []
            return s
        }

        if let power = energy?.sample() {
            s.cpuPower = power.cpu
            s.gpuPower = power.gpu
        }
        let battery = BatteryPowerReader.sample()
        if let battery {
            s.batteryPower = battery.battery
            s.adapterWatts = battery.adapterWatts
            s.batteryMinutesRemaining = battery.minutesRemaining
            s.batteryHealth = battery.health
            s.batteryCycles = battery.cycles
        }

        if let smc {
            let cpuTemps = valid(keys.cpu.compactMap { smc.value($0) })
            let gpuTemps = valid(keys.gpu.compactMap { smc.value($0) })
            s.cpuTemp = average(cpuTemps)
            s.cpuTempMax = cpuTemps.max()
            s.gpuTemp = average(gpuTemps)
            s.gpuTempMax = gpuTemps.max()
            s.batteryTemp = smc.value("TB0T").flatMap { valid([$0]).first }
            s.systemPower = smc.value("PSTR")
            s.packagePower = smc.value("PHPC")
            s.displayPower = smc.value("PDBR")
            s.memoryPower = smc.value("PPMC")
            // No CPU energy from IOReport (M5): the package less the GPU.
            if s.cpuPower == nil, let package = s.packagePower, package > 0 {
                s.cpuPower = max(0, package - (s.gpuPower ?? 0))
            }
            s.fans = keys.fans.compactMap { smc.value($0) }
            s.fanMax = keys.fanMax.compactMap { smc.value($0) }
        }

        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) == 3 { s.loadAverage = load }

        if details {
            // The GPU's power, split by each app's share of its time.
            let apps = GPUShare.attribute(gpuShare.sample(), gpuWatts: s.gpuPower, to: processes.sample())
            s.topCPU = Array(apps.filter { $0.cpu >= 0.005 }.sorted { $0.cpu > $1.cpu }.prefix(4))
            s.topMemory = Array(apps.sorted { $0.memory > $1.memory }.prefix(4))
            s.topPower = Array(apps.filter { $0.power >= 0.01 }.sorted { $0.power > $1.power }.prefix(4))
            s.topDisk = Array(apps.filter { $0.disk >= 1024 }.sorted { $0.disk > $1.disk }.prefix(4))
        }
        // The battery controller's figure only refreshes every half minute or so; use it if the SMC has none.
        if s.systemPower == nil { s.systemPower = battery?.systemLoad }
        last = s
        return s
    }

    /// Drops sensors that are idle or reporting garbage.
    private func valid(_ values: [Double]) -> [Double] { values.filter { $0 > 5 && $0 < 130 } }

    private func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// SMC key names differ per chip, so discover them by prefix once.
private struct TemperatureKeys {
    var cpu: [String] = []
    var gpu: [String] = []
    var fans: [String] = []
    var fanMax: [String] = []

    init(smc: SMCReader?) {
        guard let smc else { return }
        let all = smc.allKeys()
        // Tp = performance-core die sensors, Te = efficiency cores, Tg = GPU.
        cpu = all.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
        gpu = all.filter { $0.hasPrefix("Tg") }
        let fanCount = Int(smc.value("FNum") ?? 0)
        fans = (0..<fanCount).map { "F\($0)Ac" }
        fanMax = (0..<fanCount).map { "F\($0)Mx" }
    }
}

private func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(cString: buffer)
}
