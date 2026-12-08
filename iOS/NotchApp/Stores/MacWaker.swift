import Foundation
import Network
import NotchSync
import Observation

/// Wakes the Mac from sleep, from the Mac tab or from Siri and Shortcuts.
///
/// A sleeping Mac answers nothing itself. On its network a Bonjour Sleep Proxy (an Apple TV or
/// HomePod) answers for it, and wakes it when something connects to one of its services. So this
/// connects to them every way it can, all at once:
/// - through Bonjour, which finds the Mac at home;
/// - by its home address, which also gets there from anywhere when a VPN routes to the home
///   network (Tailscale with the Apple TV as a subnet router);
/// - with a magic packet, for networks without a proxy;
/// - and through iCloud: a wake request whose push wakes the Mac in the background wherever the phone
///   is (when the Mac is signed for production pushes), and the Mac turns its display on.
///
/// The Mac is awake when one of those connections is answered for real (a sleep proxy never
/// completes one) or when it reports in to iCloud again.
@MainActor @Observable
final class MacWaker {
    static let shared = MacWaker()

    enum Phase: Equatable {
        case idle
        case waking(since: Date)
        case awake(at: Date)
        case failed(Failure)
    }

    enum Failure: Equatable {
        /// The Mac hasn't said how to wake it (NotchApp on it is older, or it's on no network).
        case unknown
        /// The phone found no way to its home network: away, without a route home.
        case unreachable
        /// It went to sleep on battery, where a MacBook doesn't wake from the network.
        case onBattery
        /// The network was reached and asked; the Mac didn't come.
        case didNotWake
    }

    private(set) var phase: Phase = .idle
    /// The proxy that was asked, for "Asking Living Room…".
    private(set) var via: String?

    /// How long to keep asking before giving up. A Mac woken through a proxy takes a few seconds.
    private let patience: TimeInterval = 45
    private var run: Task<Phase, Never>?

    func reset() {
        run?.cancel()
        run = nil
        phase = .idle
    }

    /// Wakes `mac` and says how it went. A second call while one runs waits for the same answer.
    @discardableResult
    func wake(_ mac: SyncMac) async -> Phase {
        if let run { return await run.value }
        let task = Task { await attempt(mac) }
        run = task
        let result = await task.value
        run = nil
        return result
    }

    private func attempt(_ mac: SyncMac) async -> Phase {
        let started = Date()
        // Through iCloud first: it needs nothing on the home network.
        SyncCenter.shared.asks.wake(mac.id)
        Task { await SyncCenter.shared.syncNow() }
        guard let info = mac.wake, !info.ports.isEmpty || !info.hardware.isEmpty else {
            // No way in at home known: the push alone, watching for the Mac to report in.
            phase = .waking(since: started)
            while Date().timeIntervalSince(started) < patience, !Task.isCancelled {
                if Self.reportedIn(mac.id, since: started) { phase = .awake(at: Date()); return phase }
                try? await Task.sleep(for: .seconds(2))
            }
            phase = Task.isCancelled ? .idle : .failed(.unknown)
            return phase
        }
        phase = .waking(since: started)
        via = info.proxies.first
        let home = Self.phoneIsOn(info)
        var reached = home

        if !info.hardware.isEmpty { Self.magicPacket(to: info) }
        let bonjour = BonjourKnock()
        bonjour.start()
        defer { bonjour.stop() }

        while Date().timeIntervalSince(started) < patience, !Task.isCancelled {
            let round = await Self.knock(info, bonjour: bonjour)
            reached = reached || round.reached || bonjour.found
            if round.answered || Self.reportedIn(mac.id, since: started) {
                phase = .awake(at: Date())
                Task { await SyncCenter.shared.syncNow() }
                return phase
            }
            // Another magic packet now and then: one can be lost while the radio sleeps.
            if !info.hardware.isEmpty, Int(Date().timeIntervalSince(started)) % 10 < 2 { Self.magicPacket(to: info) }
            try? await Task.sleep(for: .seconds(2))
        }
        guard !Task.isCancelled else { phase = .idle; return phase }
        let sleptOnBattery = mac.battery != nil && !mac.pluggedIn && !mac.charging
        if !reached {
            phase = .failed(.unreachable)
        } else if sleptOnBattery && !info.onBattery {
            phase = .failed(.onBattery)
        } else {
            phase = .failed(.didNotWake)
        }
        return phase
    }

    /// The Mac's record came back from iCloud saying it's awake, after the wake began.
    private static func reportedIn(_ id: String, since: Date) -> Bool {
        guard let mac = SyncCenter.shared.macs.snapshot.macs.first(where: { $0.id == id }) else { return false }
        return mac.modified > since && mac.wake?.asleepSince == nil
    }

    // MARK: Connecting

    struct Round: Sendable {
        /// A connection completed: the Mac itself answered.
        var answered = false
        /// Something on the home network answered (a refusal counts): the network is in reach.
        var reached = false
    }

