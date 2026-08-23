import SwiftUI

@main
struct LocationProbeApp: App {
    @State private var model = LocationProbeModel()

    var body: some Scene {
        WindowGroup {
            ProbeView(model: model)
        }
    }
}
