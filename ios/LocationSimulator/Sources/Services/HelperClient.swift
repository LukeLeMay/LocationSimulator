import Foundation
import LocationSimulatorKit

/// Talks to the Mac helper's HTTP API.
///
/// Every response is decoded into the shared protocol types, so a change on the Mac side that
/// this app has not caught up with fails at compile time rather than at runtime.
struct HelperClient {

    let baseURL: URL
    let token: String

    enum ClientError: Error, LocalizedError {
        case unauthorized
        case helperReported(String)
        case unreachable(String)
        case malformedResponse

        var errorDescription: String? {
            switch self {
            case .unauthorized:
                "The Mac rejected this iPhone's pairing code. Check the code in the helper's menu bar."
            case .helperReported(let message):
                message
            case .unreachable(let detail):
                "Could not reach the Mac helper: \(detail)"
            case .malformedResponse:
                "The Mac helper sent a response this app could not read."
            }
        }
    }

    private var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        // Generous, because the very first request of a session may wait on the agent starting
        // up on the device.
        configuration.timeoutIntervalForRequest = 150
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    // MARK: - Endpoints

    func status() async throws -> HelperStatus {
        try await send(path: "/status", method: "GET", body: Optional<SetLocationRequest>.none)
    }

    /// Applies a location. Returns only once the Mac has confirmed the device did it.
    @discardableResult
    func setLocation(_ coordinate: Coordinate) async throws -> CommandResponse {
        let response: CommandResponse = try await send(
            path: "/location",
            method: "POST",
            body: SetLocationRequest(coordinate: coordinate)
        )
        guard response.success else {
            throw ClientError.helperReported(response.error ?? response.status)
        }
        return response
    }

    @discardableResult
    func resetLocation() async throws -> CommandResponse {
        let response: CommandResponse = try await send(
            path: "/location/reset",
            method: "POST",
            body: EmptyBody()
        )
        guard response.success else {
            throw ClientError.helperReported(response.error ?? response.status)
        }
        return response
    }

    // MARK: - Transport

    private struct EmptyBody: Encodable {}

    private func send<Body: Encodable, Response: Decodable>(
        path: String,
        method: String,
        body: Body?
    ) async throws -> Response {
        var request = URLRequest(url: baseURL.appendingPathComponent(path.dropFirst().description))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(
            String(LocationSimulatorService.protocolVersion),
            forHTTPHeaderField: LocationSimulatorService.protocolVersionHeader
        )
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ClientError.unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ClientError.malformedResponse
        }
        if http.statusCode == 401 {
            throw ClientError.unauthorized
        }

        // The helper returns a readable explanation with its error statuses; prefer that over a
        // bare status code, which would tell the user nothing actionable.
        if !(200..<300).contains(http.statusCode) {
            if let failure = try? JSONDecoder().decode(CommandResponse.self, from: data) {
                throw ClientError.helperReported(failure.error ?? failure.status)
            }
            throw ClientError.helperReported("The Mac helper returned HTTP \(http.statusCode).")
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw ClientError.malformedResponse
        }
    }
}