    /// One try at each of the Mac's services, by address, in parallel; the first to connect wins.
    private static func knock(_ info: SyncMac.Wake, bonjour: BonjourKnock) async -> Round {
        if bonjour.answered { return Round(answered: true, reached: true) }
        return await withTaskGroup(of: Round.self) { group in
            for port in info.ports {
                group.addTask { await connect(host: info.address, port: port, sayHello: port == info.ports.first) }
            }
            var round = Round()
            for await result in group {
                round.reached = round.reached || result.reached
                if result.answered {
                    round.answered = true
                    group.cancelAll()
                }
            }
            return round
        }
    }

    /// A TCP connection that gives up after a moment. Through a sleep proxy it never completes, but
    /// the attempt is what wakes the Mac. `sayHello`: NotchApp's own port, told to sync at once.
    nonisolated private static func connect(host: String, port: Int, sayHello: Bool) async -> Round {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return Round() }
        return await withCheckedContinuation { done in
            let parameters = NWParameters.tcp
            (parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.connectionTimeout = 3
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
            let once = OnceFlag()
            @Sendable func finish(_ round: Round) {
                guard once.take() else { return }
                done.resume(returning: round)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if sayHello {
                        connection.send(content: Data("sync\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
                    } else {
                        connection.cancel()
                    }
                    finish(Round(answered: true, reached: true))
                case .waiting(let error), .failed(let error):
                    // Refused: a host on that network said no, so the network is in reach.
                    let refused: Bool = if case .posix(let code) = error { code == .ECONNREFUSED } else { false }
                    connection.cancel()
                    finish(Round(answered: false, reached: refused))
                default:
                    break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3.5) {
                connection.cancel()
                finish(Round())
            }
        }
    }

    /// Six 0xFF bytes, then the Mac's hardware address sixteen times, to its address on ports 9 and 7.
    nonisolated private static func magicPacket(to info: SyncMac.Wake) {
        let bytes = info.hardware.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return }
        var built = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { built.append(contentsOf: bytes) }
        let packet = built
        for port: UInt16 in [9, 7] {
            let connection = NWConnection(host: NWEndpoint.Host(info.address), port: NWEndpoint.Port(rawValue: port)!, using: .udp)
            connection.stateUpdateHandler = { state in
                if case .ready = state {
                    connection.send(content: packet, completion: .contentProcessed { _ in connection.cancel() })
                } else if case .failed = state {
                    connection.cancel()
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { connection.cancel() }
        }
    }

    // MARK: Where the phone is

    /// The phone has an address on the Mac's home network (Wi‑Fi at home), so it can reach it directly.
    nonisolated static func phoneIsOn(_ info: SyncMac.Wake) -> Bool {
        guard let mac = ipv4(info.address) else { return false }
        let mask: UInt32 = info.prefix <= 0 ? 0 : info.prefix >= 32 ? .max : ~(UInt32.max >> UInt32(info.prefix))
        return phoneAddresses().contains { ($0 & mask) == (mac & mask) }
    }

    /// The home network as a route ("10.0.0.0/24"): what a subnet router has to offer.
    nonisolated static func subnet(_ info: SyncMac.Wake) -> String {
        guard let mac = ipv4(info.address) else { return info.address }
        let mask: UInt32 = info.prefix <= 0 ? 0 : ~(UInt32.max >> UInt32(min(info.prefix, 32)))
        let net = mac & mask
        return "\(net >> 24).\((net >> 16) & 255).\((net >> 8) & 255).\(net & 255)/\(info.prefix)"
    }

    nonisolated private static func ipv4(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 < 256 }) else { return nil }
        return parts[0] << 24 | parts[1] << 16 | parts[2] << 8 | parts[3]
    }

    /// The phone's own IPv4 addresses on Wi‑Fi and wired networks (not cellular, not VPNs).
    nonisolated private static func phoneAddresses() -> [UInt32] {
        var out: [UInt32] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard String(cString: entry.ifa_name).hasPrefix("en"), let sa = entry.ifa_addr,
                  sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            out.append(addr)
        }
        return out
    }
}

/// Finds the Mac's NotchApp over Bonjour (a sleep proxy keeps it listed while the Mac sleeps) and
/// connects to it, again and again: each try is a knock the proxy wakes the Mac for.
@MainActor
private final class BonjourKnock {
    private(set) var found = false
    private(set) var answered = false
    private var browser: NWBrowser?
    private var timer: Timer?
    private var endpoints: [NWEndpoint] = []

    func start() {
        let browser = NWBrowser(for: .bonjour(type: "_notchsync._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            Task { @MainActor in
                self.endpoints = results.map(\.endpoint)
                if !results.isEmpty { self.found = true }
                self.knock()
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor in self.knock() }
        }
    }

    func stop() {
        browser?.cancel()
        browser = nil
        timer?.invalidate()
        timer = nil
    }

    private func knock() {
        for endpoint in endpoints {
            let connection = NWConnection(to: endpoint, using: .tcp)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: Data("sync\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
                    Task { @MainActor in self.answered = true }
                case .failed, .waiting:
                    connection.cancel()
                default:
                    break
                }
            }
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { connection.cancel() }
        }
    }
}

/// True the first time it's asked, from any thread.
private final class OnceFlag: @unchecked Sendable {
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
