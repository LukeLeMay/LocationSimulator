import Foundation
import Network

/// Finds the Mac helper on the local network via Bonjour and resolves it to a usable URL.
///
/// Bonjour gives a service *name*, not an address. `URLSession` needs an address, so each result
/// is resolved by opening a connection to the service endpoint and reading the concrete host and
/// port the system picked. That also means the address we end up with is one that genuinely
/// works over whichever link the phone is actually using — Wi-Fi or the USB link — rather than
/// one we guessed.
actor HelperDiscovery {

    enum DiscoveryError: Error, LocalizedError {
        case noServiceFound
        case couldNotResolve
        case resolveTimedOut
        case resolveFailed(String)
        case missingLocalNetworkPermission

        var errorDescription: String? {
            switch self {
            case .noServiceFound:
                "No Location Simulator helper was found on this network."
            case .couldNotResolve:
                "Found the Mac helper but could not work out how to reach it."
            case .resolveTimedOut:
                // Reaching this after a successful browse almost always means the connection is
                // sitting behind the Local Network prompt, or that it was declined.
                "Found the Mac, but this iPhone could not connect to it. Allow Local Network access for Location Simulator in Settings > Privacy & Security > Local Network."
            case .resolveFailed(let detail):
                "Found the Mac but the connection failed: \(detail)"
            case .missingLocalNetworkPermission:
                "Location Simulator needs Local Network access. Enable it in Settings > Privacy & Security > Local Network."
            }
        }
    }

    private var browser: NWBrowser?

    /// Browses until a service appears or `timeout` elapses.
    func findHelper(timeout: TimeInterval = 8) async throws -> URL {
        let endpoint = try await browseForFirstService(timeout: timeout)
        return try await resolve(endpoint, timeout: timeout)
    }

    private func browseForFirstService(timeout: TimeInterval) async throws -> NWEndpoint {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false

        let browser = NWBrowser(
            for: .bonjour(type: "_locsim._tcp", domain: nil),
            using: parameters
        )
        self.browser = browser
        defer {
            browser.cancel()
            self.browser = nil
        }

        return try await withCheckedThrowingContinuation { continuation in
            let resumed = ResumeGuard()

            browser.browseResultsChangedHandler = { results, _ in
                guard let first = results.first else { return }
                guard resumed.claim() else { return }
                continuation.resume(returning: first.endpoint)
            }
            browser.stateUpdateHandler = { state in
                if case .failed(let error) = state, resumed.claim() {
                    continuation.resume(throwing: error)
                }
            }
            browser.start(queue: .global(qos: .userInitiated))

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if resumed.claim() {
                    continuation.resume(throwing: DiscoveryError.noServiceFound)
                }
            }
        }
    }

    /// Opens a connection purely to learn the resolved host and port, then closes it.
    private func resolve(_ endpoint: NWEndpoint, timeout: TimeInterval) async throws -> URL {
        let connection = NWConnection(to: endpoint, using: .tcp)
        defer { connection.cancel() }

        return try await withCheckedThrowingContinuation { continuation in
            let resumed = ResumeGuard()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let remote = connection.currentPath?.remoteEndpoint,
                          case .hostPort(let host, let port) = remote,
                          let url = Self.makeURL(host: host, port: port)
                    else {
                        if resumed.claim() { continuation.resume(throwing: DiscoveryError.couldNotResolve) }
                        return
                    }
                    if resumed.claim() { continuation.resume(returning: url) }
                case .failed(let error):
                    if resumed.claim() {
                        continuation.resume(throwing: DiscoveryError.resolveFailed(error.localizedDescription))
                    }
                case .waiting(let error):
                    // iOS parks the connection in .waiting while the Local Network prompt is
                    // unanswered or after it was declined, rather than failing outright.
                    if resumed.claim() {
                        continuation.resume(throwing: DiscoveryError.resolveFailed("waiting — \(error.localizedDescription)"))
                    }
                case .cancelled:
                    if resumed.claim() { continuation.resume(throwing: DiscoveryError.couldNotResolve) }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if resumed.claim() { continuation.resume(throwing: DiscoveryError.resolveTimedOut) }
            }
        }
    }

    /// Builds an `http://` URL from a resolved endpoint.
    ///
    /// IPv6 needs bracketing, and a link-local address carries a zone identifier (`%en0`) that
    /// must be percent-encoded — without this, link-local addresses produce a URL that silently
    /// fails to connect.
    nonisolated static func makeURL(host: NWEndpoint.Host, port: NWEndpoint.Port) -> URL? {
        let hostString: String
        switch host {
        case .ipv4(let address):
            hostString = "\(address)".components(separatedBy: "%").first ?? "\(address)"
        case .ipv6(let address):
            let raw = "\(address)"
            let parts = raw.components(separatedBy: "%")
            hostString = parts.count > 1
                ? "[\(parts[0])%25\(parts[1])]"
                : "[\(raw)]"
        case .name(let name, _):
            hostString = name
        @unknown default:
            return nil
        }
        return URL(string: "http://\(hostString):\(port.rawValue)")
    }
}

/// Ensures a continuation is resumed exactly once across several racing callbacks.
private final class ResumeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !used else { return false }
        used = true
        return true
    }
}
