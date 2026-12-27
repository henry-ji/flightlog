// swift-tools-version: 5.9
import PackageDescription

// Foundation-only logic also runs on a Mac without an iOS simulator.
let package = Package(
    name: "FlightCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    targets: [
        .target(name: "FlightCore", path: "FlightLog/Core"),
        .testTarget(name: "FlightCoreTests", dependencies: ["FlightCore"], path: "Tests")
    ]
)
