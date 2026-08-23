import Foundation
import LocationSimulatorKit
import OSLog

/// Owns the long-running `xcodebuild` UI-test session that holds a simulated location in place.
///
/// This is the heart of the device-control side, and the reason it exists is a hard constraint
/// found in Phase 1: `XCUIDevice.location` only works inside a live XCTest session, and the
/// simulated location is torn down the instant that session ends. So the helper cannot fire and
/// forget — it must keep a process alive for as long as simulation should last.
///
/// The upside of that constraint is that stopping is inherently safe: terminating this process
/// (or crashing, or losing power) returns the phone to its real location on its own.
actor SimulationSessionController {

    enum State: Equatable, Sendable {
        case idle
        case starting
        case running
        case stopping
        case failed(String)
    }

    struct Configuration: Sendable {
        let projectPath: String
        let scheme: String
        let derivedDataPath: String
        let deviceUDID: String
        /// Where the on-device agent should poll for the desired location.
        /// Bundle identifier of the generated XCTRunner app, read from the built product
        /// rather than assumed, since it derives from the user's own bundle prefix.
        let runnerBundleID: String
    }

    private let logger = Logger(subsystem: "com.locsim.helper", category: "session")
    private var process: Process?
    private(set) var state: State = .idle

    /// Emitted for the helper's log view. Kept small on purpose — this is an operator aid,
    /// not a transcript of xcodebuild.
    private var logSink: (@Sendable (String) -> Void)?
    private var stateSink: (@Sendable (State) -> Void)?
    private var ackSink: (@Sendable (Int, Bool, String?) -> Void)?
    private var configuration: Configuration?

    func setSinks(
        log: @escaping @Sendable (String) -> Void,
        state: @escaping @Sendable (State) -> Void,
        acknowledgement: @escaping @Sendable (Int, Bool, String?) -> Void
    ) {
        self.logSink = log
        self.stateSink = state
        self.ackSink = acknowledgement
    }

    var isRunning: Bool {
        process?.isRunning ?? false
    }

    // MARK: - Lifecycle

    func start(_ configuration: Configuration) throws {
        guard !isRunning else { return }
        transition(to: .starting)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [
            "xcodebuild", "test-without-building",
            "-project", configuration.projectPath,
            "-scheme", configuration.scheme,
            "-destination", "platform=iOS,id=\(configuration.deviceUDID)",
            "-derivedDataPath", configuration.derivedDataPath,
            "-only-testing:LocationAgentUITests/LocationAgentTests/testRunAgent",
            // The agent idles between polls, which would otherwise trip XCTest's default
            // 600-second per-test allowance and kill the session.
            "-test-timeouts-enabled", "NO",
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let lineBuffer = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            for line in lineBuffer.consume(data) {
                Task { await self?.handleOutputLine(line) }
            }
        }

        process.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { await self?.handleTermination(status: finished.terminationStatus) }
        }

        do {
            try process.run()
        } catch {
            transition(to: .failed("Could not launch xcodebuild: \(error.localizedDescription)"))
            throw error
        }

        self.process = process
        self.configuration = configuration
        logger.notice("Session starting for device \(configuration.deviceUDID, privacy: .public)")
    }

    /// Ends the session, which is what actually returns the phone to its real location.
    func stop() {
        guard let process, process.isRunning else {
            transition(to: .idle)
            return
        }
        transition(to: .stopping)
        // SIGINT rather than SIGKILL so xcodebuild can tear the test session down cleanly.
        process.interrupt()
    }

    // MARK: - Sending commands

    /// Writes an instruction into the agent's app container.
    ///
    /// `devicectl device copy to` is the supported way to place a file in a development app's
    /// data container, and it needs no permission on the device — unlike the local network,
    /// which an XCTest runner app cannot reliably get access to.
    func pushCommand(_ command: AgentCommand) async throws {
        guard let configuration else { throw SessionError.notRunning }

        let payload = try JSONEncoder().encode(command)
        let stagingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("locsim-command-\(command.sequence).json")
        try payload.write(to: stagingURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        let result = try await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: [
                "devicectl", "device", "copy", "to",
                "--device", configuration.deviceUDID,
                "--domain-type", "appDataContainer",
                "--domain-identifier", configuration.runnerBundleID,
                "--source", stagingURL.path,
                "--destination", "Documents/\(AgentChannel.commandFileName)",
                "--quiet",
            ]
        )

        guard result.terminationStatus == 0 else {
            throw SessionError.commandDeliveryFailed(
                result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    enum SessionError: Error, LocalizedError {
        case notRunning
        case commandDeliveryFailed(String)

        var errorDescription: String? {
            switch self {
            case .notRunning:
                "No device session is running."
            case .commandDeliveryFailed(let detail):
                "Could not deliver the location to the iPhone: \(detail)"
            }
        }
    }

    // MARK: - Output handling

    private func handleOutputLine(_ line: String) {
        guard let range = line.range(of: AgentChannel.logPrefix) else { return }
        let message = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)

        if message.hasPrefix(AgentChannel.readyMarker) {
            transition(to: .running)
        }
        if let ack = AgentChannel.parseAck(message) {
            ackSink?(ack.sequence, ack.applied, ack.detail)
        }
        logSink?(message)
    }

    private func handleTermination(status: Int32) {
        process = nil
        configuration = nil
        switch state {
        case .stopping:
            transition(to: .idle)
        default:
            // An unexpected exit is worth surfacing, but it is not dangerous: the phone has
            // already returned to its real location by the time we get here.
            transition(to: status == 0
                ? .idle
                : .failed("The device session ended unexpectedly (exit \(status))."))
        }
    }

    private func transition(to newState: State) {
        guard state != newState else { return }
        state = newState
        stateSink?(newState)
    }

    /// Splits a byte stream into whole lines across chunk boundaries.
    private final class LineBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var pending = Data()

        func consume(_ data: Data) -> [String] {
            lock.lock(); defer { lock.unlock() }
            pending.append(data)
            var lines: [String] = []
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let lineData = pending[pending.startIndex..<newline]
                lines.append(String(decoding: lineData, as: UTF8.self))
                pending = Data(pending[pending.index(after: newline)...])
            }
            return lines
        }
    }
}
