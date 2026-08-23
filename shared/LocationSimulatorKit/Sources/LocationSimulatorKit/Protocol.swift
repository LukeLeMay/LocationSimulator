import Foundation

/// Constants describing how the iPhone finds and talks to the Mac helper.
public enum LocationSimulatorService {
    /// Bonjour service type advertised by the Mac helper on the local network.
    public static let bonjourType = "_locsim._tcp"

    /// Sent as `Authorization: Bearer <token>`. The helper rejects anything else, so the
    /// service is never usable by another machine that merely finds it via Bonjour.
    public static let authorizationHeader = "Authorization"

    /// Bumped when the wire format changes incompatibly; the helper refuses mismatches
    /// rather than guessing.
    public static let protocolVersion = 1
    public static let protocolVersionHeader = "X-LocSim-Protocol"
}

// MARK: - Control app → Mac helper

public struct SetLocationRequest: Codable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(coordinate: Coordinate) {
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }

    public func validatedCoordinate() throws -> Coordinate {
        try Coordinate(latitude: latitude, longitude: longitude)
    }
}

public struct CommandResponse: Codable, Sendable {
    public let success: Bool
    public let status: String
    /// Present only on failure, and written for a person to read rather than a machine to parse.
    public let error: String?

    public init(success: Bool, status: String, error: String? = nil) {
        self.success = success
        self.status = status
        self.error = error
    }
}

// MARK: - Status

/// What the helper knows about the device and the session, so the control app can show an
/// honest connection state instead of guessing.
public struct HelperStatus: Codable, Sendable {
    public let helperVersion: String
    public let deviceName: String?
    public let deviceConnected: Bool
    public let developerModeEnabled: Bool?
    public let sessionActive: Bool
    /// Non-nil only when the device has actually confirmed the coordinate is applied.
    public let simulatedLocation: Coordinate?
    public let lastError: String?

    public init(
        helperVersion: String,
        deviceName: String?,
        deviceConnected: Bool,
        developerModeEnabled: Bool?,
        sessionActive: Bool,
        simulatedLocation: Coordinate?,
        lastError: String?
    ) {
        self.helperVersion = helperVersion
        self.deviceName = deviceName
        self.deviceConnected = deviceConnected
        self.developerModeEnabled = developerModeEnabled
        self.sessionActive = sessionActive
        self.simulatedLocation = simulatedLocation
        self.lastError = lastError
    }
}
