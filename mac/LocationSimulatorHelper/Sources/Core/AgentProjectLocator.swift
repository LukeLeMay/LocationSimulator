import Foundation

/// Finds the generated `LocationAgent.xcodeproj` that the helper drives.
///
/// Deliberately never hardcodes a path. It walks up from the running binary — which lands inside
/// the repository's build directory during development — and otherwise falls back to a location
/// the user picked, remembered in defaults.
struct AgentProjectLocator {

    static let defaultsKey = "agentProjectPath"

    private let relativeProjectPath = "device-agent/LocationAgent.xcodeproj"

    enum LocatorError: Error, LocalizedError {
        case notFound

        var errorDescription: String? {
            "Could not find device-agent/LocationAgent.xcodeproj. Run scripts/bootstrap.sh, then "
            + "choose the project location in the helper's settings."
        }
    }

    func locate(defaults: UserDefaults = .standard) -> String? {
        if let stored = defaults.string(forKey: Self.defaultsKey),
           FileManager.default.fileExists(atPath: stored) {
            return stored
        }
        if let discovered = searchUpwardFromExecutable() {
            defaults.set(discovered, forKey: Self.defaultsKey)
            return discovered
        }
        return nil
    }

    /// Walks up the directory tree from the executable looking for the repository root.
    /// Bounded so a misplaced binary cannot make this scan the whole filesystem.
    private func searchUpwardFromExecutable() -> String? {
        var directory = URL(fileURLWithPath: Bundle.main.bundlePath).deletingLastPathComponent()
        for _ in 0..<12 {
            let candidate = directory.appendingPathComponent(relativeProjectPath)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate.path
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return nil
    }

    /// Reads the XCTRunner app's bundle identifier from the built product.
    ///
    /// It derives from the user's own BUNDLE_ID_PREFIX, so it must be discovered rather than
    /// assumed. Returns nil before the agent has been built for the device at least once.
    func runnerBundleID(derivedDataPath: String) -> String? {
        let plistURL = URL(fileURLWithPath: derivedDataPath)
            .appendingPathComponent("Build/Products/Debug-iphoneos")
            .appendingPathComponent("LocationAgentUITests-Runner.app/Info.plist")

        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let identifier = plist["CFBundleIdentifier"] as? String
        else { return nil }
        return identifier
    }

    func derivedDataPath(forProjectAt projectPath: String) -> String {
        // Sits beside the project's repository so it is shared with the command-line scripts,
        // avoiding a second multi-gigabyte build directory.
        URL(fileURLWithPath: projectPath)
            .deletingLastPathComponent()   // device-agent/
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("build/DerivedData")
            .path
    }
}
