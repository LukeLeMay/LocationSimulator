import SwiftUI

struct ProbeView: View {
    let model: LocationProbeModel

    var body: some View {
        VStack(spacing: 24) {
            Text("Location Probe")
                .font(.largeTitle.bold())

            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("probe.status")

            if let fix = model.latestFix {
                VStack(spacing: 8) {
                    // Identifiers are per-value so the Phase 1 UI test can read the
                    // coordinates back and verify the simulated fix actually arrived.
                    Text(String(format: "%.6f", fix.latitude))
                        .accessibilityIdentifier("probe.latitude")
                    Text(String(format: "%.6f", fix.longitude))
                        .accessibilityIdentifier("probe.longitude")
                }
                .font(.system(.title2, design: .monospaced))

                VStack(spacing: 4) {
                    Text("±\(Int(fix.horizontalAccuracy.rounded())) m")
                    Text(fix.timestamp, format: .dateTime.hour().minute().second())
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                Label(
                    fix.isSimulatedBySoftware ? "Simulated by software" : "Real device location",
                    systemImage: fix.isSimulatedBySoftware ? "wrench.and.screwdriver.fill" : "location.fill"
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(fix.isSimulatedBySoftware ? .orange : .green)
                .accessibilityIdentifier("probe.simulationFlag")
            } else {
                ProgressView()
            }
        }
        .padding()
        .onAppear { model.start() }
    }

    private var statusText: String {
        switch model.status {
        case .idle: "Starting…"
        case .waitingForAuthorization: "Waiting for location permission…"
        case .denied: "Location permission denied. Enable it in Settings."
        case .updating: "Receiving Core Location updates"
        case .failed(let message): "Core Location error: \(message)"
        }
    }
}
