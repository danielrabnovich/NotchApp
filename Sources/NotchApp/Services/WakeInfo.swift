import AppKit
import Foundation
import IOKit.pwr_mgt
import Network
import NotchSync
import SystemConfiguration

/// What NotchApp on iPhone needs to wake this Mac, and the moment it goes to sleep.
///
/// A sleeping Mac answers nothing itself. On a network with a Bonjour Sleep Proxy (an Apple TV or
/// HomePod), the proxy holds the Mac's services while it sleeps and wakes it when something
/// connects to one of them: that's what the phone does, by address (which also works over a VPN
/// such as Tailscale) and by Bonjour. It sends a magic packet as well, for networks without one.
/// For any of it, macOS's "Wake for network access" has to be on, and a MacBook only offers that
/// on power.
///
/// Published in `SyncMac.wake`, end-to-end encrypted like the rest.
@MainActor
final class WakeInfo {
    static let shared = WakeInfo()

    /// Set as the Mac goes to sleep (and sent before it does), cleared when it wakes.
    private(set) var asleepSince: Date?
    private(set) var current: SyncMac.Wake?
    private var proxies: [String: Date] = [:]
    private var browser: NWBrowser?
    private var timer: Timer?
    private var pathMonitor: NWPathMonitor?
    private var powerPort: IONotificationPortRef?
    private var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0

