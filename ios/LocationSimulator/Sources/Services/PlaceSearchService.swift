import CoreLocation
import MapKit

/// Natural-language place search backed by MapKit.
///
/// `MKLocalSearch` handles cities, addresses, landmarks and plain queries alike, so there is one
/// code path rather than a guess about what the user typed.
struct PlaceSearchService {

    struct Result: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let subtitle: String?
        let coordinate: CLLocationCoordinate2D

        static func == (lhs: Result, rhs: Result) -> Bool {
            lhs.title == rhs.title
                && lhs.subtitle == rhs.subtitle
                && lhs.coordinate.latitude == rhs.coordinate.latitude
                && lhs.coordinate.longitude == rhs.coordinate.longitude
        }
    }

    /// Searches, biased toward `region` so "Springfield" prefers the one you are looking at.
    func search(_ query: String, near region: MKCoordinateRegion?) async throws -> [Result] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        if let region { request.region = region }

        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.compactMap { item in
            guard let coordinate = item.placemark.location?.coordinate, coordinate.isUsable else {
                return nil
            }
            return Result(
                title: item.name ?? item.placemark.title ?? "Unnamed place",
                subtitle: Self.subtitle(for: item.placemark),
                coordinate: coordinate
            )
        }
    }

    /// Reverse geocodes a dropped pin so the panel can show a name instead of only numbers.
    func describe(_ coordinate: CLLocationCoordinate2D) async -> (title: String, subtitle: String?)? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else {
            return nil
        }
        let title = placemark.locality
            ?? placemark.name
            ?? placemark.administrativeArea
            ?? "Dropped Pin"
        return (title, Self.subtitle(for: placemark))
    }

    /// "Knoxville, Tennessee" reads better than a full postal address in a one-line subtitle.
    private static func subtitle(for placemark: CLPlacemark) -> String? {
        let parts = [placemark.locality, placemark.administrativeArea, placemark.country]
            .compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        return parts.prefix(2).joined(separator: ", ")
    }
}
