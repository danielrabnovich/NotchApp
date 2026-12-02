import Foundation
import Network

/// Taps NotchApp on the Mac on the shoulder over the local network ("check iCloud now") after
/// sending it something, so a question doesn't wait for the Mac's next check. It carries nothing:
/// the request itself always goes through iCloud. Away from home it simply finds no Mac.
@MainActor
final class MacNudge {
    static let shared = MacNudge()
    private var browser: NWBrowser?
    private var stopWork: Task<Void, Never>?

    func nudge() {
        browser?.cancel()
        let browser = NWBrowser(for: .bonjour(type: "_notchsync._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            for result in results {
                let connection = NWConnection(to: result.endpoint, using: .tcp)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: Data("sync\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
                    case .failed, .waiting:
                        connection.cancel()
                    default:
                        break
                    }
                }
                connection.start(queue: .main)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        stopWork?.cancel()
        stopWork = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.browser?.cancel()
            self?.browser = nil
        }
    }
}
