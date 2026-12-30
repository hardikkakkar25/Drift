// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Drift",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DriftCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Drift", dependencies: ["DriftCore"]),
        .executableTarget(name: "DriftChecks", dependencies: ["DriftCore"]),
    ]
)
