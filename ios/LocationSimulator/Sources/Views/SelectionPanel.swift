import SwiftUI

/// Shows what will be sent, and the two commands.
struct SelectionPanel: View {
    let selection: SelectedLocation?
    let status: ConnectionStatus
    let onSet: () -> Void
    let onReset: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Selected Location")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if selection != nil {
                    Button(action: onSave) {
                        Label("Save", systemImage: "bookmark")
                            .font(.caption.weight(.medium))
                    }
                }
            }

            if let selection {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selection.displayTitle)
                        .font(.title3.weight(.semibold))
                    if let subtitle = selection.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(selection.coordinateText)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Search for a place, or press and hold on the map to drop a pin.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                Button(action: onSet) {
                    Text("Set Location")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(selection == nil || !status.allowsCommands)

                Button(action: onReset) {
                    Text("Return to Real Location")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!status.allowsCommands)
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
