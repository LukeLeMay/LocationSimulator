import Foundation
import LocationSimulatorKit
import Observation
import OSLog

/// Orchestrates everything the helper does, and is the only place the pieces know about
/// each other: device inventory, the long-running session, the HTTP service, and the state
/// the control app sees.
///
/// UI code observes this; it never talks to a process or a socket directly.
@Observable
@MainActor
final class HelperCoordinator {

    // MARK: - Observable state

    private(set) var devices: [DiscoveredDevice] = []
    private(set) var selectedDeviceID: String? {
        didSet { UserDefaults.standard.set(selectedDeviceID, forKey: Self.selectedDeviceKey) }
    }
    private(set) var sessionState: SimulationSessionController.State = .idle
    private(set) var serverPort: UInt16?
    private(set) var pairingToken: String?
    private(set) var logLines: [LogLine] = []
    private(set) var lastError: String?
    private(set) var confirmedLocation: SimulationTarget.TargetCoordinate?

    /// Guards the automatic restart below, so a device that cannot host a session (unplugged,
    /// locked, Developer Mode off) does not cause an endless relaunch loop.
    private var restartAttempts = 0
    private var isShuttingDown = false
    /// Held while a device session is live. See `holdSystemAwake()`.
    private var activityAssertion: NSObjectProtocol?
    /// Result of the last active reachability probe; nil until one has run.
    private(set) var selectedDeviceReachable: Bool?
    private static let maxRestartAttempts = 3

    struct LogLine: Identifiable {
        let id = UUID()
        let timestamp: Date
        let message: String
    }

    var selectedDevice: DiscoveredDevice? {
        devices.first { $0.id == selectedDeviceID } ?? devices.first
    }

    // MARK: - Collaborators

    private static let selectedDeviceKey = "selectedDeviceID"
    private let logger = Logger(subsystem: "com.locsim.helper", category: "coordinator")
    private let inventory = DeviceInventory()
    private let locator = AgentProjectLocator()
    private let tokenStore = TokenStore()
    private let server = HTTPServer()
    private let session = SimulationSessionController()
    private let state = SimulationState()

    init() {
        selectedDeviceID = UserDefaults.standard.string(forKey: Self.selectedDeviceKey)
    }

    // MARK: - Lifecycle

    func start() async {
        do {
            pairingToken = try tokenStore.loadOrCreate()
        } catch {
            report(error: "Could not read the pairing token: \(error.localizedDescription)")
            return
        }

        await session.setSinks(
            log: { [weak self] message in
                Task { @MainActor in self?.append(message) }
            },
            state: { [weak self] newState in
                Task { @MainActor in await self?.handleSessionState(newState) }
            },
            acknowledgement: { [weak self] sequence, applied, detail in
                Task { @MainActor in await self?.handleAgentAck(sequence: sequence, applied: applied, detail: detail) }
            }
        )

        await refreshDevices()

        do {
            let name = "Location Simulator on \(Host.current().localizedName ?? "Mac")"
            try await server.start(serviceName: name) { [weak self] request in
                guard let self else {
                    return .empty(status: 503, reason: "Service Unavailable")
                }
                return await self.route(request)
            }
            serverPort = await server.port
            append("Helper ready on port \(serverPort.map(String.init) ?? "?").")

            // A previous helper that was SIGKILLed (or crashed) cannot have stopped its own
            // session, and a leftover one would both hold the device and keep simulating.
            await reapOrphanedSessions()

            // Bring the device session up now rather than on the first location request.
            // Installing and launching the agent measured at 30 s to over 2 minutes, which is
            // far too long to sit behind a button tap. Starting it here means the first tap is
            // already warm — and starting a session simulates nothing on its own: the agent
            // applies a location only once one is actually requested.
            await prewarmSession()
        } catch {
            report(error: "Could not start the local service: \(error.localizedDescription)")
        }
    }

    /// Terminates `xcodebuild` agent sessions left behind by a previous helper process.
    ///
    /// Matching is deliberately narrow — the command line must name *this* project and the agent
    /// test specifically — so an unrelated build or test run of the user's own is never killed.
    private func reapOrphanedSessions() async {
        guard let projectPath = locator.locate() else { return }

        let listing = try? await ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-Ao", "pid=,command="]
        )
        guard let listing, listing.terminationStatus == 0 else { return }

        let marker = "-only-testing:LocationAgentUITests/LocationAgentTests/testRunAgent"
        var reaped = 0

        for line in listing.standardOutput.split(separator: "\n") {
            let text = String(line)
            guard text.contains("xcodebuild"),
                  text.contains(marker),
                  text.contains(projectPath)
            else { continue }

            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let pidText = trimmed.split(separator: " ").first,
                  let pid = pid_t(pidText),
                  pid != ProcessInfo.processInfo.processIdentifier
            else { continue }

            kill(pid, SIGINT)
            reaped += 1
        }

