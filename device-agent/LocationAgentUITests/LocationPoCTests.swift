import CoreLocation
import XCTest

/// Phase 1 proof of concept.
///
/// These tests exist to answer four empirical questions that Apple's documentation does
/// not state outright, and that determine the whole architecture:
///
///   1. Does `XCUIDevice.location` apply a simulated fix to a *physical* iPhone at all?
///   2. Does that fix reach an ordinary app's `CLLocationManager`?
///   3. Does the fix survive the end of the test process, or is it torn down with the session?
///   4. Can the coordinate be changed repeatedly inside one session (i.e. is movement possible)?
///
/// Nothing here conceals that the location is simulated: the probe app displays
/// `isSimulatedBySoftware` exactly as Core Location reports it.
@MainActor
final class LocationPoCTests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Q1, Q2, Q3

    /// Applies one coordinate, verifies the probe app receives it, then holds the session
    /// open so the device can be inspected by hand.
    ///
    /// Set `TEST_RUNNER_LOCSIM_CLEAR_ON_EXIT=1` to clear the location before the test ends;
    /// leave it at 0 to observe what happens when a session simply terminates. Comparing the
    /// two runs is what answers question 3.
    func testApplyLocationAndHold() throws {
        let latitude = try PoCEnvironment.double("LOCSIM_LAT")
        let longitude = try PoCEnvironment.double("LOCSIM_LON")
        let holdSeconds = try PoCEnvironment.double("LOCSIM_HOLD_SECONDS", default: 30)
        let clearOnExit = PoCEnvironment.flag("LOCSIM_CLEAR_ON_EXIT", default: false)
        let launchProbe = PoCEnvironment.flag("LOCSIM_LAUNCH_PROBE", default: true)

        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        XCTAssertTrue(CLLocationCoordinate2DIsValid(coordinate), "Coordinate \(latitude),\(longitude) is not valid.")

        apply(coordinate)

        if launchProbe {
            let probe = XCUIApplication()
            probe.launch()
            // The probe requests When-In-Use permission on first run. Accept it if shown so an
            // unattended run still produces a Core Location reading.
            acceptLocationPermissionIfPresented()
            verifyProbeReports(coordinate, in: probe)
        }

        report("HOLDING for \(holdSeconds)s — inspect the device now.")
        hold(for: holdSeconds)

        if clearOnExit {
            clearSimulatedLocation()
            report("Cleared before exit. Holding 5s so the change is observable.")
            hold(for: 5)
        } else {
            report("Exiting WITHOUT clearing, to observe whether the fix outlives the session.")
        }
    }

    /// The reset path on its own: attach a session purely to hand the device back to Core Location.
    func testClearSimulatedLocation() throws {
        let holdSeconds = try PoCEnvironment.double("LOCSIM_HOLD_SECONDS", default: 10)
        clearSimulatedLocation()
        hold(for: holdSeconds)
    }

    // MARK: - Q4

    /// Steps through a list of coordinates inside a single session.
    ///
    /// If this works, Phase 5 route simulation is just this loop fed by interpolated waypoints,
    /// and no new device mechanism is required.
    func testMoveThroughWaypoints() throws {
        let waypoints = try PoCEnvironment.waypoints("LOCSIM_WAYPOINTS")
        let stepSeconds = try PoCEnvironment.double("LOCSIM_STEP_SECONDS", default: 3)
        try XCTSkipIf(waypoints.count < 2, "Provide at least two waypoints to test movement.")

        var probe: XCUIApplication?
        if PoCEnvironment.flag("LOCSIM_LAUNCH_PROBE", default: true) {
            let app = XCUIApplication()
            app.launch()
            acceptLocationPermissionIfPresented()
            probe = app
        }

        for (index, coordinate) in waypoints.enumerated() {
            apply(coordinate, label: "waypoint \(index + 1)/\(waypoints.count)")
            if let probe {
                verifyProbeReports(coordinate, in: probe, timeout: max(stepSeconds, 15))
            }
            hold(for: stepSeconds)
        }

        report("Finished \(waypoints.count) waypoints.")
    }

    // MARK: - Background longevity

    /// Heartbeats for a fixed duration, re-applying a location on every beat.
    ///
    /// The question this answers: does the XCUITest runner keep executing once some *other* app
    /// takes the foreground? If it does, the Mac helper can keep one session alive and push new
    /// coordinates into it instantly. If the runner is suspended, every location change costs a
    /// full session restart instead.
    ///
    /// Steal the foreground mid-run with:
    ///   xcrun devicectl device process launch --device <udid> <probe-bundle-id>
    func testBackgroundLongevity() throws {
        let latitude = try PoCEnvironment.double("LOCSIM_LAT", default: 39.7392)
        let longitude = try PoCEnvironment.double("LOCSIM_LON", default: -104.9903)
        let beats = Int(try PoCEnvironment.double("LOCSIM_BEATS", default: 30))
        let interval = try PoCEnvironment.double("LOCSIM_BEAT_SECONDS", default: 2)

        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let started = Date()

        for beat in 1...beats {
            XCUIDevice.shared.location = XCUILocation(
                location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            )
            let elapsed = Int(Date().timeIntervalSince(started))
            report("BEAT \(beat)/\(beats) at t+\(elapsed)s — still executing")
            hold(for: interval)
        }

        report("Survived \(beats) beats over \(Int(Date().timeIntervalSince(started)))s.")
    }

    // MARK: - Applying and clearing

    private func apply(_ coordinate: CLLocationCoordinate2D, label: String = "location") {
        XCTContext.runActivity(named: "Apply \(label): \(coordinate.latitude), \(coordinate.longitude)") { _ in
            XCUIDevice.shared.location = XCUILocation(
                location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            )
            report("APPLIED \(coordinate.latitude),\(coordinate.longitude)")
        }
    }

    private func clearSimulatedLocation() {
        XCTContext.runActivity(named: "Clear simulated location") { _ in
            // Assigning nil is the documented way to express "no location is being simulated":
            // XCUIDevice.location is declared nullable and reads "the location currently being
            // simulated by the device, if any".
            XCUIDevice.shared.location = nil
            report("CLEARED simulated location")
        }
    }

    // MARK: - Verification

    /// Reads the coordinate back out of the probe app's UI.
    ///
    /// This is the part that actually proves the mechanism: the API accepting an assignment
    /// says nothing on its own, but the app under test displaying the coordinate means Core
    /// Location genuinely delivered the simulated fix to a normal process.
    private func verifyProbeReports(
        _ expected: CLLocationCoordinate2D,
        in app: XCUIApplication,
        timeout: Double = 20
    ) {
        let tolerance = 0.001 // ~110 m, generous enough for display rounding and drift.
        let deadline = Date().addingTimeInterval(timeout)
        var lastSeen = "nothing"

        while Date() < deadline {
            let latitudeText = app.staticTexts["probe.latitude"]
            let longitudeText = app.staticTexts["probe.longitude"]

            if latitudeText.exists, longitudeText.exists,
               let latitude = Double(latitudeText.label),
               let longitude = Double(longitudeText.label) {
                lastSeen = "\(latitude),\(longitude)"
                if abs(latitude - expected.latitude) < tolerance,
                   abs(longitude - expected.longitude) < tolerance {
                    report("VERIFIED probe app reports \(lastSeen)")
                    return
                }
            }
            hold(for: 1)
        }

        XCTFail("Probe app never reported the simulated coordinate. Expected ~"
                + "\(expected.latitude),\(expected.longitude) but last saw \(lastSeen).")
    }

    // MARK: - Helpers

    /// Keeps the UI-test session alive without blocking the main thread.
    ///
    /// An inverted expectation is never fulfilled, so `wait` always runs the full timeout and
    /// the runloop keeps turning — which matters, because the simulated location only exists
    /// for as long as this session does.
    private func hold(for seconds: Double) {
        guard seconds > 0 else { return }
        let idle = expectation(description: "hold-\(seconds)")
        idle.isInverted = true
        wait(for: [idle], timeout: seconds)
    }

    private func acceptLocationPermissionIfPresented() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
            report("Accepted the location permission prompt.")
        }
    }

    /// Prefixed so the Mac helper can pick these lines out of xcodebuild's output later.
    private func report(_ message: String) {
        print("LOCSIM: \(message)")
    }
}
