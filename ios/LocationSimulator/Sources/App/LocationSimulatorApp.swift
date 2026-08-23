import SwiftUI

@main
struct LocationSimulatorApp: App {
    @State private var viewModel = LocationSimulatorViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel)
        }
    }
}