        if reaped > 0 {
            append("Cleaned up \(reaped) leftover device session\(reaped == 1 ? "" : "s") from a previous run.")
            // Give the device a moment to release before a new session claims it.
            try? await Task.sleep(for: .seconds(2))
        }
    }

    // MARK: - Keeping the Mac awake

    /// Tells the system this process is doing user-initiated work that must not be interrupted.
    ///
    /// Two things depend on it. The simulated location only exists while the session below is
    /// alive, so letting the Mac idle-sleep silently reverts the phone — which looks like the
    /// tool failing rather than the Mac doing its job. And an app the system considers idle is
    /// a candidate for automatic termination, which is what was killing this one.
    ///
    /// This does not and cannot prevent lid-close sleep; nothing can.
    private func holdSystemAwake() {
        guard activityAssertion == nil else { return }
        activityAssertion = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Holding a simulated location on the connected iPhone"
        )
    }

    private func releaseSystemAwake() {
        guard let assertion = activityAssertion else { return }
        ProcessInfo.processInfo.endActivity(assertion)
        activityAssertion = nil
    }

    /// Starts the device session ahead of time, ignoring failures.
    ///
    /// A failure here is not worth surfacing as an error: the device may simply not be
    /// connected yet, and the next location request will report the real reason precisely.
    private func prewarmSession() async {
        guard let device = selectedDevice, device.meetsStaticRequirements else { return }
        if case .failure(let failure) = await ensureSessionRunning() {
            append("Agent not started yet: \(failure.message)")
        }
    }

    func shutdown() async {
        isShuttingDown = true
        releaseSystemAwake()
        await session.stop()
        await server.stop()
    }

    func refreshDevices() async {
        do {
            devices = try await inventory.listDevices()
            if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
                selectedDeviceID = devices.first?.id
            }
            lastError = nil
        } catch {
            report(error: error.localizedDescription)
            return
        }
        await probeSelectedDevice()
    }

    /// Reachability cannot be read from devicectl's listing — an idle but perfectly connected
    /// phone reports its tunnel as disconnected — so it is probed separately.
    private func probeSelectedDevice() async {
        guard let device = selectedDevice, device.meetsStaticRequirements else {
            selectedDeviceReachable = nil
            return
        }
        selectedDeviceReachable = await inventory.probeReachable(udid: device.udid)
    }

    func selectDevice(_ device: DiscoveredDevice) {
        guard device.id != selectedDeviceID else { return }
        selectedDeviceID = device.id
        // The running session belongs to the previous device, so end it and warm the new one.
        Task {
            await session.stop()
            await prewarmSession()
        }
    }

    func regeneratePairingToken() {
        do {
            pairingToken = try tokenStore.regenerate()
            append("Pairing token regenerated. Existing devices must pair again.")
        } catch {
            report(error: error.localizedDescription)
        }
    }

    // MARK: - Session control

    /// Ensures a session is running for the selected device, reporting precisely why it cannot
    /// start rather than failing generically.
    private func ensureSessionRunning() async -> Result<Void, HelperFailure> {
        guard let device = selectedDevice else {
            return .failure(.noDevice)
        }
        guard device.paired else { return .failure(.notPaired(device.displayName)) }
        guard device.developerModeEnabled else { return .failure(.developerModeDisabled(device.displayName)) }

        // Probe rather than trust the listing. This also raises the tunnel, which the session
        // needs a moment later anyway.
        if selectedDeviceReachable != true {
            selectedDeviceReachable = await inventory.probeReachable(udid: device.udid)
        }
        guard selectedDeviceReachable == true else {
            return .failure(.unreachable(device.displayName))
        }

        if await session.isRunning { return .success(()) }

        guard let projectPath = locator.locate() else {
            return .failure(.projectMissing)
        }
        let derivedData = locator.derivedDataPath(forProjectAt: projectPath)
        guard let runnerBundleID = locator.runnerBundleID(derivedDataPath: derivedData) else {
            return .failure(.agentNotBuilt)
        }

        let configuration = SimulationSessionController.Configuration(
            projectPath: projectPath,
            scheme: "LocationAgent",
            derivedDataPath: derivedData,
            deviceUDID: device.udid,
            runnerBundleID: runnerBundleID
        )

        do {
            try await session.start(configuration)
        } catch {
            return .failure(.sessionStartFailed(error.localizedDescription))
        }
        return .success(())
    }

    private func handleSessionState(_ newState: SimulationSessionController.State) async {
        sessionState = newState
        switch newState {
        case .running:
            // A session that reached the agent is healthy; forget earlier failures.
            restartAttempts = 0
            holdSystemAwake()
        case .idle, .failed:
            await state.sessionEnded()
            confirmedLocation = nil
            releaseSystemAwake()
            await restartSessionIfNeeded()
        default:
            break
        }
        if case .failed(let message) = newState {
            report(error: message)
        }
    }

    /// Brings the session back after it ends unexpectedly.
    ///
    /// Sessions can end for reasons outside the helper's control — the device sleeping, the
    /// cable moving, xcodebuild being killed. Without this, the helper would sit there looking
    /// connected while every location request paid the full cold-start cost or timed out.
    /// Deliberately does nothing during shutdown or a user-requested reset, where an ended
    /// session is the intended outcome.
    private func restartSessionIfNeeded() async {
        guard !isShuttingDown else { return }
        guard let device = selectedDevice, device.meetsStaticRequirements else { return }
        _ = device
        guard restartAttempts < Self.maxRestartAttempts else { return }

        restartAttempts += 1
        append("Device session ended; restarting (attempt \(restartAttempts) of \(Self.maxRestartAttempts)).")

        // A short pause lets a transient cause — a sleeping device, a cable being reseated —
        // settle before trying again.
        try? await Task.sleep(for: .seconds(2))
        if case .failure(let failure) = await ensureSessionRunning() {
            append("Restart failed: \(failure.message)")
        }
    }

    // MARK: - Request routing

    private func route(_ request: HTTPRequest) async -> HTTPResponse {
        guard let token = pairingToken,
              let presented = request.bearerToken,
              TokenStore.matches(presented, expected: token)
        else {
            return .json(
                CommandResponse(success: false, status: "Unauthorized",
                                error: "This device is not paired with the helper."),
                status: 401, reason: "Unauthorized"
            )
        }

        switch (request.method, request.path) {
        case ("GET", "/status"):
            return .json(await buildStatus())

        case ("POST", "/location"):
            return await handleSetLocation(request)

        case ("POST", "/location/reset"):
            return await handleReset()

        default:
            return .json(
                CommandResponse(success: false, status: "Not found",
                                error: "No endpoint at \(request.method) \(request.path)."),
                status: 404, reason: "Not Found"
            )
        }
    }

    private func handleSetLocation(_ request: HTTPRequest) async -> HTTPResponse {
        let coordinate: Coordinate
        do {
            let payload = try JSONDecoder().decode(SetLocationRequest.self, from: request.body)
            coordinate = try payload.validatedCoordinate()
        } catch {
            return .json(
                CommandResponse(success: false, status: "Invalid request",
                                error: error.localizedDescription),
                status: 400, reason: "Bad Request"
            )
        }

        // Captured before starting, so the wait below can tell a cold start from a warm one.
        let wasRunning = await session.isRunning

        if case .failure(let failure) = await ensureSessionRunning() {
            return .json(
                CommandResponse(success: false, status: failure.shortStatus, error: failure.message),
                status: failure.httpStatus, reason: failure.shortStatus
            )
        }

        let target = SimulationTarget.TargetCoordinate(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let sequence = await state.setDesired(target)
        append("Requested \(coordinate.displayString)")

        do {
            try await session.pushCommand(AgentCommand(
                sequence: sequence,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            ))
        } catch {
            return .json(
                CommandResponse(success: false, status: "Not delivered",
                                error: error.localizedDescription),
                status: 502, reason: "Bad Gateway"
            )
        }

        // Wait for the device to confirm. Reporting success before this point would be a lie —
        // the phone's location would not have changed yet, and might never.
        //
        // The allowance is generous because the *first* request after the helper starts also
        // pays for installing and launching the agent on the device, which measured at roughly
        // 25-30 s. Once the session is warm, confirmation arrives in well under a second, so
        // this ceiling is never approached in normal use.
        let isColdStart = !wasRunning
        let confirmed = await state.awaitAcknowledgement(
            of: sequence,
            timeout: isColdStart ? 120 : 20
        )
        guard confirmed else {
            // Delivery already succeeded above. `devicectl device copy to` only writes into the
            // agent's data container when the device is connected, unlocked and the runner app
            // is installed — so none of those can be the cause here, and naming them would send
            // people to check a cable that is provably fine. What is missing is the agent
            // *running* to pick the file up.
            let detail: String
            if case .failed(let reason) = await session.state {
                detail = reason
            } else if isColdStart {
                detail = "The location reached the iPhone, but the agent app never started up to "
                    + "apply it. The usual cause is an expired developer profile — the app stays "
                    + "installed but iOS will no longer launch it. Re-run scripts/setup.sh to "
                    + "reinstall it, then start the helper again."
            } else {
                detail = "The agent app stopped responding on the iPhone. Stop and restart the "
                    + "helper to bring up a fresh session."
            }
            return .json(
                CommandResponse(success: false, status: "Not applied", error: detail),
                status: 504, reason: "Gateway Timeout"
            )
        }

        confirmedLocation = target
        append("Applied \(coordinate.displayString)")
        return .json(CommandResponse(success: true, status: "Location applied"))
    }

    private func handleReset() async -> HTTPResponse {
        guard await session.isRunning else {
            // Nothing is simulating, so the phone is already on its real location. Saying so is
            // more honest than reporting a no-op as a freshly performed reset.
            confirmedLocation = nil
            return .json(CommandResponse(success: true, status: "Simulation stopped"))
        }

        let sequence = await state.setDesired(nil)
        // Ask the agent to clear first so the device reverts promptly, then end the session,
        // which is what actually guarantees the simulation is gone.
        try? await session.pushCommand(AgentCommand(sequence: sequence, latitude: nil, longitude: nil))

        // This session ending is intentional, so suppress the automatic restart for it — then
        // warm a fresh session so the next Set Location is still fast.
        isShuttingDown = true
        await session.stop()
        isShuttingDown = false
        confirmedLocation = nil
        append("Simulation stopped; the iPhone returns to its real location.")

        Task { await prewarmSession() }
        return .json(CommandResponse(success: true, status: "Simulation stopped"))
    }

    // MARK: - Agent acknowledgements

    /// Records what the agent reported on stdout. This is the only thing that turns a
    /// requested location into a confirmed one.
    private func handleAgentAck(sequence: Int, applied: Bool, detail: String?) async {
        guard applied else {
            report(error: "The iPhone could not apply the location (\(detail ?? "no detail")).")
            return
        }
        let desired = await state.desired
        await state.recordAcknowledgement(sequence: sequence, coordinate: desired)
        confirmedLocation = desired
    }

    private func buildStatus() async -> HelperStatus {
        let device = selectedDevice
        let confirmed = await state.confirmed
        let isCurrent = await state.isConfirmedCurrent
        let running = await session.isRunning

        return HelperStatus(
            helperVersion: Bundle.main.shortVersion,
            deviceName: device?.displayName,
            deviceConnected: selectedDeviceReachable ?? false,
            developerModeEnabled: device?.developerModeEnabled,
            sessionActive: running,
            // Only report a location when a session is live and the device has confirmed the
            // newest instruction. Anything else would overstate what the phone is doing.
            simulatedLocation: (running && isCurrent) ? confirmed.map { try? Coordinate(latitude: $0.latitude, longitude: $0.longitude) } ?? nil : nil,
            lastError: lastError
        )
    }

    // MARK: - Logging

    private func append(_ message: String) {
        logLines.append(LogLine(timestamp: Date(), message: message))
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
        logger.notice("\(message, privacy: .public)")
    }

    private func report(error message: String) {
        lastError = message
        append("Error: \(message)")
    }
}

