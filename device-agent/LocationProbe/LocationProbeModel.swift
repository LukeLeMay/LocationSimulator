import CoreLocation
import Observation

/// Reports, verbatim, whatever Core Location hands this app.
///
/// This exists to answer one question during Phase 1: does a location applied by the
/// XCUITest agent actually reach an ordinary app's `CLLocationManager`? It deliberately
/// does no smoothing, filtering, or caching, and it surfaces
/// `CLLocation.sourceInformation.isSimulatedBySoftware` rather than hiding it.
@Observable
@MainActor
final class LocationProbeModel: NSObject, CLLocationManagerDelegate {

    enum Status: Equatable {
        case idle
        case waitingForAuthorization
        case denied
        case updating
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var latestFix: Fix?

    struct Fix: Equatable {
        let latitude: CLLocationDegrees
        let longitude: CLLocationDegrees
        let horizontalAccuracy: CLLocationAccuracy
        let timestamp: Date
        /// True when Core Location itself reports this fix as software-simulated.
        /// Surfaced in the UI on purpose: this tool is a developer utility, not a spoofer.
        let isSimulatedBySoftware: Bool
    }

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            status = .waitingForAuthorization
            manager.requestWhenInUseAuthorization()
        case .restricted, .denied:
            status = .denied
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdates()
        @unknown default:
            status = .failed("Unknown authorization status.")
        }
    }

    private func beginUpdates() {
        status = .updating
        manager.startUpdatingLocation()
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let authorization = manager.authorizationStatus
        Task { @MainActor in
            switch authorization {
            case .authorizedWhenInUse, .authorizedAlways:
                self.beginUpdates()
            case .restricted, .denied:
                self.status = .denied
            case .notDetermined:
                self.status = .waitingForAuthorization
            @unknown default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let fix = Fix(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            horizontalAccuracy: location.horizontalAccuracy,
            timestamp: location.timestamp,
            isSimulatedBySoftware: location.sourceInformation?.isSimulatedBySoftware ?? false
        )
        // Written to stdout so the fix can be read back with
        // `devicectl device process launch --console` — i.e. with no XCUITest session
        // attached, which is what makes it a trustworthy persistence check.
        print("PROBE FIX lat=\(fix.latitude) lon=\(fix.longitude) simulated=\(fix.isSimulatedBySoftware)")
        Task { @MainActor in
            self.latestFix = fix
            self.status = .updating
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.status = .failed(message)
        }
    }
}
