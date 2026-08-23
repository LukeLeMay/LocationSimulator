// swift-tools-version: 5.9
import PackageDescription

/// Wire types shared by the iPhone control app, the Mac helper, and the on-device agent.
///
/// Keeping these in one place means the three sides cannot drift apart silently — a change to
/// the protocol breaks compilation everywhere it matters.
let package = Package(
    name: "LocationSimulatorKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LocationSimulatorKit", targets: ["LocationSimulatorKit"])
    ],
    targets: [
        .target(name: "LocationSimulatorKit"),
        .testTarget(name: "LocationSimulatorKitTests", dependencies: ["LocationSimulatorKit"]),
    ]
)