/// Failures that need a specific, actionable explanation rather than a status code.
enum HelperFailure: Error {
    case noDevice
    case notPaired(String)
    case unreachable(String)
    case developerModeDisabled(String)
    case projectMissing
    case agentNotBuilt
    case serviceUnavailable
    case sessionStartFailed(String)

    var shortStatus: String {
        switch self {
        case .noDevice, .notPaired, .unreachable: "iPhone not available"
        case .developerModeDisabled: "Developer Mode disabled"
        case .projectMissing: "Agent project missing"
        case .agentNotBuilt: "Agent not installed"
        case .serviceUnavailable: "Helper not ready"
        case .sessionStartFailed: "Could not start session"
        }
    }

    var message: String {
        switch self {
        case .noDevice:
            "No iPhone is connected to the Mac. Connect it by USB and unlock it."
        case .notPaired(let name):
            "\(name) is not paired with this Mac. Connect it by USB and tap Trust on the iPhone."
        case .unreachable(let name):
            "\(name) is known to this Mac but not reachable right now. Reconnect it and unlock the screen."
        case .developerModeDisabled(let name):
            "\(name) is connected, but Developer Mode is disabled. Enable it in Settings > Privacy & Security > Developer Mode, then restart the iPhone."
        case .projectMissing:
            "The device agent project has not been generated yet. Run scripts/bootstrap.sh in the repository."
        case .agentNotBuilt:
            "The location agent has not been built for this iPhone yet. Run scripts/poc-set-location.sh build once, then try again."
        case .serviceUnavailable:
            "The helper's local service is not running yet. Try again in a moment."
        case .sessionStartFailed(let detail):
            "The device session could not start: \(detail)"
        }
    }

    var httpStatus: Int {
        switch self {
        case .noDevice, .notPaired, .unreachable, .developerModeDisabled: 409
        case .projectMissing, .agentNotBuilt, .serviceUnavailable, .sessionStartFailed: 500
        }
    }
}

private extension Bundle {
    var shortVersion: String {
        (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }
}
