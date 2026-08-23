import SwiftUI

struct ContentView: View {
    @Bindable var viewModel: LocationSimulatorViewModel

    @State private var showPairing = false
    @State private var showSave = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    StatusBadge(status: viewModel.status) {
                        // Tapping the badge is the way back to both failure modes it can show:
                        // a missing pairing code, or a Mac that needs finding again.
                        if viewModel.needsPairingCode {
                            showPairing = true
                        } else {
                            Task { await viewModel.connect() }
                        }
                    }

                    SearchField(viewModel: viewModel)

                    MapPanel(viewModel: viewModel)

                    SelectionPanel(
                        selection: viewModel.selected,
                        status: viewModel.status,
                        onSet: { Task { await viewModel.applySelectedLocation() } },
                        onReset: { Task { await viewModel.returnToRealLocation() } },
                        onSave: { showSave = true }
                    )

                    SavedLocationsSection(viewModel: viewModel)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Location Simulator")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await viewModel.connect() }
                        } label: {
                            Label("Reconnect to Mac", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            viewModel.forgetPairing()
                            showPairing = true
                        } label: {
                            Label("Forget Pairing", systemImage: "xmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .task {
            // Always look for the Mac, even before pairing, so the pairing sheet can say
            // whether the helper was found. Otherwise "wrong code" and "helper not running"
            // are indistinguishable to the user.
            let needsPairing = viewModel.needsPairingCode
            await viewModel.connect()
            if needsPairing { showPairing = true }
        }
        .sheet(isPresented: $showPairing) {
            PairingSheet { code in
                await viewModel.savePairingCode(code)
            }
        }
        .sheet(isPresented: $showSave) {
            SaveLocationSheet(suggestedName: viewModel.selected?.displayTitle ?? "") { name in
                viewModel.saveCurrentSelection(named: name)
            }
        }
    }
}
