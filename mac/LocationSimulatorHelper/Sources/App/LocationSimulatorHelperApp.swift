import SwiftUI

@main
struct LocationSimulatorHelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(coordinator: appDelegate.coordinator)
        } label: {
            // Filled while a location is actually being simulated, so the menu bar itself
            // tells the truth about the device's state at a glance.
            Image(systemName: appDelegate.coordinator.confirmedLocation == nil
                  ? "location"
                  : "location.fill")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Owns the coordinator and starts it at launch.
///
/// This cannot live in the menu's content view: `MenuBarExtra` does not build that view until
/// the user opens the menu, so the local service would not start listening — and the iPhone
/// could not find the Mac — until someone clicked the menu bar icon.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = HelperCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await coordinator.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Ending the session is what returns the phone to its real location, so it must happen
        // before the process goes away.
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await coordinator.shutdown()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 5)
    }
}
