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
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS reclaims apps it believes are idle. This is a menu bar app with no windows, so
        // from the outside it looks like it is doing nothing — and it was being terminated about
        // a minute after launch, cleanly and with exit code 0, which read as a mystery rather
        // than the system doing exactly what it had been told it could.
        //
        // The work it is really doing — supervising a device session that holds a simulated
        // location in place — is invisible to the system unless we say otherwise.
        ProcessInfo.processInfo.disableSuddenTermination()
        ProcessInfo.processInfo.disableAutomaticTermination("Supervising an iPhone location session")

        installSignalHandlers()
        Task { await coordinator.start() }
    }

    /// Ends the device session on SIGTERM/SIGINT as well as on a normal Quit.
    ///
    /// `applicationWillTerminate` does not run for a signal, so `pkill` or a Ctrl-C in the
    /// terminal used to leave the `xcodebuild` session orphaned — still holding the device, and
    /// still simulating whatever location was last applied, with no helper left to stop it.
    /// SIGKILL cannot be caught; `HelperCoordinator` reaps leftovers at launch to cover that.
    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            // The default disposition must be ignored, or the process dies before the
            // dispatch source ever fires.
            signal(signalNumber, SIG_IGN)

            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { exit(0) }
                Task { @MainActor in
                    await self.coordinator.shutdown()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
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
