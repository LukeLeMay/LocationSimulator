import SwiftUI

struct MenuBarContentView: View {
    let coordinator: HelperCoordinator
    @State private var showToken = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            deviceSection
            Divider()
            pairingSection
            Divider()
            logSection
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        // Devices come and go while the helper sits idle; refresh whenever the menu opens.
        .task { await coordinator.refreshDevices() }
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Text("Location Simulator")
                .font(.headline)
            Spacer()
            Text(statusLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(statusColor)
        }
    }

    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("iPhone").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Refresh") {
                    Task { await coordinator.refreshDevices() }
                }
                .buttonStyle(.link)
                .font(.caption)
            }

            if coordinator.devices.isEmpty {
                Text("No iPhone connected. Connect one by USB and unlock it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(coordinator.devices) { device in
                    deviceRow(device)
                }
            }
        }
    }

    private func deviceRow(_ device: DiscoveredDevice) -> some View {
        Button {
            coordinator.selectDevice(device)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: device.id == coordinator.selectedDevice?.id
                      ? "largecircle.fill.circle"
                      : "circle")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.displayName)
                    Text(readinessDescription(for: device))
                        .font(.caption2)
                        .foregroundStyle(device.meetsStaticRequirements ? Color.secondary : Color.orange)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Says exactly which prerequisite is missing rather than a generic "not ready".
    private func readinessDescription(for device: DiscoveredDevice) -> String {
        if !device.paired { return "Not paired — tap Trust on the iPhone" }
        if !device.developerModeEnabled {
            return "Developer Mode off — Settings ▸ Privacy & Security"
        }
        // Reachability is only known for the selected device, since checking costs a probe.
        if device.id == coordinator.selectedDevice?.id, coordinator.selectedDeviceReachable == false {
            return "Not reachable — reconnect and unlock"
        }
        return "iOS \(device.osVersion) · ready"
    }

    private var pairingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pairing code").font(.subheadline.weight(.semibold))
            HStack {
                Text(showToken ? (coordinator.pairingToken ?? "—") : "••••••••••••")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(showToken ? "Hide" : "Show") { showToken.toggle() }
                    .buttonStyle(.link).font(.caption)
            }
            Text("Enter this in the iPhone app once. It stops other machines on the network from controlling your phone.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Activity").font(.subheadline.weight(.semibold))
            if coordinator.logLines.isEmpty {
                Text("Nothing yet.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(coordinator.logLines.suffix(6)) { line in
                            Text(line.message)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 88)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Stop Simulation") {
                Task { await coordinator.shutdown() }
            }
            .disabled(coordinator.confirmedLocation == nil)
            Spacer()
            Button("Quit") {
                Task {
                    await coordinator.shutdown()
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }

    // MARK: - Status

    private var statusLabel: String {
        if coordinator.confirmedLocation != nil { return "Simulating" }
        switch coordinator.sessionState {
        case .starting: return "Starting…"
        case .running: return "Ready"
        case .stopping: return "Stopping…"
        case .failed: return "Error"
        case .idle: return coordinator.serverPort == nil ? "Offline" : "Ready"
        }
    }

    private var statusColor: Color {
        if coordinator.confirmedLocation != nil { return .orange }
        if case .failed = coordinator.sessionState { return .red }
        return coordinator.serverPort == nil ? .secondary : .green
    }
}
