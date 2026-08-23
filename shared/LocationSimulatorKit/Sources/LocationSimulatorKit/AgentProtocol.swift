import Foundation

/// The contract between the Mac helper and the XCUITest agent running on the phone.
///
/// **Why this is not HTTP.** The original design had the agent poll the helper over the LAN.
/// That failed on hardware: iOS gates local-network access behind a per-app permission, and an
/// XCTest runner app cannot reliably present that prompt — every request came back as
/// `NSURLErrorNotConnectedToInternet` even though the helper was reachable on every interface
/// from the Mac. The control app, being an ordinary foreground app, has no such problem and
/// still talks to the helper over HTTP.
///
/// So the agent channel uses transports that need no permission at all:
///
///   * **Mac → agent**: `devicectl device copy to --domain-type appDataContainer`, writing a
///     small JSON file into the runner app's own Documents directory.
///   * **agent → Mac**: a line on stdout, which the helper already reads from `xcodebuild`.
public enum AgentChannel {
    /// Filename the helper writes into the runner app's Documents directory.
    public static let commandFileName = "locsim-command.json"

    /// How often the agent checks for a new command file. Fast enough to feel immediate,
    /// slow enough to be invisible in CPU terms.
    public static let pollInterval: TimeInterval = 0.4

    /// Prefix for every line the agent writes to stdout for the helper to parse.
    public static let logPrefix = "LOCSIM: "

    /// Emitted once the agent is polling and ready to receive commands.
    public static let readyMarker = "AGENT READY"

    /// `ACK <sequence> <applied|failed> [detail]`
    public static let ackMarker = "ACK"

    public static func ackLine(sequence: Int, applied: Bool, detail: String? = nil) -> String {
        var line = "\(ackMarker) \(sequence) \(applied ? "applied" : "failed")"
        if let detail, !detail.isEmpty { line += " \(detail)" }
        return line
    }

    /// Parses an `ACK` line back into its parts. Returns nil for any other message.
    public static func parseAck(_ message: String) -> (sequence: Int, applied: Bool, detail: String?)? {
        let parts = message.split(separator: " ", maxSplits: 3).map(String.init)
        guard parts.count >= 3, parts[0] == ackMarker, let sequence = Int(parts[1]) else {
            return nil
        }
        let applied = parts[2] == "applied"
        let detail = parts.count > 3 ? parts[3] : nil
        return (sequence, applied, detail)
    }
}

/// The instruction the helper writes into the agent's container.
public struct AgentCommand: Codable, Sendable, Equatable {
    /// Monotonic. The agent ignores anything it has already applied and echoes this back in
    /// its acknowledgement, so a stale file can never be mistaken for a new instruction.
    public let sequence: Int
    /// `nil` means stop simulating and let real Core Location resume.
    public let latitude: Double?
    public let longitude: Double?

    public init(sequence: Int, latitude: Double?, longitude: Double?) {
        self.sequence = sequence
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isStopInstruction: Bool {
        latitude == nil || longitude == nil
    }
}
