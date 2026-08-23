import CoreLocation
import Foundation

/// A place the user has chosen on the map, with whatever human-readable name we know for it.
///
/// The name is optional on purpose: a dropped pin has coordinates long before reverse geocoding
/// returns, and the UI should show the coordinates immediately rather than wait.
struct SelectedLocation: Equatable, Identifiable {
    let id = UUID()
    var coordinate: CLLocationCoordinate2D
    var title: String?
    var subtitle: String?

    var coordinateText: String {
        String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
    }

    /// What the "Selected Location" panel shows as its heading.
    var displayTitle: String {
        title ?? "Dropped Pin"
    }

    static func == (lhs: SelectedLocation, rhs: SelectedLocation) -> Bool {
        lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.title == rhs.title
    }
}

extension CLLocationCoordinate2D {
    var isUsable: Bool {
        CLLocationCoordinate2DIsValid(self) && !(latitude == 0 && longitude == 0)
    }
}
