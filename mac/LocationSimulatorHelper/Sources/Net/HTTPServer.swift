import Foundation
import Network
import OSLog

/// A small HTTP/1.1 server over `Network.framework`, advertised on the local network by Bonjour.
///
/// Scope is intentionally narrow: it serves one control protocol to devices on the same LAN that
/// already hold a shared token. It binds to a system-assigned port and advertises itself so the
/// iPhone never needs to be told the Mac's address.
actor HTTPServer {

    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    private let logger = Logger(subsystem: "com.locsim.helper", category: "http")
    private var listener: NWListener?
    private var handler: Handler?
    private(set) var port: UInt16?

    enum ServerError: Error, LocalizedError {
        case alreadyRunning
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .alreadyRunning: "The server is already running."
            case .failed(let reason): reason
            }
        }
    }

    /// Starts listening and advertising.
    ///
    /// - Parameter serviceName: the Bonjour instance name the iPhone will show to the user.
    func start(serviceName: String, handler: @escaping Handler) async throws {
        guard listener == nil else { throw ServerError.alreadyRunning }
        self.handler = handler

        let parameters = NWParameters.tcp
        // Local network only. This service has no business being reachable off-link.
        parameters.acceptLocalOnly = false
        parameters.includePeerToPeer = false

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw ServerError.failed("Could not open a listening socket: \(error.localizedDescription)")
        }

        listener.service = NWListener.Service(
            name: serviceName,
            type: "_locsim._tcp",
            domain: nil
        )

        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            Task { await self.accept(connection) }
        }

        self.listener = listener

        // Bridge NWListener's callback-based readiness into async, so callers can await a
        // server that is genuinely accepting connections rather than one merely told to start.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard !resumed else { return }
                    resumed = true
                    let assignedPort = listener.port?.rawValue
                    Task { await self?.setPort(assignedPort) }
                    continuation.resume()
                case .failed(let error):
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: ServerError.failed(error.localizedDescription))
                case .cancelled:
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: ServerError.failed("The listener was cancelled before it became ready."))
                default:
                    break
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
        }

        logger.notice("Listening on port \(self.port ?? 0, privacy: .public) as \"\(serviceName, privacy: .public)\"")
    }

    private func setPort(_ value: UInt16?) {
        port = value
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = nil
        handler = nil
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        Task { await serve(connection) }
    }

    private func serve(_ connection: NWConnection) async {
        defer { connection.cancel() }

        var buffer = Data()
        while true {
            do {
                if let request = try HTTPRequestParser.parse(buffer) {
                    let response = await (handler?(request) ?? .empty(status: 503, reason: "Service Unavailable"))
                    await send(response.serialized(), on: connection)
                    return
                }
            } catch let error as HTTPParseError {
                let response: HTTPResponse
                if case .bodyTooLarge = error {
                    response = .empty(status: 413, reason: "Payload Too Large")
                } else {
                    response = .empty(status: 400, reason: "Bad Request")
                }
                await send(response.serialized(), on: connection)
                return
            } catch {
                return
            }

            guard let chunk = await receive(on: connection), !chunk.isEmpty else {
                return  // peer closed before sending a complete request
            }
            buffer.append(chunk)
        }
    }

    private func receive(on connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { data, _, isComplete, _ in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(returning: isComplete ? nil : Data())
                }
            }
        }
    }

    private func send(_ data: Data, on connection: NWConnection) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
    }
}
