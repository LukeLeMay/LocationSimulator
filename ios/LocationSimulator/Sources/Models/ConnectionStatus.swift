import Foundation

/// What the app can honestly say about the Mac and the phone's location right now.
///
/// The cases are deliberately narrow. There is no "probably applied" — either the Mac confirmed
/// the device applied a coordinate, or it did not, and the UI says so.
enum ConnectionStatus: Equatable {
    case searching
    case notFound
    case needsPairing
    case connected(deviceName: String?)
    case applying
    case applied(coordinateText: String)
    case stopped
    case failed(String)

    var label: String {
        switch self {
        case .searching: "Looking for Mac…"
        case .notFound: "Mac Not Found"
        case .needsPairing: "Pairing Needed"
        case .connected(let name): name.map { "Mac Connected · \($0)" } ?? "Mac Connected"
        case .applying: "Applying Location…"
        case .applied: "Location Applied"
        case .stopped: "Simulation Stopped"
        case .failed: "Error"
        }
    }

    /// Longer explanation shown under the badge when there is something to explain.
    var detail: String? {
        switch self {
        case .notFound:
            "Make sure the helper is running on your Mac and this iPhone is connected to it."
        case .needsPairing:
            "Enter the pairing code shown in the Mac helper's menu bar."
        case .applied(let coordinates):
            coordinates
        case .failed(let message):
            message
        default:
            nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .searching, .applying: true
        default: false
        }
    }

    /// True only when the Mac has confirmed the device is simulating a location.
    var isSimulating: Bool {
        if case .applied = self { return true }
        return false
    }

    var allowsCommands: Bool {
        switch self {
        case .connected, .applied, .stopped, .failed: true
        default: false
        }
    }
}
