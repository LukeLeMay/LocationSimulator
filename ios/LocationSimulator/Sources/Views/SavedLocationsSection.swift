import SwiftUI

struct SavedLocationsSection: View {
    @Bindable var viewModel: LocationSimulatorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved Locations")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            if let saveError = viewModel.saveError {
                Text(saveError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if viewModel.savedLocations.isEmpty {
                Text("Save a place to jump back to it later.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.savedLocations.enumerated()), id: \.element.id) { index, saved in
                        Button {
                            viewModel.selectSaved(saved)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bookmark.fill")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(saved.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(saved.coordinateText)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Long press to delete. `.swipeActions` is deliberately not used here:
                        // it only works inside a List, and would silently do nothing in this
                        // VStack-based layout.
                        .contextMenu {
                            Button(role: .destructive) {
                                viewModel.deleteSaved(at: IndexSet(integer: index))
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }

                        if saved.id != viewModel.savedLocations.last?.id {
                            Divider().padding(.leading, 40)
                        }
                    }
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}
