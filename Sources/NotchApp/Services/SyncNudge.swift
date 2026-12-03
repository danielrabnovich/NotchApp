import Foundation
import Network

/// A tap on the shoulder from NotchApp on iPhone over the local network: "check iCloud now".
/// The request itself goes through iCloud; this only saves waiting for the next check when the
/// Mac gets no push. It carries nothing and does nothing else, so anyone on the network who sends
/// one can only make the Mac sync.
@MainActor
final class SyncNudge {
    static let shared = SyncNudge()
    static let serviceType = "_notchsync._tcp"

    private var listener: NWListener?
    private var last = Date.distantPast

    /// The port it listens on, once it does. The phone connects to it to wake this Mac (through the
    /// network's sleep proxy) and to know NotchApp is the one answering.
    var port: Int? { listener?.port.map { Int($0.rawValue) } }

    func start() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: .tcp)
            listener.service = NWListener.Service(name: Host.current().localizedName, type: Self.serviceType)
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16) { data, _, _, _ in
                    let said = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    connection.cancel()
                    guard said.hasPrefix("sync") else { return }
                    Task { @MainActor in SyncNudge.shared.nudged() }
                }
            }
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state { DebugHooks.log("Sync nudge listener failed: \(error)") }
                if case .ready = state { Task { @MainActor in WakeInfo.shared.refresh() } }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            DebugHooks.log("Sync nudge listener: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    /// At most once every two seconds, however many arrive.
    private func nudged() {
        guard Date().timeIntervalSince(last) > 2 else { return }
        last = Date()
        Task { await MacSync.shared.syncNow() }
    }
}
