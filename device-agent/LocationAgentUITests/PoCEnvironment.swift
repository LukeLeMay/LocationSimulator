import CoreLocation
import Foundation

/// Reads the parameters the Mac side passes into the test runner process.
///
/// `xcodebuild` forwards any variable prefixed with `TEST_RUNNER_` into the UI-test
/// runner's environment with the prefix stripped (documented in `man xcodebuild`).
/// So `TEST_RUNNER_LOCSIM_LAT=35.9606` arrives here as `LOCSIM_LAT`.
enum PoCEnvironment {

    enum ConfigurationError: Error, CustomStringConvertible {
        case missing(String)
        case malformed(String, String)

        var description: String {
            switch self {
            case .missing(let key):
                "Required environment variable TEST_RUNNER_\(key) was not provided."
            case .malformed(let key, let value):
                "TEST_RUNNER_\(key) could not be parsed from \"\(value)\"."
            }
        }
    }

    private static func raw(_ key: String) -> String? {
        guard let value = ProcessInfo.processInfo.environment[key],
              !value.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        return value.trimmingCharacters(in: .whitespaces)
    }

    static func double(_ key: String) throws -> Double {
        guard let value = raw(key) else { throw ConfigurationError.missing(key) }
        guard let parsed = Double(value) else { throw ConfigurationError.malformed(key, value) }
        return parsed
    }

    static func double(_ key: String, default fallback: Double) throws -> Double {
        guard let value = raw(key) else { return fallback }
        guard let parsed = Double(value) else { throw ConfigurationError.malformed(key, value) }
        return parsed
    }

    static func flag(_ key: String, default fallback: Bool) -> Bool {
        guard let value = raw(key)?.lowercased() else { return fallback }
        return ["1", "true", "yes", "y"].contains(value)
    }

    /// Parses `"35.9606,-83.9207;36.1627,-86.7816"` into coordinates.
    static func waypoints(_ key: String) throws -> [CLLocationCoordinate2D] {
        guard let value = raw(key) else { throw ConfigurationError.missing(key) }
        return try value.split(separator: ";").map { pair in
            let parts = pair.split(separator: ",")
            guard parts.count == 2,
                  let latitude = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                  let longitude = Double(parts[1].trimmingCharacters(in: .whitespaces)),
                  CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
            else {
                throw ConfigurationError.malformed(key, String(pair))
            }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }
}
