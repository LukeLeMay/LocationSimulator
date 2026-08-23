import CoreLocation
import LocationSimulatorKit
import MapKit
import Observation
// SwiftUI is imported for MapCameraPosition, which lives at the MapKit/SwiftUI boundary.
// The Services layer stays free of any UI import.
import SwiftUI

/// All state and behaviour behind the main screen.
///
/// Views read from this and call into it; they never touch networking or persistence directly.
@Observable
@MainActor
final class LocationSimulatorViewModel {

    // MARK: - Connection

    private(set) var status: ConnectionStatus = .searching
    private(set) var helperURL: URL?
    private(set) var deviceName: String?
    var needsPairingCode: Bool { pairingStore.load() == nil }

    // MARK: - Map and selection

    var cameraPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            // Knoxville, purely as a first frame before the user does anything.
            center: CLLocationCoordinate2D(latitude: 35.9606, longitude: -83.9207),
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
        )
    )
    private(set) var selected: SelectedLocation?
    private(set) var visibleRegion: MKCoordinateRegion?

    // MARK: - Search

    var searchText: String = ""
    private(set) var searchResults: [PlaceSearchService.Result] = []
    private(set) var isSearching = false

    // MARK: - Saved

    private(set) var savedLocations: [SavedLocation] = []
    private(set) var saveError: String?

    // MARK: - Collaborators

    private let discovery = HelperDiscovery()
    private let pairingStore = PairingStore()
    private let savedStore = SavedLocationStore()
    private let search = PlaceSearchService()

    private var client: HelperClient? {
        guard let helperURL, let token = pairingStore.load() else { return nil }
        return HelperClient(baseURL: helperURL, token: token)
    }

    private var searchTask: Task<Void, Never>?
    private var describeTask: Task<Void, Never>?

    init() {
        savedLocations = savedStore.load()
    }

    // MARK: - Connecting

    /// Finds the Mac, then reports what it says.
    ///
    /// Discovery runs even without a pairing code, so the pairing screen can tell the user
    /// whether the Mac was found at all — "wrong code" and "helper isn't running" are very
    /// different problems and should not look the same.
    func connect() async {
        status = .searching
        do {
            let url = try await discovery.findHelper()
            helperURL = url
            log("Found helper at \(url.absoluteString)")
        } catch {
            helperURL = nil
            log("Discovery failed: \(error.localizedDescription)")
            status = .notFound
            return
        }

        guard pairingStore.load() != nil else {
            status = .needsPairing
            return
        }

        do {
            try await refreshStatus()
        } catch {
            log("Status request failed: \(error.localizedDescription)")
            status = .failed(error.localizedDescription)
        }
    }

    /// Visible with `devicectl device process launch --console`, which is how this app's
    /// connection behaviour is checked on real hardware.
    private func log(_ message: String) {
        print("LOCSIM-APP: \(message)")
    }

    /// Asks the Mac what it currently believes, and mirrors it exactly.
    func refreshStatus() async throws {
        guard let client else {
            status = .needsPairing
            return
        }
        let helperStatus = try await client.status()
        deviceName = helperStatus.deviceName

        // Trust the Mac's view over any local optimism: it is the only side that knows whether
        // the device actually confirmed a coordinate.
        if let simulated = helperStatus.simulatedLocation {
            status = .applied(coordinateText: simulated.displayString)
        } else {
            status = .connected(deviceName: helperStatus.deviceName)
        }
    }

    func savePairingCode(_ code: String) async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return }
        pairingStore.save(trimmed)
        await connect()
    }

    func forgetPairing() {
        pairingStore.clear()
        helperURL = nil
        status = .needsPairing
    }

    // MARK: - Commands

    func applySelectedLocation() async {
        guard let selected else { return }
        guard let client else {
            status = .needsPairing
            return
        }

        let coordinate: Coordinate
        do {
            coordinate = try Coordinate(
                latitude: selected.coordinate.latitude,
                longitude: selected.coordinate.longitude
            )
        } catch {
            status = .failed(error.localizedDescription)
            return
        }

        status = .applying
        do {
            try await client.setLocation(coordinate)
            // Only now — after the Mac confirmed the device applied it — does the UI claim
            // the location changed.
            status = .applied(coordinateText: selected.coordinateText)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func returnToRealLocation() async {
        guard let client else {
            status = .needsPairing
            return
        }
        status = .applying
        do {
            try await client.resetLocation()
            status = .stopped
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: - Selection

    func select(_ location: SelectedLocation, moveCamera: Bool = true) {
        selected = location
        if moveCamera {
            cameraPosition = .region(MKCoordinateRegion(
                center: location.coordinate,
                span: visibleRegion?.span ?? MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            ))
        }
        if location.title == nil {
            describe(location)
        }
    }

    func selectSearchResult(_ result: PlaceSearchService.Result) {
        select(SelectedLocation(
            coordinate: result.coordinate,
            title: result.title,
            subtitle: result.subtitle
        ))
        searchText = ""
        searchResults = []
    }

    func selectSaved(_ saved: SavedLocation) {
        select(SelectedLocation(coordinate: saved.coordinate, title: saved.name, subtitle: nil))
    }

    /// Drops a pin without moving the camera, so the map stays where the user put it.
    func dropPin(at coordinate: CLLocationCoordinate2D) {
        guard coordinate.isUsable else { return }
        select(SelectedLocation(coordinate: coordinate, title: nil, subtitle: nil), moveCamera: false)
    }

    func useMapCenter() {
        guard let center = visibleRegion?.center, center.isUsable else { return }
        dropPin(at: center)
    }

    func mapRegionChanged(_ region: MKCoordinateRegion) {
        visibleRegion = region
    }

    /// Reverse geocodes in the background so the panel can replace "Dropped Pin" with a name.
    private func describe(_ location: SelectedLocation) {
        describeTask?.cancel()
        let coordinate = location.coordinate
        describeTask = Task { [weak self] in
            guard let description = await self?.search.describe(coordinate) else { return }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, var current = self.selected else { return }
                // The user may have moved the pin while this was in flight; only apply the name
                // if it still describes what is selected.
                guard current.coordinate.latitude == coordinate.latitude,
                      current.coordinate.longitude == coordinate.longitude else { return }
                current.title = description.title
                current.subtitle = description.subtitle
                self.selected = current
            }
        }
    }

    // MARK: - Search

    func searchTextChanged() {
        searchTask?.cancel()
        let query = searchText

        guard query.trimmingCharacters(in: .whitespaces).count >= 2 else {
            searchResults = []
            isSearching = false
            return
        }

        searchTask = Task { [weak self] in
            // Debounce: MKLocalSearch is rate limited, and firing per keystroke wastes both
            // the quota and the user's battery.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }

            await MainActor.run { self.isSearching = true }
            let results = (try? await self.search.search(query, near: self.visibleRegion)) ?? []
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.searchResults = results
                self.isSearching = false
            }
        }
    }

    func clearSearch() {
        searchTask?.cancel()
        searchText = ""
        searchResults = []
        isSearching = false
    }

    // MARK: - Saved locations

    func saveCurrentSelection(named name: String) {
        guard let selected else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        savedLocations.append(SavedLocation(
            name: trimmed,
            latitude: selected.coordinate.latitude,
            longitude: selected.coordinate.longitude
        ))
        persistSaved()
    }

    func deleteSaved(at offsets: IndexSet) {
        savedLocations.remove(atOffsets: offsets)
        persistSaved()
    }

    private func persistSaved() {
        do {
            try savedStore.save(savedLocations)
            saveError = nil
        } catch {
            // Reload from disk so the list reflects what was actually kept, rather than showing
            // a place that was never written.
            savedLocations = savedStore.load()
            saveError = "Could not save: \(error.localizedDescription)"
        }
    }
}