    func start() {
        guard timer == nil else { return }
        refresh()
        browseProxies()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in Task { @MainActor in WakeInfo.shared.refreshSoon() } }
        monitor.start(queue: .main)
        pathMonitor = monitor
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            Task { @MainActor in WakeInfo.shared.refresh() }
        }
        timer?.tolerance = 60
        watchSleep()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        browser?.cancel()
        browser = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    // MARK: What the phone needs

    private var refreshWork: DispatchWorkItem?
    /// A network change comes as a burst; read it once it has settled.
    private func refreshSoon() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { WakeInfo.shared.refresh() } }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func refresh() {
        Task {
            let power = await Self.wakeForNetwork()
            let open = await Self.openPorts([22, 5900])
            await MainActor.run { self.update(power: power, open: open) }
        }
    }

    private func update(power: (onPower: Bool, onBattery: Bool), open: [Int]) {
        guard let link = Self.homeLink() else {
            if current != nil { current = nil; MacPresence.shared.wakeChanged() }
            return
        }
        // NotchApp's own listener first: the phone knows it's NotchApp answering when that connects.
        let ports = ([SyncNudge.shared.port].compactMap { $0 } + open).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        let next = SyncMac.Wake(address: link.address, prefix: link.prefix, hardware: link.hardware,
                                interface: link.kind, ports: ports, onPower: power.onPower, onBattery: power.onBattery,
                                proxies: proxies.keys.sorted(), asleepSince: asleepSince)
        guard next != current else { return }
        current = next
        MacPresence.shared.wakeChanged()
    }

    /// The interface this Mac is on its home network by: the first active Wi‑Fi or Ethernet port
    /// with a private IPv4 address. Not the default route, which a VPN takes over.
    nonisolated static func homeLink() -> (address: String, prefix: Int, hardware: String, kind: String)? {
        var addresses: [String: (String, Int)] = [:]
        var hardware: [String: String] = [:]
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en"), let sa = entry.ifa_addr,
                  (entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING)) == UInt32(IFF_UP | IFF_RUNNING) else { continue }
            switch Int32(sa.pointee.sa_family) {
            case AF_INET:
                var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &addr, &text, socklen_t(INET_ADDRSTRLEN))
                let ip = String(cString: text)
                guard isPrivate(ip), let mask = entry.ifa_netmask else { continue }
                let bits = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                addresses[name] = (ip, bits.nonzeroBitCount)
            case AF_LINK:
                let mac = sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { dl -> String? in
                    let d = dl.pointee
                    guard d.sdl_alen == 6 else { return nil }
                    return withUnsafePointer(to: dl.pointee.sdl_data) { data in
                        data.withMemoryRebound(to: UInt8.self, capacity: Int(d.sdl_nlen) + 6) { bytes in
                            (0..<6).map { String(format: "%02x", bytes[Int(d.sdl_nlen) + $0]) }.joined(separator: ":")
                        }
                    }
                }
                if let mac { hardware[name] = mac }
            default:
                break
            }
        }
        // Ethernet before Wi‑Fi when both are up: it's the one that wakes most reliably.
        let kinds = interfaceKinds()
        let names = addresses.keys.sorted { (kinds[$0] == "Ethernet" ? 0 : 1, $0) < (kinds[$1] == "Ethernet" ? 0 : 1, $1) }
        guard let name = names.first(where: { hardware[$0] != nil }), let (ip, prefix) = addresses[name] else { return nil }
        // macOS hides a Wi‑Fi card's address from apps (it reads 02:00:00:00:00:00); ifconfig is
        // allowed it, and gives the address actually in use on this network (often a private one).
        // Without Location Services macOS shows ifconfig the stand-in too: then there's no address
        // to send, and the phone wakes it through the sleep proxy alone (no magic packet).
        let hidden = "02:00:00:00:00:00"
        let shown = hardware[name] ?? ""
        var mac = shown == hidden ? (ifconfigAddress(name) ?? "") : shown
        if mac == hidden { mac = "" }
        return (ip, prefix, mac, kinds[name] ?? "Ethernet")
    }

    /// The `ether` line of `ifconfig <name>`.
    nonisolated static func ifconfigAddress(_ name: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/ifconfig")
        process.arguments = [name]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parseEther(String(decoding: data, as: UTF8.self))
    }

    nonisolated static func parseEther(_ output: String) -> String? {
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            if fields.count >= 2, fields[0] == "ether", fields[1].split(separator: ":").count == 6 { return fields[1].lowercased() }
        }
        return nil
    }

    nonisolated private static func interfaceKinds() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var out: [String: String] = [:]
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(interface) as String?
            out[bsd] = type == (kSCNetworkInterfaceTypeIEEE80211 as String) ? "Wi‑Fi" : "Ethernet"
        }
        return out
    }

    nonisolated static func isPrivate(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 192 && parts[1] == 168)
    }

    /// "Wake for network access" on power and on battery, from `pmset -g custom`.
    nonisolated static func wakeForNetwork() async -> (onPower: Bool, onBattery: Bool) {
        let output = await Task.detached { () -> String in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["-g", "custom"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            guard (try? process.run()) != nil else { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }.value
        return parsePmset(output)
    }

    nonisolated static func parsePmset(_ output: String) -> (onPower: Bool, onBattery: Bool) {
        var section = "", onPower = false, onBattery = false
        for line in output.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasSuffix("Power:") { section = text; continue }
            let fields = text.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2, fields[0] == "womp" else { continue }
            let on = fields[1] == "1"
            if section.hasPrefix("AC") { onPower = on } else if section.hasPrefix("Battery") { onBattery = on }
        }
        return (onPower, onBattery)
    }

    /// Which of these services answer on this Mac (SSH, Screen Sharing): the proxy keeps them too.
    nonisolated static func openPorts(_ ports: [Int]) async -> [Int] {
        await withTaskGroup(of: Int?.self) { group in
            for port in ports {
                group.addTask {
                    await withCheckedContinuation { done in
                        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
                        let once = Once()
                        connection.stateUpdateHandler = { state in
                            switch state {
                            case .ready: if once.take() { connection.cancel(); done.resume(returning: port) }
                            case .failed, .waiting: if once.take() { connection.cancel(); done.resume(returning: nil) }
                            default: break
                            }
                        }
                        connection.start(queue: .global())
                        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                            if once.take() { connection.cancel(); done.resume(returning: nil) }
                        }
                    }
                }
            }
            var open: [Int] = []
            for await port in group { if let port { open.append(port) } }
            return open.sorted()
        }
    }

    /// The network's sleep proxies, named as their owners named them ("Living Room").
    private func browseProxies() {
        let browser = NWBrowser(for: .bonjour(type: "_sleep-proxy._udp", domain: "local."), using: .udp)
        browser.browseResultsChangedHandler = { results, _ in
            let names = results.compactMap { result -> String? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return Self.proxyName(name)
            }
            Task { @MainActor in
                let now = Date()
                for name in names { WakeInfo.shared.proxies[name] = now }
                WakeInfo.shared.refresh()
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    /// "70-35-60-63.1 Living Room" (the proxy's metric, then its name) → "Living Room".
    nonisolated static func proxyName(_ raw: String) -> String {
        let parts = raw.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].allSatisfy({ $0.isNumber || $0 == "-" || $0 == "." }) else { return raw }
        return String(parts[1])
    }

    // MARK: Going to sleep

    /// Holds sleep for a moment so "asleep" reaches iCloud first: the phone then knows to offer
    /// Wake rather than wait for an answer. A few seconds at most; sleep goes ahead regardless.
    private func watchSleep() {
        guard rootPort == 0 else { return }
        var port: IONotificationPortRef?
        let context = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(context, &port, { context, _, message, argument in
            guard let context else { return }
            let me = Unmanaged<WakeInfo>.fromOpaque(context).takeUnretainedValue()
            let token = Int(bitPattern: argument)
            MainActor.assumeIsolated { me.power(message, token: token) }
        }, &notifier)
        guard rootPort != 0, let port else { return }
        powerPort = port
        IONotificationPortSetDispatchQueue(port, .main)
    }

    // IOKit's messages (IOMessage.h): macros Swift doesn't import.
    private static let canSystemSleep: natural_t = 0xE000_0270
    private static let systemWillSleep: natural_t = 0xE000_0280
    private static let systemHasPoweredOn: natural_t = 0xE000_0300

    private func power(_ message: natural_t, token: Int) {
        switch message {
        case Self.canSystemSleep:
            IOAllowPowerChange(rootPort, token)
        case Self.systemWillSleep:
            asleepSince = Date()
            current?.asleepSince = asleepSince
            let rootPort = rootPort
            Task {
                await MacPresence.shared.publishNow(within: .seconds(8))
                IOAllowPowerChange(rootPort, token)
            }
        case Self.systemHasPoweredOn:
            asleepSince = nil
            current?.asleepSince = nil
            MacPresence.shared.wakeChanged()
            refreshSoon()
        default:
            break
        }
    }
}

/// True the first time it's asked, from any thread.
private final class Once: @unchecked Sendable {
    private var taken = false
    private let lock = NSLock()
    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if taken { return false }
        taken = true
        return true
    }
}
