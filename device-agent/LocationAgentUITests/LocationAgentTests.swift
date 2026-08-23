import CoreLocation
import Foundation
import LocationSimulatorKit
import XCTest

/// The production agent: a UI-test session that stays alive and applies whatever location the
/// Mac helper asks for.
///
/// It exists because of the constraint established in Phase 0/1 — `XCUIDevice.location` only
/// works inside a live XCTest session, and the simulated location is torn down the moment that
/// session ends. Rather than restart a session per change (10–20 s each), the helper starts this
/// once and feeds it coordinates. Phase 1 measured that the runner keeps executing while other
/// apps hold the foreground, which is what makes that viable.
///
/// Commands arrive as a file the Mac writes into this app's own container, and results go back
/// on stdout. See `AgentChannel` for why this is not HTTP.
@MainActor
final class LocationAgentTests: XCTestCase {

    private var commandFileURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false

        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw AgentError.noDocumentsDirectory
        }
        commandFileURL = documents.appendingPathComponent(AgentChannel.commandFileName)
    }

    /// Runs until the Mac helper terminates the process. That termination is also what ends the
    /// simulation, which is why stopping is inherently reliable.
    func testRunAgent() async throws {
        // Discard any command left over from a previous session, so an old coordinate is never
        // silently re-applied when a new session starts.
        try? FileManager.default.removeItem(at: commandFileURL)

        report("\(AgentChannel.readyMarker) watching \(commandFileURL.lastPathComponent)")

        var lastAppliedSequence = -1

        while true {
            if let command = readCommand(), command.sequence != lastAppliedSequence {
                let outcome = apply(command)
                report(AgentChannel.ackLine(
                    sequence: command.sequence,
                    applied: outcome.applied,
                    detail: outcome.detail
                ))
                lastAppliedSequence = command.sequence
            }
            try await Task.sleep(for: .seconds(AgentChannel.pollInterval))
        }
    }

    // MARK: - Reading commands

    /// Returns the pending command, or nil when there is nothing new or the file is mid-write.
    ///
    /// A partially written file simply fails to decode; returning nil and retrying on the next
    /// tick is correct, because the helper rewrites the whole file for every change.
    private func readCommand() -> AgentCommand? {
        guard let data = try? Data(contentsOf: commandFileURL) else { return nil }
        return try? JSONDecoder().decode(AgentCommand.self, from: data)
    }

    // MARK: - Applying

    private func apply(_ command: AgentCommand) -> (applied: Bool, detail: String?) {
        if command.isStopInstruction {
            XCUIDevice.shared.location = nil
            return (true, "cleared")
        }

        guard let latitude = command.latitude, let longitude = command.longitude else {
            return (false, "incomplete-coordinate")
        }

        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(coordinate) else {
            return (false, "invalid-coordinate")
        }

        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(latitude: latitude, longitude: longitude)
        )
        return (true, "\(latitude),\(longitude)")
    }

    // MARK: - Reporting

    /// The Mac helper parses these lines out of xcodebuild's output. This is the agent's only
    /// channel back to the Mac.
    private func report(_ message: String) {
        print("\(AgentChannel.logPrefix)\(message)")
    }

    private enum AgentError: Error, LocalizedError {
        case noDocumentsDirectory

        var errorDescription: String? {
            "The agent could not locate its Documents directory."
        }
    }
}
