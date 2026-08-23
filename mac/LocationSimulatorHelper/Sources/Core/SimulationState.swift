import Foundation

/// The coordinate the device *should* be showing, plus a sequence number.
///
/// The sequence is what makes long-polling correct: the agent asks "anything newer than N?" and
/// either gets an immediate answer or waits. Without it, an update landing between two polls
/// would be missed silently.
struct SimulationTarget: Equatable, Sendable {
    let sequence: Int
    /// `nil` means "stop simulating and hand the device back to real Core Location".
    let coordinate: TargetCoordinate?

    struct TargetCoordinate: Equatable, Sendable, Codable {
        let latitude: Double
        let longitude: Double
    }
}

/// Tracks desired vs. confirmed state, and lets callers wait for either to change.
///
/// The distinction matters: the helper must never tell the phone "Location Applied" on the
/// strength of having *wanted* to apply it. Only an acknowledgement from the on-device agent
/// counts as confirmation.
actor SimulationState {

    private(set) var sequence: Int = 0
    private(set) var desired: SimulationTarget.TargetCoordinate?
    private(set) var confirmedSequence: Int = -1
    private(set) var confirmed: SimulationTarget.TargetCoordinate?
    private(set) var lastAgentContact: Date?

    private var commandWaiters: [UUID: CheckedContinuation<SimulationTarget, Never>] = [:]
    private var ackWaiters: [UUID: (sequence: Int, continuation: CheckedContinuation<Bool, Never>)] = [:]

    var current: SimulationTarget {
        SimulationTarget(sequence: sequence, coordinate: desired)
    }

    /// True when the agent has confirmed the newest instruction.
    var isConfirmedCurrent: Bool {
        confirmedSequence == sequence
    }

    // MARK: - Producing changes

    @discardableResult
    func setDesired(_ coordinate: SimulationTarget.TargetCoordinate?) -> Int {
        sequence += 1
        desired = coordinate
        let target = SimulationTarget(sequence: sequence, coordinate: coordinate)

        // Release every long-poll immediately; a change is exactly what they are waiting for.
        let waiters = commandWaiters
        commandWaiters.removeAll()
        for (_, continuation) in waiters {
            continuation.resume(returning: target)
        }
        return sequence
    }

    /// Called when the on-device agent reports that it applied (or cleared) a coordinate.
    func recordAcknowledgement(sequence acked: Int, coordinate: SimulationTarget.TargetCoordinate?) {
        lastAgentContact = Date()
        guard acked >= confirmedSequence else { return }
        confirmedSequence = acked
        confirmed = coordinate

        let matching = ackWaiters.filter { $0.value.sequence <= acked }
        for (key, waiter) in matching {
            ackWaiters.removeValue(forKey: key)
            waiter.continuation.resume(returning: true)
        }
    }

    func noteAgentContact() {
        lastAgentContact = Date()
    }

    /// Forgets confirmed state when a session ends, so the UI cannot keep claiming a location
    /// is applied after the thing applying it has gone away.
    func sessionEnded() {
        confirmed = nil
        confirmedSequence = -1
        lastAgentContact = nil

        let waiters = ackWaiters
        ackWaiters.removeAll()
        for (_, waiter) in waiters {
            waiter.continuation.resume(returning: false)
        }
    }

    // MARK: - Waiting

    /// Long-poll: returns as soon as there is something newer than `knownSequence`, or when
    /// `timeout` elapses so the agent's HTTP request never hangs indefinitely.
    func awaitCommand(newerThan knownSequence: Int, timeout: TimeInterval) async -> SimulationTarget {
        lastAgentContact = Date()
        if sequence > knownSequence {
            return current
        }

        let id = UUID()
        return await withTaskGroup(of: SimulationTarget?.self) { group in
            group.addTask { [weak self] in
                await withCheckedContinuation { continuation in
                    Task {
                        await self?.registerCommandWaiter(
                            id: id,
                            knownSequence: knownSequence,
                            continuation: continuation
                        )
                    }
                }
            }
            group.addTask { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                await self?.releaseCommandWaiter(id: id)
                return nil
            }

            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return current
        }
    }

    private func registerCommandWaiter(
        id: UUID,
        knownSequence: Int,
        continuation: CheckedContinuation<SimulationTarget, Never>
    ) {
        // Registration happens in a detached task, so an update can land between the initial
        // check in awaitCommand and this point. Re-check, or that update is missed until the
        // next change — which for a location the user just set would look like a hang.
        if sequence > knownSequence {
            continuation.resume(returning: current)
            return
        }
        commandWaiters[id] = continuation
    }

    private func releaseCommandWaiter(id: UUID) {
        guard let continuation = commandWaiters.removeValue(forKey: id) else { return }
        continuation.resume(returning: current)
    }

    /// Waits for the agent to confirm a specific instruction. Returns false on timeout, which
    /// the caller must report as a failure rather than assuming success.
    func awaitAcknowledgement(of target: Int, timeout: TimeInterval) async -> Bool {
        if confirmedSequence >= target { return true }

        let id = UUID()
        return await withTaskGroup(of: Bool?.self) { group in
            group.addTask { [weak self] in
                await withCheckedContinuation { continuation in
                    Task { await self?.registerAckWaiter(id: id, sequence: target, continuation: continuation) }
                }
            }
            group.addTask { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                await self?.releaseAckWaiter(id: id)
                return nil
            }

            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return false
        }
    }

    private func registerAckWaiter(id: UUID, sequence target: Int, continuation: CheckedContinuation<Bool, Never>) {
        if confirmedSequence >= target {
            continuation.resume(returning: true)
            return
        }
        ackWaiters[id] = (target, continuation)
    }

    private func releaseAckWaiter(id: UUID) {
        guard let waiter = ackWaiters.removeValue(forKey: id) else { return }
        waiter.continuation.resume(returning: false)
    }
}
