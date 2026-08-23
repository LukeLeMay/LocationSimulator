import SwiftUI

/// The connection indicator.
///
/// It reports only what the Mac has confirmed. "Location Applied" appears when the device
/// acknowledged the coordinate, never merely because a request was sent.
struct StatusBadge: View {
    let status: ConnectionStatus
    var onTap: (() -> Void)?

    var body: some View {
        Button {
            onTap?()
        } label: {
            HStack(spacing: 8) {
                indicator
                VStack(alignment: .leading, spacing: 1) {
                    Text(status.label)
                        .font(.footnote.weight(.semibold))
                    if let detail = status.detail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .disabled(onTap == nil)
    }

    @ViewBuilder
    private var indicator: some View {
        if status.isBusy {
            ProgressView().controlSize(.small)
        } else {
            Circle()
                .fill(tint)
                .frame(width: 9, height: 9)
        }
    }

    private var tint: Color {
        switch status {
        case .connected: .green
        case .applied: .orange
        case .stopped: .green
        case .notFound, .failed: .red
        case .needsPairing: .yellow
        case .searching, .applying: .secondary
        }
    }
}
