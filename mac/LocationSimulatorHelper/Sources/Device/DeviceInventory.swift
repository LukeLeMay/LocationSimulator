import Foundation
import OSLog

/// A physical iOS device known to CoreDevice, as reported by `devicectl`.
struct DiscoveredDevice: Identifiable, Hashable, Sendable {
    /// CoreDevice's stable identifier. Preferred for display bookkeeping.
    let id: String
    /// The hardware UDID — this is what `xcodebuild -destination id=…` expects.
    let udid: String
    let name: String
    let marketingName: String
    let osVersion: String
    let developerModeEnabled: Bool
    let paired: Bool
    /// Whether CoreDevice currently holds a tunnel to the device.
    ///
    /// **Not a reachability test.** CoreDevice raises the tunnel on demand, so a perfectly
    /// well-connected phone sitting idle reports `disconnected`. Treating this as "unplugged"
    /// produces confident, wrong diagnoses. Use `DeviceInventory.probeReachable` instead; this
    /// is kept only as a display hint.
    let tunnelConnected: Bool
    let transport: String?

    var displayName: String {
        name.isEmpty ? marketingName : name
    }

    /// The prerequisites that can be read from `devicectl`'s listing alone.
    ///
    /// Reachability is deliberately excluded: it cannot be determined from the listing and has
    /// to be probed. See `DeviceInventory.probeReachable`.
    var meetsStaticRequirements: Bool {
        paired && developerModeEnabled
    }
}

/// Lists connected iOS devices by shelling out to `devicectl` and reading its JSON output.
///
/// `devicectl --help` states that JSON written to a file is the *only* supported interface for
/// programs to consume its output — stdout is explicitly not stable across releases. So this
/// always goes through `--json-output` and never parses human-readable text.
struct DeviceInventory {

    private let logger = Logger(subsystem: "com.locsim.helper", category: "devices")

    enum InventoryError: Error, LocalizedError {
        case xcodeNotConfigured
        case commandFailed(String)
        case unreadableOutput(String)

        var errorDescription: String? {
            switch self {
            case .xcodeNotConfigured:
                "Xcode's command line tools are not available. Check that `xcode-select -p` points inside Xcode.app."
            case .commandFailed(let detail):
                "devicectl failed: \(detail)"
            case .unreadableOutput(let detail):
                "Could not read devicectl's output: \(detail)"
            }
        }
    }

    func listDevices() async throws -> [DiscoveredDevice] {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("locsim-devices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let result = try await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: ["devicectl", "list", "devices", "--json-output", outputURL.path, "--quiet"]
        )

        guard result.terminationStatus == 0 else {
            // devicectl prints a harmless "Failed to load provisioning paramter list" line on
            // some installs; only a non-zero exit is treated as a real failure.
            throw InventoryError.commandFailed(result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        guard let data = try? Data(contentsOf: outputURL) else {
            throw InventoryError.unreadableOutput("devicectl did not write \(outputURL.lastPathComponent).")
        }

        return try parse(data)
    }

    /// Actively checks whether the device can be talked to right now.
    ///
    /// Runs a cheap read-only command and treats success as reachable. This is the only
    /// dependable signal: it also brings the tunnel up, which is exactly what any real work
    /// needs anyway. The first call after a reboot or an iOS update is slower, because
    /// CoreDevice mounts the developer disk image as part of it.
    func probeReachable(udid: String, timeout: Int = 30) async -> Bool {
        let result = try? await ProcessRunner.run(
            executable: "/usr/bin/xcrun",
            arguments: [
                "devicectl", "--timeout", String(timeout), "--quiet",
                "device", "info", "lockState", "--device", udid,
            ]
        )
        return result?.terminationStatus == 0
    }

    func parse(_ data: Data) throws -> [DiscoveredDevice] {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = root["result"] as? [String: Any],
            let rawDevices = result["devices"] as? [[String: Any]]
        else {
            throw InventoryError.unreadableOutput("Unexpected JSON shape.")
        }

        return rawDevices.compactMap { device -> DiscoveredDevice? in
            let hardware = device["hardwareProperties"] as? [String: Any] ?? [:]
            let properties = device["deviceProperties"] as? [String: Any] ?? [:]
            let connection = device["connectionProperties"] as? [String: Any] ?? [:]

            // Simulators and other non-physical entries can never receive a session.
            guard (hardware["reality"] as? String) == "physical" else { return nil }
            guard (hardware["platform"] as? String) == "iOS" else { return nil }
            guard let udid = hardware["udid"] as? String, !udid.isEmpty else { return nil }

            return DiscoveredDevice(
                id: device["identifier"] as? String ?? udid,
                udid: udid,
                name: properties["name"] as? String ?? "",
                marketingName: hardware["marketingName"] as? String ?? "iPhone",
                osVersion: properties["osVersionNumber"] as? String ?? "unknown",
                developerModeEnabled: (properties["developerModeStatus"] as? String) == "enabled",
                paired: (connection["pairingState"] as? String) == "paired",
                tunnelConnected: (connection["tunnelState"] as? String) == "connected",
                transport: connection["transportType"] as? String
            )
        }
    }
}
