import Foundation

/// A WGS-84 coordinate, validated at construction.
///
/// Deliberately independent of Core Location so the Mac helper can use it without importing
/// CoreLocation, and so invalid values are rejected at the protocol boundary rather than deep
/// inside device-control code.
public struct Coordinate: Codable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public enum ValidationError: Error, LocalizedError, Equatable {
        case latitudeOutOfRange(Double)
        case longitudeOutOfRange(Double)
        case notFinite

        public var errorDescription: String? {
            switch self {
            case .latitudeOutOfRange(let value):
                "Latitude \(value) is outside the valid range −90…90."
            case .longitudeOutOfRange(let value):
                "Longitude \(value) is outside the valid range −180…180."
            case .notFinite:
                "Coordinates must be finite numbers."
            }
        }
    }

    public init(latitude: Double, longitude: Double) throws {
        guard latitude.isFinite, longitude.isFinite else {
            throw ValidationError.notFinite
        }
        guard (-90...90).contains(latitude) else {
            throw ValidationError.latitudeOutOfRange(latitude)
        }
        guard (-180...180).contains(longitude) else {
            throw ValidationError.longitudeOutOfRange(longitude)
        }
        self.latitude = latitude
        self.longitude = longitude
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            latitude: container.decode(Double.self, forKey: .latitude),
            longitude: container.decode(Double.self, forKey: .longitude)
        )
    }

    /// Six decimal places is ~11 cm — beyond any meaningful precision here, and it keeps
    /// log output readable.
    public var displayString: String {
        String(format: "%.6f, %.6f", latitude, longitude)
    }
}
