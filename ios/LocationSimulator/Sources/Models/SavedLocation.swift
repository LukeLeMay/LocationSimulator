import CoreLocation
import Foundation

/// A place the user named and kept.
struct SavedLocation: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var latitude: Double
    var longitude: Double

    init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var coordinateText: String {
        String(format: "%.4f, %.4f", latitude, longitude)
    }
}

/// Persists saved locations to disk as JSON.
///
/// A file rather than UserDefaults because this is user-authored content that will grow, and a
/// readable file is easy to inspect or back up.
struct SavedLocationStore {

    private let fileURL: URL

    init(filename: String = "saved-locations.json") {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent(filename)
    }

    func load() -> [SavedLocation] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([SavedLocation].self, from: data)) ?? []
    }

    /// Failures are surfaced to the caller rather than swallowed — losing a saved place silently
    /// would be worse than saying so.
    func save(_ locations: [SavedLocation]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(locations)
        try data.write(to: fileURL, options: .atomic)
    }
}
