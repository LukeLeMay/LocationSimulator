import SwiftUI

struct SearchField: View {
    @Bindable var viewModel: LocationSimulatorViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Search city, address, or place", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onChange(of: viewModel.searchText) { _, _ in
                        viewModel.searchTextChanged()
                    }

                if viewModel.isSearching {
                    ProgressView().controlSize(.small)
                } else if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !viewModel.searchResults.isEmpty {
                resultsList
            }
        }
    }

    private var resultsList: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.searchResults.prefix(6)) { result in
                Button {
                    viewModel.selectSearchResult(result)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(result.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            if let subtitle = result.subtitle {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 40)
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 6)
    }
}
